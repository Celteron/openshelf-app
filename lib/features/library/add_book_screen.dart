import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:openreads/core/helpers/maybe_read.dart';
import 'package:openreads/core/helpers/isbn.dart';
import 'package:openreads/core/helpers/price.dart';
import 'package:openreads/core/helpers/rating.dart';
import 'package:openreads/data/cover/cover_cache_service.dart';
import 'package:openreads/data/cover/cover_picker.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/book_draft.dart';
import 'package:openreads/domain/models/book_metadata.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/location_path.dart';
import 'package:openreads/features/common/format_date.dart';
import 'package:openreads/domain/models/new_book_status.dart';
import 'package:openreads/domain/models/reading_stats.dart';
import 'package:openreads/domain/repositories/location_repository.dart';
import 'package:openreads/domain/repositories/reading_repository.dart';
import 'package:openreads/features/common/widgets/book_cover.dart';
import 'package:openreads/features/common/status_label.dart';
import 'package:openreads/features/library/cover_search_screen.dart';
import 'package:openreads/domain/repositories/tag_repository.dart';
import 'package:openreads/features/library/library_cubit.dart';
import 'package:openreads/features/settings/settings_cubit.dart';
import 'package:openreads/features/library/widgets/rating_control.dart';
import 'package:openreads/features/metadata/metadata_cubit.dart';
import 'package:openreads/features/openlibrary/open_library_search_screen.dart';
import 'package:openreads/l10n/app_localizations.dart';

/// Manual book entry with optional ISBN metadata lookup (US1/US2).
///
/// Pass an existing [book] to open the form in edit mode: fields are
/// pre-filled and saving updates the record instead of inserting a new one.
/// With [searchOnline] the form opens the Open Library search right away and
/// closes again when the search is left without a pick (FR-R2-11).
class AddBookScreen extends StatefulWidget {
  final Book? book;
  final bool searchOnline;

  /// The status filter of the library the book is added from (FR-08-03).
  final BookStatus? listStatus;
  const AddBookScreen({
    super.key,
    this.book,
    this.searchOnline = false,
    this.listStatus,
  });

  @override
  State<AddBookScreen> createState() => _AddBookScreenState();
}

class _AddBookScreenState extends State<AddBookScreen> {
  final _title = TextEditingController();
  final _subtitle = TextEditingController();
  final _description = TextEditingController();
  final _authors = TextEditingController();
  final _isbn = TextEditingController();
  final _scroll = ScrollController();
  String? _coverUrl;
  String? _coverLocalPath;
  String? _olid;
  final _publisher = TextEditingController();
  final _year = TextEditingController();
  final _pages = TextEditingController();
  final _language = TextEditingController();
  final _genre = TextEditingController();
  final _price = TextEditingController();
  DateTime? _receivedAt;
  ReceivedAs? _receivedAs;
  bool _priceInvalid = false;
  bool _titleMissing = false;
  bool _isbnInvalid = false;
  bool _datesInvalid = false;
  BookFormat? _format = BookFormat.paperback;
  BookStatus _status = BookStatus.unread;
  double _rating = 0.0;
  int? _locationId;
  bool _loading = false;
  bool _coverLoading = false;
  bool _saving = false;

  /// The user picked or took the cover: a lookup must not replace it.
  bool _ownCover = false;

  /// What the fields held at the start, and what a lookup last put there.
  /// Any other text is the user's.
  final _initialText = <String, String>{};
  final _foundText = <String, String>{};
  String? _foundCover;
  late final Future<List<Location>> _locations;

  /// What the form showed before the user touched it.
  late String _untouched;

  bool get _isEditing => widget.book != null;

  /// The fields a lookup fills, by their name in `editedFields`.
  Map<String, TextEditingController> get _lookupFields => {
    'title': _title,
    'subtitle': _subtitle,
    'authors': _authors,
    'publisher': _publisher,
    'publishedYear': _year,
    'pageCount': _pages,
    'language': _language,
    'description': _description,
  };

  List<TextEditingController> get _controllers => [
    _title,
    _subtitle,
    _description,
    _authors,
    _isbn,
    _publisher,
    _year,
    _pages,
    _language,
    _genre,
    _price,
  ];

  /// Reading start and end as the detail page shows them (from the sessions),
  /// and what the form started with, to save only real changes (FR-R2-22).
  ReadingRepository? _reading;
  DateTime? _readStart, _readEnd, _initialStart, _initialEnd;

  @override
  void initState() {
    super.initState();
    final book = widget.book;
    if (book != null) {
      _title.text = book.title;
      _subtitle.text = book.subtitle ?? '';
      _description.text = book.description ?? '';
      _coverUrl = book.coverUrl;
      _coverLocalPath = book.coverLocalPath;
      _olid = book.olid;
      _authors.text = book.authors.join(', ');
      _isbn.text = book.isbn13 ?? book.isbn10 ?? '';
      _publisher.text = book.publisher ?? '';
      _year.text = book.publishedYear?.toString() ?? '';
      _pages.text = book.pageCount?.toString() ?? '';
      _language.text = book.language ?? '';
      _genre.text = book.genre ?? '';
      _price.text = priceInputText(book.priceCents);
      _receivedAt = book.receivedAt;
      _receivedAs = book.receivedAs;
      _format = book.format;
      _status = book.status;
      _rating = book.rating;
      _locationId = book.locationId;
    } else {
      // New book: start from the defaults chosen in the settings.
      final defaults = _settings;
      if (defaults != null) _format = defaults.defaultFormat;
      _status = newBookStatus(
        listFilter: widget.listStatus,
        fallback: defaults?.defaultStatus ?? _status,
      );
    }
    _locations = context.read<LocationRepository>().getLocations();
    _untouched = _snapshot();
    _lookupFields.forEach((name, c) => _initialText[name] = c.text);
    _ownCover =
        book != null &&
        (book.editedFields.contains('coverUrl') ||
            CoverCacheService.isOwnCover(book.coverLocalPath));
    _reading = _readingRepository;
    if (widget.book case final book?) _loadReadingDates(book.id);
    if (widget.searchOnline) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final picked = await _searchOpenLibrary();
        if (!picked && mounted) Navigator.of(context).pop();
      });
    }
  }

  ReadingRepository? get _readingRepository =>
      context.maybeRead<ReadingRepository>();

  Future<void> _loadReadingDates(int bookId) async {
    final sessions = await _reading?.watchSessions(bookId).first;
    if (sessions == null || !mounted) return;
    final summary = ReadingSummary.compute(sessions);
    final touched = _snapshot() != _untouched;
    setState(() {
      _readStart = _initialStart = summary.startedAt;
      _readEnd = _initialEnd = summary.finishedAt;
    });
    if (!touched) _untouched = _snapshot();
  }

  String _snapshot() => [
    for (final c in _controllers) c.text,
    _coverUrl,
    _coverLocalPath,
    _receivedAt,
    _receivedAs,
    _format,
    _status,
    _rating,
    _locationId,
    _readStart,
    _readEnd,
  ].join('\u0000');

  Future<void> _onBack(bool didPop, Object? _) async {
    if (didPop || _saving) return;
    final navigator = Navigator.of(context);
    if (_snapshot() == _untouched) return navigator.pop();
    final l10n = AppLocalizations.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.discardTitle),
        content: Text(l10n.discardBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.discard),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.keepEditing),
          ),
        ],
      ),
    );
    if (discard == true && mounted) navigator.pop();
  }

  SettingsState? get _settings => context.maybeRead<SettingsCubit>()?.state;

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final l10n = AppLocalizations.of(context);
    final isbn13 = normalizeIsbn(_isbn.text);
    if (isbn13 == null) {
      _showSnack(l10n.invalidIsbn);
      return;
    }

    setState(() => _loading = true);
    await context.read<MetadataCubit>().lookup(BookMetadata(isbn13: isbn13));
    if (!mounted) return;
    setState(() => _loading = false);

    final state = context.read<MetadataCubit>().state;
    if (state is MetadataLoaded) {
      final m = state.result.metadata;
      if (m.title == null || m.title!.isEmpty) {
        _showSnack(l10n.noMetadataFound);
        return;
      }
      final found = {
        'title': m.title,
        'subtitle': m.subtitle,
        'authors': m.authors.join(', '),
        'publisher': m.publisher,
        'publishedYear': m.publishedYear?.toString(),
        'pageCount': m.pageCount?.toString(),
        'language': m.language,
        'description': m.description,
      };
      setState(() {
        _lookupFields.forEach((name, controller) {
          // What the user entered stays (Constitution III.2).
          if (_isUsers(name)) return;
          final value = found[name] ?? '';
          // Nothing found now: drop what an earlier lookup put there.
          controller.text = value.isEmpty ? _initialText[name]! : value;
          _foundText[name] = controller.text;
        });
        // A cover from an earlier lookup belongs to another ISBN.
        if (!_ownCover && _foundCover != null && _coverUrl == _foundCover) {
          _coverUrl = widget.book?.coverUrl;
          _coverLocalPath = widget.book?.coverLocalPath;
        }
      });
      // The DNB fallback URL is only a guess for books no source has a cover
      // for; it must not replace a cover the user already has.
      final guess = m.coverUrl == dnbCoverUrl(isbn13);
      final hasCover = _coverLocalPath != null || _coverUrl != null;
      final url = m.coverUrl;
      if (url != null &&
          url != _coverUrl &&
          !(_ownCover && hasCover) &&
          !(guess && hasCover)) {
        await _useFoundCover(url);
      }
    } else if (state is MetadataError) {
      _showSnack(state.message);
    } else {
      _showSnack(l10n.noMetadataFound);
    }
  }

  /// Takes a looked-up cover. A saved book gets the file under its own key:
  /// under the ISBN the file of an earlier cover would be found instead. If it
  /// cannot be loaded, a cover the book already has stays.
  Future<void> _useFoundCover(String url) async {
    final cache = _coverCache;
    final before = (_coverUrl, _coverLocalPath);
    String? path;
    if (_isEditing && cache != null) {
      setState(() => _coverLoading = true);
      path = await cache.downloadAndCache(
        'online-${DateTime.now().microsecondsSinceEpoch}',
        url,
      );
      if (!mounted) return;
      setState(() => _coverLoading = false);
      // Picked or removed by the user in the meantime.
      if ((_coverUrl, _coverLocalPath) != before) return;
      if (path == null && before != (null, null)) return;
    }
    setState(() {
      _foundCover = _coverUrl = url;
      _coverLocalPath = path;
    });
  }

  CoverPicker? get _picker {
    try {
      return RepositoryProvider.of<CoverPicker>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  CoverCacheService? get _coverCache {
    try {
      return RepositoryProvider.of<CoverCacheService>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickCover(CoverPickSource source) async {
    final picker = _picker;
    final cache = _coverCache;
    if (picker == null || cache == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context).coverPickFailed;
    final String path;
    try {
      final bytes = await picker.pick(source);
      if (bytes == null || !mounted) return;
      path = await cache.saveCover(
        'manual-${DateTime.now().microsecondsSinceEpoch}',
        bytes,
      );
    } catch (_) {
      // E.g. camera or photo access denied, or storage full: keep the form as
      // it is.
      messenger.showSnackBar(SnackBar(content: Text(failed)));
      return;
    }
    if (!mounted) return;
    setState(() {
      _coverLocalPath = path;
      _ownCover = true;
    });
  }

  /// Lets the user pick one of the covers found online (FR-R2-13) and caches
  /// it, so the library stays browsable offline (Constitution III.3).
  Future<void> _searchCover() async {
    final cache = _coverCache;
    if (cache == null) return;
    final book = widget.book;
    final library = context.read<LibraryCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context).coverPickFailed;
    final authors = _parseAuthors();
    final isbn = normalizeIsbn(_isbn.text);
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => CoverSearchScreen(
          isbn: isbn,
          coverUrl: _coverUrl,
          query: [
            _title.text.trim(),
            if (authors.isNotEmpty) authors.first,
          ].join(' '),
          onNothingFound: book == null
              ? null
              : () => library.setCoverNotFound(book.id),
        ),
      ),
    );
    if (url == null || !mounted) return;
    // A fresh key: the stored cover stays untouched until the form is saved
    // (cancelling keeps it), and a new path is not served from the image
    // cache.
    final path = await cache.downloadAndCache(
      'online-${DateTime.now().microsecondsSinceEpoch}',
      url,
    );
    if (!mounted) return;
    if (path == null) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
      return;
    }
    setState(() {
      _coverUrl = url;
      _coverLocalPath = path;
      _ownCover = true;
    });
  }

  void _removeCover() => setState(() {
    _coverLocalPath = null;
    _coverUrl = null;
    _ownCover = false;
  });

  Widget _coverSection(AppLocalizations l10n) {
    final cache = _coverCache;
    final local = _coverLocalPath;
    final hasLocal = local != null && (cache?.exists(local) ?? false);
    final hasCover = hasLocal || _coverUrl != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 90,
            height: 130,
            child: hasLocal
                ? CoverImage(path: local, iconSize: 32)
                : _coverUrl != null
                ? UrlCover(
                    cacheKey: widget.book == null
                        ? (normalizeIsbn(_isbn.text) ?? 'draft')
                        : BookCover.keyFor(widget.book!),
                    url: _coverUrl,
                  )
                : const CoverPlaceholder(iconSize: 32),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                if (_picker != null) ...[
                  OutlinedButton.icon(
                    key: const ValueKey('cover-gallery'),
                    onPressed: () => _pickCover(CoverPickSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(l10n.coverFromGallery),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('cover-camera'),
                    onPressed: () => _pickCover(CoverPickSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(l10n.coverFromCamera),
                  ),
                ],
                if (cache != null)
                  OutlinedButton.icon(
                    key: const ValueKey('cover-online'),
                    onPressed: _searchCover,
                    icon: const Icon(Icons.image_search_outlined),
                    label: Text(l10n.coverSearchOnline),
                  ),
                if (hasCover)
                  TextButton.icon(
                    key: const ValueKey('cover-remove'),
                    onPressed: _removeCover,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(l10n.coverRemove),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Fills the form from an Open Library result or edition; returns whether
  /// one was picked. A new book takes the pick as it is; a saved book only
  /// gets its empty fields filled (FR-R2-23), so nothing the user entered is
  /// overwritten (Constitution III.2).
  Future<bool> _searchOpenLibrary() async {
    final authors = _parseAuthors();
    final pick = await Navigator.of(context).push<OlPick>(
      MaterialPageRoute(
        builder: (_) => OpenLibrarySearchScreen(
          initialQuery: [
            _title.text.trim(),
            if (authors.isNotEmpty) authors.first,
          ].join(' '),
        ),
      ),
    );
    if (pick == null || !mounted) return false;
    final m = pick.metadata;
    final fill = _isEditing;
    final before = _lookupFields.map((name, c) => MapEntry(name, c.text));
    void take(TextEditingController field, String? value) {
      if (value != null && !(fill && field.text.trim().isNotEmpty)) {
        field.text = value;
      }
    }

    setState(() {
      take(_title, m.title);
      take(_subtitle, m.subtitle);
      if (m.authors.isNotEmpty) take(_authors, m.authors.join(', '));
      take(_publisher, m.publisher);
      take(_year, m.publishedYear?.toString());
      take(_pages, m.pageCount?.toString());
      take(_language, m.language);
      take(_isbn, m.isbn13 ?? m.isbn10);
      _olid = fill ? _olid ?? pick.olid : pick.olid ?? _olid;
      _lookupFields.forEach((name, c) {
        if (c.text != before[name]) _foundText[name] = c.text;
      });
    });
    final hasCover = _coverUrl != null || _coverLocalPath != null;
    final url = m.coverUrl;
    if (url != null && url != _coverUrl && !(fill && hasCover)) {
      await _useFoundCover(url);
    }
    return true;
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  List<String> _parseAuthors() => _authors.text
      .split(',')
      .map((a) => a.trim())
      .where((a) => a.isNotEmpty)
      .toList();

  Future<void> _pickReceivedAt() async {
    final picked = await _pickDate(_receivedAt);
    if (picked != null && mounted) setState(() => _receivedAt = picked);
  }

  Future<DateTime?> _pickDate(DateTime? value) {
    final now = DateTime.now();
    final first = DateTime(1900);
    final last = DateTime(now.year + 1);
    final current = value ?? now;
    return showDatePicker(
      context: context,
      // An imported date outside the range would trip the picker's assert.
      initialDate: current.isBefore(first)
          ? first
          : current.isAfter(last)
          ? last
          : current,
      firstDate: first,
      lastDate: last,
    );
  }

  bool _sameDay(DateTime? a, DateTime? b) =>
      a == null || b == null ? a == b : DateUtils.isSameDay(a, b);

  Future<void> _save() async {
    if (_saving || _coverLoading) return;
    final priceText = _price.text.trim();
    final priceCents = parsePriceCents(priceText);
    final book = widget.book;
    final isbnText = _isbn.text.trim();
    // An odd ISBN that came with an import is no reason to refuse the rest.
    final sameIsbn =
        book != null && isbnText == (book.isbn13 ?? book.isbn10 ?? '');
    final isbn13 = sameIsbn ? book.isbn13 : normalizeIsbn(isbnText);
    final typedIsbn = cleanIsbn(isbnText);
    final isbn10 = sameIsbn
        ? book.isbn10
        : typedIsbn?.length == 10
        ? typedIsbn
        : null;
    setState(() {
      _priceInvalid = priceText.isNotEmpty && priceCents == null;
      _titleMissing = _title.text.trim().isEmpty;
      _isbnInvalid = !sameIsbn && isbnText.isNotEmpty && isbn13 == null;
      _datesInvalid =
          _readStart != null &&
          _readEnd != null &&
          DateUtils.dateOnly(
            _readStart!,
          ).isAfter(DateUtils.dateOnly(_readEnd!));
    });
    if (_priceInvalid || _titleMissing || _isbnInvalid || _datesInvalid) {
      // The field with the problem may be scrolled out of sight.
      final l10n = AppLocalizations.of(context);
      if (_titleMissing || _isbnInvalid) {
        _scroll.jumpTo(0);
      } else {
        _showSnack(_priceInvalid ? l10n.invalidPrice : l10n.startAfterEnd);
      }
      return;
    }
    final draft = BookDraft(
      title: _title.text.trim(),
      subtitle: _subtitle.text.isEmpty ? null : _subtitle.text,
      authors: _parseAuthors(),
      isbn13: isbn13,
      isbn10: isbn10,
      publisher: _publisher.text.isEmpty ? null : _publisher.text,
      publishedYear: int.tryParse(_year.text),
      pageCount: int.tryParse(_pages.text),
      language: _language.text.isEmpty ? null : _language.text,
      format: _format,
      status: _status,
      rating: normalizeRating(_rating),
      metadataSource: _isEditing
          ? widget.book!.metadataSource
          : MetadataSource.manual,
      locationId: _locationId,
      coverUrl: _coverUrl,
      coverLocalPath: _coverLocalPath,
      coverChanged:
          _coverUrl != book?.coverUrl ||
          _coverLocalPath != book?.coverLocalPath,
      description: _description.text.trim().isEmpty
          ? null
          : _description.text.trim(),
      olid: _olid,
      seriesId: widget.book?.seriesId,
      seriesVolume: widget.book?.seriesVolume,
      // Not shown in the form: carry it over so editing never drops it.
      readingSeconds: widget.book?.readingSeconds,
      genre: _genre.text.trim().isEmpty ? null : _genre.text.trim(),
      priceCents: priceCents,
      receivedAt: _receivedAt,
      receivedAs: _receivedAs,
      editedFields: _isEditing ? _editedFields() : const {},
    );

    final cubit = context.read<LibraryCubit>();
    setState(() => _saving = true);
    try {
      final int id;
      if (_isEditing) {
        id = widget.book!.id;
        await cubit.updateBook(id, draft);
      } else {
        id = await cubit.addBook(draft);
        final defaultTags = _settings?.defaultTagIds ?? const <int>{};
        if (defaultTags.isNotEmpty && mounted) {
          await context.read<TagRepository>().setBookTags(id, defaultTags);
        }
      }
      // After the book: a new end date must win over the finish date a
      // status change to "read" sets.
      final start = _sameDay(_readStart, _initialStart) ? null : _readStart;
      final end = _sameDay(_readEnd, _initialEnd) ? null : _readEnd;
      if (start != null || end != null) {
        await _reading?.setReadingDates(id, start: start, end: end);
      }
    } catch (e) {
      // Stay on the form so nothing typed is lost, and say why.
      final taken = isbn13 != null && !sameIsbn && await _isbnTaken(isbn13);
      if (mounted) {
        setState(() => _saving = false);
        final l10n = AppLocalizations.of(context);
        _showSnack(taken ? l10n.isbnTaken : l10n.saveFailed(e.toString()));
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _isbnTaken(String isbn13) async {
    try {
      return await context.read<LibraryCubit>().isbnExists(isbn13);
    } catch (_) {
      return false;
    }
  }

  /// Whether the text of a lookup field was entered by the user, now or in an
  /// earlier edit.
  bool _isUsers(String name) {
    final text = _lookupFields[name]!.text;
    final found = _foundText[name];
    return text != found &&
        (text != _initialText[name] ||
            (widget.book?.editedFields.contains(name) ?? false));
  }

  /// Fields the user ever changed, now or in an earlier edit (drives the
  /// verification badge: a hand-edited DNB book becomes "bearbeitet").
  Set<String> _editedFields() {
    final b = widget.book!;
    final changed = {...b.editedFields};

    changed.addAll(_lookupFields.keys.where(_isUsers));
    if (_format != b.format) changed.add('format');
    if (_isbn.text.trim() != (b.isbn13 ?? b.isbn10 ?? '')) {
      changed.add('isbn13');
    }
    if (_coverUrl != b.coverUrl && _coverUrl != _foundCover) {
      changed.add('coverUrl');
    }

    return changed;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _onBack,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? l10n.editBookTitle : l10n.addBookTitle),
          actions: [
            IconButton(
              key: const ValueKey('open-library-search'),
              icon: const Icon(Icons.travel_explore),
              tooltip: l10n.openLibrarySearch,
              onPressed: _searchOpenLibrary,
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: FilledButton(
              onPressed: _saving || _coverLoading ? null : _save,
              child: Text(l10n.save),
            ),
          ),
        ),
        body: ListView(
          controller: _scroll,
          padding: const EdgeInsets.all(16),
          children: [
            _coverSection(l10n),
            _field(
              _title,
              l10n.fieldTitle,
              error: _titleMissing ? l10n.titleRequired : null,
            ),
            _field(_subtitle, l10n.fieldSubtitle),
            _field(_authors, l10n.fieldAuthors),
            Row(
              children: [
                Expanded(
                  child: _field(
                    _isbn,
                    l10n.fieldIsbn,
                    error: _isbnInvalid ? l10n.invalidIsbn : null,
                  ),
                ),
                IconButton(
                  onPressed: _loading || _coverLoading ? null : _lookup,
                  icon: _loading || _coverLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.search),
                  tooltip: l10n.lookupMetadataTooltip,
                ),
              ],
            ),
            _field(_publisher, l10n.fieldPublisher),
            _field(_year, l10n.fieldYear, number: true),
            _field(_pages, l10n.fieldPages, number: true),
            _field(_language, l10n.fieldLanguage),
            _field(_genre, l10n.fieldGenre),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) {
                  if (_priceInvalid) setState(() => _priceInvalid = false);
                },
                decoration: InputDecoration(
                  labelText: l10n.fieldPrice,
                  suffixText: '€',
                  errorText: _priceInvalid ? l10n.invalidPrice : null,
                ),
              ),
            ),
            _receivedAtField(l10n),
            _dropdown<ReceivedAs?>(
              key: const ValueKey('received-as'),
              label: l10n.fieldReceivedAs,
              value: _receivedAs,
              items: const [null, ...ReceivedAs.values],
              labelOf: (r) =>
                  r == null ? l10n.receivedAsUnknown : receivedAsLabel(l10n, r),
              onChanged: (v) => setState(() => _receivedAs = v),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextField(
                controller: _description,
                minLines: 3,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(labelText: l10n.fieldDescription),
              ),
            ),
            const SizedBox(height: 8),
            _dropdown<BookFormat?>(
              label: l10n.fieldFormat,
              value: _format,
              items: const [null, ...BookFormat.values],
              labelOf: (f) =>
                  f == null ? l10n.formatUnknown : formatLabel(l10n, f),
              onChanged: (v) => setState(() => _format = v),
            ),
            _dropdown<BookStatus>(
              label: l10n.fieldStatus,
              value: _status,
              items: BookStatus.values,
              labelOf: (s) => statusLabel(l10n, s),
              onChanged: (v) => setState(() => _status = v),
            ),
            if (_reading != null) ...[
              _dateField(
                key: 'reading-start-field',
                label: l10n.readingStartedLabel,
                value: _readStart,
                onPick: (d) => _readStart = d,
              ),
              _dateField(
                key: 'reading-end-field',
                label: l10n.readingFinishedLabel,
                value: _readEnd,
                onPick: (d) {
                  _readEnd = d;
                  if (_status == BookStatus.unread ||
                      _status == BookStatus.reading) {
                    _status = BookStatus.read;
                  }
                },
              ),
            ],
            _locationDropdown(),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.ratingLabel),
                  RatingControl(
                    value: _rating,
                    onChanged: (v) => setState(() => _rating = v),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _receivedAtField(AppLocalizations l10n) {
    final date = _receivedAt;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        key: const ValueKey('received-at-field'),
        onTap: _pickReceivedAt,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: l10n.fieldReceivedAt,
            suffixIcon: date == null
                ? const Icon(Icons.calendar_today_outlined)
                : IconButton(
                    key: const ValueKey('received-at-clear'),
                    icon: const Icon(Icons.clear),
                    tooltip: l10n.clearDate,
                    onPressed: () => setState(() => _receivedAt = null),
                  ),
          ),
          child: Text(date == null ? '' : formatDate(context, date)),
        ),
      ),
    );
  }

  /// A date that is set, not cleared: the reading dates come from sessions,
  /// which the form moves but never deletes.
  Widget _dateField({
    required String key,
    required String label,
    required DateTime? value,
    required ValueChanged<DateTime> onPick,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: InkWell(
      key: ValueKey(key),
      onTap: () async {
        final picked = await _pickDate(value);
        if (picked != null && mounted) setState(() => onPick(picked));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        child: Text(value == null ? '' : formatDate(context, value)),
      ),
    ),
  );

  Widget _locationDropdown() {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: FutureBuilder<List<Location>>(
        future: _locations,
        builder: (context, snapshot) {
          final locations = locationPaths(snapshot.data ?? const []);
          final known = locations.any((l) => l.id == _locationId);
          return InputDecorator(
            decoration: InputDecoration(labelText: l10n.fieldLocation),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int?>(
                value: known ? _locationId : null,
                isExpanded: true,
                items: [
                  DropdownMenuItem<int?>(
                    value: null,
                    child: Text(l10n.noLocation),
                  ),
                  for (final location in locations)
                    DropdownMenuItem<int?>(
                      value: location.id,
                      child: Text(location.label),
                    ),
                ],
                onChanged: (v) => setState(() => _locationId = v),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _dropdown<T>({
    Key? key,
    required String label,
    required T value,
    required List<T> items,
    required ValueChanged<T> onChanged,
    String Function(T)? labelOf,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            items: [
              for (final item in items)
                DropdownMenuItem(
                  value: item,
                  child: Text(
                    labelOf?.call(item) ?? item.toString().split('.').last,
                  ),
                ),
            ],
            // For a nullable T, `null` is a real choice ("unknown").
            onChanged: (v) => onChanged(v as T),
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? error,
    bool number = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: TextField(
        controller: controller,
        keyboardType: number ? TextInputType.number : null,
        inputFormatters: [if (number) FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, errorText: error),
      ),
    );
  }
}
