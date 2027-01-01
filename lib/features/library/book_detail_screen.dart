import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:openreads/core/helpers/maybe_read.dart';
import 'package:openreads/core/helpers/price.dart';
import 'package:openreads/core/helpers/rating.dart';
import 'package:openreads/data/cover/cover_cache_service.dart';
import 'package:openreads/data/cover/cover_picker.dart';
import 'package:openreads/data/cover/spine_color_service.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/repositories/book_repository.dart';
import 'package:openreads/domain/models/location_path.dart';
import 'package:openreads/domain/repositories/lending_repository.dart';
import 'package:openreads/domain/repositories/location_repository.dart';
import 'package:openreads/domain/repositories/series_repository.dart';
import 'package:openreads/features/common/format_date.dart';
import 'package:openreads/features/lending/lending_cubit.dart';
import 'package:openreads/domain/models/reading_stats.dart';
import 'package:openreads/domain/models/shelf_partition.dart';
import 'package:openreads/domain/models/spine_color.dart';
import 'package:openreads/domain/repositories/notes_repository.dart';
import 'package:openreads/domain/repositories/reading_repository.dart';
import 'package:openreads/domain/repositories/tag_repository.dart';
import 'package:openreads/features/common/format_count.dart';
import 'package:openreads/features/common/status_label.dart';
import 'package:openreads/domain/models/app_preferences.dart';
import 'package:openreads/features/common/widgets/book_cover.dart';
import 'package:openreads/features/library/add_book_screen.dart';
import 'package:openreads/features/library/cover_search_screen.dart';
import 'package:openreads/features/library/similar_books_screen.dart';
import 'package:openreads/features/library/split_volumes_screen.dart';
import 'package:openreads/features/library/widgets/book_page_theme.dart';
import 'package:openreads/features/library/widgets/folding_text.dart';
import 'package:openreads/features/library/widgets/rating_display.dart';
import 'package:openreads/features/settings/settings_cubit.dart';
import 'package:openreads/features/notes/notes_screen.dart';
import 'package:openreads/features/reading/reading_screen.dart';
import 'package:openreads/features/tags/tags_screen.dart';
import 'package:openreads/features/library/library_cubit.dart';
import 'package:openreads/features/library/widgets/verification_badge.dart';
import 'package:openreads/l10n/app_localizations.dart';

/// Book details: bibliographic data, rating/status editing, DNB verification
/// badge, and lending actions (spec §6.3).
class BookDetailScreen extends StatefulWidget {
  final int bookId;

  /// Called after the book was deleted. When `null` the screen pops itself,
  /// which is right for a pushed route; the embedded master-detail pane
  /// passes a callback instead so the library list stays on screen.
  final VoidCallback? onDeleted;

  /// The book as the list next to this page has it. A change there, e.g. a
  /// bulk edit, reloads the page.
  final Book? listed;

  const BookDetailScreen({
    super.key,
    required this.bookId,
    this.onDeleted,
    this.listed,
  });

  @override
  State<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends State<BookDetailScreen> {
  Book? _book;

  /// The volumes when this book is a slipcase, its slipcase when it is a
  /// volume (ADR-0003).
  List<Book> _volumes = const [];
  bool _hasVolumes = false;
  Book? _slipcase;
  late final Stream<List<ReadingSession>> _sessions;
  final _scroll = ScrollController();

  int? _coverColor;

  /// Its own per page: another book's page may be open on top of this one.
  late final LendingCubit _lending;
  String? _locationLabel;
  String? _seriesName;

  @override
  void initState() {
    super.initState();
    _sessions = context.read<ReadingRepository>().watchSessions(widget.bookId);
    _load();
    _lending = LendingCubit(context.read<LendingRepository>())
      ..watch(widget.bookId);
  }

  @override
  void didUpdateWidget(BookDetailScreen old) {
    super.didUpdateWidget(old);
    if (old.listed != widget.listed) _load();
  }

  Future<void> _load() async {
    final repository = context.read<BookRepository>();
    final spines = context.maybeRead<SpineColorService>();
    final book = await repository.getBook(widget.bookId);
    final parentId = book?.parentId;
    // Trashed volumes still make a slipcase: it cannot be split again.
    final allVolumes = book == null || parentId != null
        ? const <Book>[]
        : await repository.getVolumes(book.id, includeTrashed: true);
    final slipcase = parentId == null
        ? null
        : await repository.getBook(parentId);
    final locations = book?.locationId == null || !mounted
        ? const <Location>[]
        : await context.read<LocationRepository>().getLocations();
    final series = book?.seriesId == null || !mounted
        ? const <Series>[]
        : await _optional<SeriesRepository>()?.getAll() ?? const <Series>[];
    if (!mounted) return;
    setState(() {
      _locationLabel = locationPaths(
        locations,
      ).where((l) => l.id == book?.locationId).firstOrNull?.label;
      _seriesName = series
          .where((s) => s.id == book?.seriesId)
          .firstOrNull
          ?.name;
      _book = book;
      _volumes = [
        for (final v in allVolumes)
          if (v.deletedAt == null) v,
      ];
      _hasVolumes = allVolumes.isNotEmpty;
      _slipcase = slipcase;
    });
    // After the page is up: the decoding queues behind the shelf wall's.
    final cover = book?.coverLocalPath;
    final coverColor = cover == null ? null : await spines?.colorFor(cover);
    if (mounted && coverColor != _coverColor) {
      setState(() => _coverColor = coverColor);
    }
  }

  Future<void> _openBook(int id) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => BookDetailScreen(bookId: id)));
    await _load();
  }

  Future<void> _split(Book book) async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SplitVolumesScreen(book: book)),
    );
    if (done == true) await _load();
  }

  Future<void> _openEdit(
    BuildContext context,
    Book book, {
    bool searchOnline = false,
  }) async {
    final navigator = Navigator.of(context);
    // The shown book can be outdated, e.g. by a cover loaded meanwhile.
    final current = await context.read<BookRepository>().getBook(book.id);
    if (!mounted) return;
    await navigator.push(
      MaterialPageRoute(
        builder: (_) =>
            AddBookScreen(book: current ?? book, searchOnline: searchOnline),
      ),
    );
    await _load();
  }

  T? _optional<T>() {
    try {
      return RepositoryProvider.of<T>(context, listen: false);
    } catch (_) {
      return null; // e.g. no camera on desktop, or isolated widget tests
    }
  }

  /// Gives a book without cover one from the camera, the gallery or an
  /// online search, without opening the form (FR-R2-14).
  Future<void> _addCover(Book book, {CoverPickSource? source}) async {
    final cache = _optional<CoverCacheService>();
    if (cache == null) return;
    final repository = context.read<BookRepository>();
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context).coverPickFailed;
    // A fresh key: a new path is never served from the image cache.
    final key = 'detail-${DateTime.now().microsecondsSinceEpoch}';
    String? path;
    String? url;
    try {
      if (source != null) {
        final bytes = await _optional<CoverPicker>()?.pick(source);
        if (bytes == null) return;
        path = await cache.saveCover(key, bytes);
      } else {
        url = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => CoverSearchScreen(
              isbn: book.isbn13,
              coverUrl: book.coverUrl,
              query: [book.title, ...book.authors.take(1)].join(' '),
              onNothingFound: () => repository.setCoverNotFound(book.id),
            ),
          ),
        );
        if (url == null) return;
        path = await cache.downloadAndCache(key, url);
      }
    } catch (_) {
      path = null; // camera or photo access denied, storage full
    }
    if (path == null) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
      return;
    }
    await repository.setChosenCover(book.id, path: path, url: url);
    if (mounted) await _load();
  }

  Future<void> _toggleFavorite(Book book) async {
    await context.read<LibraryCubit>().setFavorite(book.id, !book.isFavorite);
    await _load();
  }

  Future<void> _confirmDelete(Book book) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteBookTitle(book.title)),
        content: Text(l10n.deleteBookBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            child: Text(l10n.moveToTrash),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final cubit = context.read<LibraryCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    await cubit.deleteBook(book.id);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.bookDeleted),
        // A SnackBar with an action would otherwise stay until dismissed.
        persist: false,
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => cubit.restoreBook(book.id),
        ),
      ),
    );
    if (widget.onDeleted != null) {
      widget.onDeleted!();
    } else {
      navigator.pop();
    }
  }

  /// The preferred rating style. With [watch] the screen rebuilds when the
  /// setting changes; without a settings cubit the star bar is used.
  RatingDisplay _ratingDisplay(BuildContext context, {bool watch = false}) {
    final settings = watch
        ? context.maybeWatch<SettingsCubit>()
        : context.maybeRead<SettingsCubit>();
    return settings?.state.ratingDisplay ?? RatingDisplay.bar;
  }

  Future<void> _quickRate(Book book) async {
    final rating = await showDialog<double>(
      context: context,
      builder: (_) => _QuickRatingDialog(display: _ratingDisplay(context)),
    );
    if (rating == null || rating <= 0 || !mounted) return;
    await context.read<LibraryCubit>().setRating(
      book.id,
      normalizeRating(rating),
    );
    await _load();
  }

  Future<void> _editReview(Book book) async {
    final review = await showDialog<String>(
      context: context,
      builder: (_) => _ReviewDialog(initial: book.review),
    );
    if (review == null || !mounted) return;
    await context.read<LibraryCubit>().setReview(book.id, review);
    await _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _lending.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    if (book == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final style =
        context.maybeWatch<SettingsCubit>()?.state.bookPageStyle ??
        BookPageStyle.glass;
    final glass = style == BookPageStyle.glass;
    return BlocProvider.value(
      value: _lending,
      child: Theme(
        data: bookPageTheme(Theme.of(context), style),
        child: Builder(
          builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surface,
                gradient: glass
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: const Alignment(0, 0.4),
                        colors: [
                          glassTint(
                            Color(
                              _coverColor ?? placeholderSpineColor(book.title),
                            ),
                            scheme,
                          ),
                          scheme.surface,
                        ],
                      )
                    : null,
              ),
              child: Scaffold(
                extendBodyBehindAppBar: glass,
                appBar: _appBar(context, book),
                body: Builder(
                  builder: (context) => _body(
                    context,
                    book,
                    parallax: glass && !MediaQuery.disableAnimationsOf(context),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  AppBar _appBar(BuildContext context, Book book) {
    final l10n = AppLocalizations.of(context);
    return AppBar(
      title: ListenableBuilder(
        listenable: _scroll,
        builder: (context, _) => AnimatedOpacity(
          opacity: _scroll.hasClients && _scroll.offset > 300 ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          // Screen readers name the page by it even while it is hidden.
          alwaysIncludeSemantics: true,
          child: Text(book.title),
        ),
      ),
      actions: [
        IconButton(
          key: const ValueKey('favorite-toggle'),
          onPressed: () => _toggleFavorite(book),
          icon: Icon(
            book.isFavorite ? Icons.favorite : Icons.favorite_border,
            color: book.isFavorite
                ? Theme.of(context).colorScheme.tertiary
                : null,
          ),
          tooltip: book.isFavorite ? l10n.removeFavorite : l10n.addFavorite,
        ),
        IconButton(
          onPressed: () => _openEdit(context, book),
          icon: const Icon(Icons.edit),
          tooltip: l10n.editBookTitle,
        ),
        IconButton(
          key: const ValueKey('delete-book'),
          onPressed: () => _confirmDelete(book),
          icon: const Icon(Icons.delete_outline),
          tooltip: l10n.deleteBook,
        ),
        // Only a single book can become a slipcase (one level deep).
        if (book.parentId == null && !_hasVolumes)
          PopupMenuButton<void>(
            key: const ValueKey('book-menu'),
            tooltip: l10n.moreActions,
            itemBuilder: (_) => [
              PopupMenuItem(
                key: const ValueKey('split-volumes'),
                onTap: () => _split(book),
                child: Text(l10n.splitVolumesAction),
              ),
            ],
          ),
      ],
    );
  }

  Widget _body(BuildContext context, Book book, {required bool parallax}) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final insets = MediaQuery.paddingOf(context);
    return ListView(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(16, insets.top + 8, 16, insets.bottom + 24),
      children: [
        // The header follows at half speed and is clipped to its own area,
        // so it never shows through the translucent cards.
        ClipRect(
          child: AnimatedBuilder(
            animation: _scroll,
            builder: (context, header) => Transform.translate(
              offset: Offset(
                0,
                parallax && _scroll.hasClients
                    ? math.max(0, _scroll.offset) / 2
                    : 0,
              ),
              child: header,
            ),
            child: _header(context, book),
          ),
        ),
        if (_slipcase case final slipcase?)
          Card(
            child: ListTile(
              key: const ValueKey('slipcase-link'),
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(l10n.partOfSlipcase(slipcase.title)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openBook(slipcase.id),
            ),
          ),
        // Without an ISBN no lookup finds a cover or details (FR-R2-23).
        if (book.isbn13 == null && book.isbn10 == null)
          Card(
            child: ListTile(
              key: const ValueKey('complete-online'),
              leading: const Icon(Icons.travel_explore),
              title: Text(l10n.completeOnline),
              subtitle: Text(l10n.completeOnlineHint),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openEdit(context, book, searchOnline: true),
            ),
          ),
        if (_volumes.isNotEmpty)
          _VolumesSection(volumes: _volumes, onOpen: _openBook)
        else ...[
          Card(
            child: Padding(
              key: const ValueKey('book-status'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(l10n.statusLabel, style: text.titleSmall),
                      ),
                      Expanded(
                        flex: 2,
                        child: DropdownButton<BookStatus>(
                          value: book.status,
                          isExpanded: true,
                          alignment: AlignmentDirectional.centerEnd,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final s in BookStatus.values)
                              DropdownMenuItem(
                                value: s,
                                alignment: AlignmentDirectional.centerEnd,
                                child: Text(statusLabel(l10n, s)),
                              ),
                          ],
                          onChanged: (s) => _setStatus(book, s),
                        ),
                      ),
                    ],
                  ),
                  if (book.status == BookStatus.wishlist)
                    FilledButton.icon(
                      onPressed: () async {
                        await context.read<LibraryCubit>().moveToLibrary(
                          book.id,
                        );
                        await _load();
                      },
                      icon: const Icon(Icons.library_add),
                      label: Text(l10n.moveToLibrary),
                    ),
                  const SizedBox(height: 8),
                  Text(l10n.ratingLabel, style: text.titleSmall),
                  RatingEditor(
                    value: book.rating,
                    display: _ratingDisplay(context, watch: true),
                    // Tapping the star that is already selected clears the rating.
                    onChanged: (v) async {
                      await context.read<LibraryCubit>().setRating(
                        book.id,
                        normalizeRating(v == book.rating ? 0 : v),
                      );
                      await _load();
                    },
                  ),
                ],
              ),
            ),
          ),
          _ReadingTile(book: book, onReturn: _load),
        ],
        if (book.description case final description?
            when description.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.fieldDescription, style: text.titleSmall),
                  const SizedBox(height: 4),
                  FoldingText(
                    description,
                    key: const ValueKey('book-description'),
                  ),
                ],
              ),
            ),
          ),
        Card(
          // Keeps its state when cards above come or go: the sessions stream
          // can be listened to only once.
          key: const ValueKey('book-details'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: StreamBuilder<List<ReadingSession>>(
              stream: _sessions,
              builder: (context, snapshot) => _MetadataTable(
                book: book,
                location: _locationLabel,
                series: _seriesName,
                reading: ReadingSummary.compute(
                  snapshot.data ?? const <ReadingSession>[],
                  manualSeconds: book.readingSeconds ?? 0,
                ),
              ),
            ),
          ),
        ),
        if (_volumes.isEmpty)
          _ReviewTile(review: book.review, onEdit: () => _editReview(book)),
        _NotesTile(bookId: book.id),
        _TagsSection(bookId: book.id),
        _LendingSection(bookId: book.id),
        _LendingHistory(bookId: book.id),
      ],
    );
  }

  Widget _header(BuildContext context, Book book) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 32,
                  offset: Offset(0, 16),
                ),
              ],
            ),
            child: BookCover(
              key: const ValueKey('header-cover'),
              book: book,
              width: 168,
              height: 240,
              iconSize: 56,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          if (book.coverLocalPath == null &&
              _optional<CoverCacheService>() != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  if (_optional<CoverPicker>() != null) ...[
                    IconButton.outlined(
                      key: const ValueKey('detail-cover-camera'),
                      tooltip: l10n.coverFromCamera,
                      icon: const Icon(Icons.photo_camera_outlined),
                      onPressed: () =>
                          _addCover(book, source: CoverPickSource.camera),
                    ),
                    IconButton.outlined(
                      key: const ValueKey('detail-cover-gallery'),
                      tooltip: l10n.coverFromGallery,
                      icon: const Icon(Icons.photo_library_outlined),
                      onPressed: () =>
                          _addCover(book, source: CoverPickSource.gallery),
                    ),
                  ],
                  IconButton.outlined(
                    key: const ValueKey('detail-cover-online'),
                    tooltip: l10n.coverSearchTitle,
                    icon: const Icon(Icons.image_search_outlined),
                    onPressed: () => _addCover(book),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              book.title,
              style: text.headlineSmall,
              textAlign: TextAlign.center,
            ),
          ),
          if (book.subtitle case final subtitle?)
            Text(
              subtitle,
              style: text.titleMedium,
              textAlign: TextAlign.center,
            ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final author in book.authors)
                ActionChip(
                  key: ValueKey('author-chip:$author'),
                  avatar: const Icon(Icons.person_outline, size: 16),
                  label: Text(author),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SimilarBooksScreen.byAuthor(author),
                    ),
                  ),
                ),
              VerificationBadge(book: book),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _setStatus(Book book, BookStatus? status) async {
    if (status == null) return;
    await context.read<LibraryCubit>().setStatus(book.id, status);
    await _load();
    // Finishing an unrated book offers a quick rating (legacy).
    if (status == BookStatus.read &&
        book.status != BookStatus.read &&
        book.rating == 0 &&
        mounted) {
      await _quickRate(book);
    }
  }
}

/// The volumes of a slipcase with its derived status; status, rating and
/// reading data live on the volumes (ADR-0003).
class _VolumesSection extends StatelessWidget {
  final List<Book> volumes;
  final ValueChanged<int> onOpen;

  const _VolumesSection({required this.volumes, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final read = volumes.where((v) => v.status == BookStatus.read).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          key: const ValueKey('volumes-section'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.volumesTitle} (${volumes.length})',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                Chip(
                  label: Text(
                    statusLabel(
                      l10n,
                      slipcaseStatus(volumes.map((v) => v.status)),
                    ),
                  ),
                ),
                Chip(
                  label: Text(l10n.volumesReadProgress(read, volumes.length)),
                ),
              ],
            ),
            for (final volume in volumes)
              ListTile(
                key: ValueKey('volume:${volume.id}'),
                contentPadding: EdgeInsets.zero,
                leading: BookCover(book: volume, width: 32, height: 46),
                title: Text(volume.title),
                subtitle: Text(
                  [
                    statusLabel(l10n, volume.status),
                    if (volume.pageCount case final pages?)
                      l10n.pageCount(pages),
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => onOpen(volume.id),
              ),
          ],
        ),
      ),
    );
  }
}

/// Rating prompt shown when an unrated book is marked as read.
class _QuickRatingDialog extends StatefulWidget {
  final RatingDisplay display;
  const _QuickRatingDialog({required this.display});

  @override
  State<_QuickRatingDialog> createState() => _QuickRatingDialogState();
}

class _QuickRatingDialogState extends State<_QuickRatingDialog> {
  double _value = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      key: const ValueKey('quick-rating'),
      title: Text(l10n.quickRatingTitle),
      content: RatingEditor(
        value: _value,
        display: widget.display,
        onChanged: (v) => setState(() => _value = v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.skip),
        ),
        FilledButton(
          onPressed: _value <= 0 ? null : () => Navigator.pop(context, _value),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// The reader's own review text with an edit action.
class _ReviewTile extends StatelessWidget {
  final String? review;
  final VoidCallback onEdit;
  const _ReviewTile({required this.review, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = review;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.rate_review_outlined),
        title: Text(l10n.reviewTitle),
        subtitle: Text(text == null || text.isEmpty ? l10n.noReviewYet : text),
        trailing: IconButton(
          key: const ValueKey('edit-review'),
          icon: const Icon(Icons.edit_outlined),
          tooltip: l10n.editReview,
          onPressed: onEdit,
        ),
        onTap: onEdit,
      ),
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  final String? initial;
  const _ReviewDialog({required this.initial});

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.editReview),
      content: TextField(
        key: const ValueKey('review-field'),
        controller: _controller,
        autofocus: true,
        minLines: 4,
        maxLines: 10,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(hintText: l10n.reviewHint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Entry point to the reading-progress screen with a one-line summary.
class _ReadingTile extends StatelessWidget {
  final Book book;
  final Future<void> Function() onReturn;
  const _ReadingTile({required this.book, required this.onReturn});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final total = book.pageCount;
    final hasTotal = total != null && total > 0;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.auto_stories),
        title: Text(l10n.readingTitle),
        subtitle: Text(
          book.status == BookStatus.read && book.currentPage == 0
              ? statusLabel(l10n, book.status)
              : hasTotal
              ? l10n.pageOfTotal(book.currentPage, total)
              : l10n.pageOnly(book.currentPage),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => ReadingScreen(bookId: book.id)),
          );
          await onReturn();
        },
      ),
    );
  }
}

class _TagsSection extends StatelessWidget {
  final int bookId;
  const _TagsSection({required this.bookId});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return StreamBuilder<List<Tag>>(
      stream: context.read<TagRepository>().watchTagsForBook(bookId),
      builder: (context, snapshot) {
        final tags = snapshot.data ?? const <Tag>[];
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.sell_outlined),
                const SizedBox(width: 16),
                Expanded(
                  child: tags.isEmpty
                      ? Text(l10n.noTagsYet)
                      : Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final tag in tags)
                              ActionChip(
                                key: ValueKey('tag-chip:${tag.id}'),
                                label: Text(tag.name),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        SimilarBooksScreen.byTag(tag),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: l10n.editTags,
                  onPressed: () => BookTagPickerSheet.show(context, bookId),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _NotesTile extends StatelessWidget {
  final int bookId;
  const _NotesTile({required this.bookId});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return StreamBuilder<List<BookNote>>(
      stream: context.read<NotesRepository>().watchNotes(bookId),
      builder: (context, snapshot) {
        final count = snapshot.data?.length ?? 0;
        return Card(
          child: ListTile(
            leading: const Icon(Icons.format_quote),
            title: Text(l10n.notesTitle),
            subtitle: Text(l10n.notesCount(count)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => NotesScreen(bookId: bookId)),
            ),
          ),
        );
      },
    );
  }
}

class _MetadataTable extends StatelessWidget {
  final Book book;
  final ReadingSummary reading;
  final String? location;
  final String? series;
  const _MetadataTable({
    required this.book,
    required this.reading,
    this.location,
    this.series,
  });

  /// "Name, volume 2"; the volume alone when the series has no name.
  String? _series(AppLocalizations l10n, String locale) {
    final volume = book.seriesVolume;
    if (volume == null) return series;
    final number = NumberFormat.decimalPattern(locale).format(volume);
    final name = series;
    return name == null ? number : l10n.seriesVolumeValue(name, number);
  }

  static String _time(AppLocalizations l10n, Duration time) =>
      time <= Duration.zero
      ? ''
      : l10n.readingDuration(time.inHours, time.inMinutes % 60);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final price = book.priceCents;
    final started = reading.startedAt;
    // Set to "read" without a session: the date is on the book.
    final finished =
        reading.finishedAt ??
        (book.status == BookStatus.read ? book.finishedAt : null);
    final rows = <(String, String?, _Open?)>[
      (l10n.fieldLocation, location, null),
      // One ISBN is enough for the reader; both numbers stay in the data.
      (l10n.fieldIsbn, book.isbn13 ?? book.isbn10, null),
      (l10n.genreLabel, book.genre, null),
      (
        l10n.publisherLabel,
        book.publisher,
        book.publisher == null
            ? null
            : (
                tooltip: l10n.publisherBooks,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        SimilarBooksScreen.byPublisher(book.publisher!),
                  ),
                ),
              ),
      ),
      (l10n.yearLabel, book.publishedYear?.toString(), null),
      (
        l10n.pagesLabel,
        book.pageCount == null ? null : formatCount(context, book.pageCount!),
        null,
      ),
      (l10n.languageLabel, book.language, null),
      (
        l10n.formatLabel,
        book.format == null ? null : formatLabel(l10n, book.format!),
        null,
      ),
      (
        series == null ? l10n.seriesVolumeLabel : l10n.seriesLabel,
        _series(l10n, locale),
        null,
      ),
      (l10n.olidLabel, book.olid, null),
      (
        l10n.priceLabel,
        price == null ? null : formatPriceCents(price, locale),
        null,
      ),
      (
        l10n.receivedAtLabel,
        book.receivedAt == null ? null : formatDate(context, book.receivedAt!),
        null,
      ),
      (
        l10n.fieldReceivedAs,
        book.receivedAs == null
            ? null
            : receivedAsLabel(l10n, book.receivedAs!),
        null,
      ),
      (l10n.dateAddedLabel, formatDate(context, book.createdAt), null),
      (l10n.dateModifiedLabel, formatDate(context, book.updatedAt), null),
      (
        l10n.readingStartedLabel,
        started == null ? null : formatDate(context, started),
        null,
      ),
      (
        l10n.readingFinishedLabel,
        finished == null ? null : formatDate(context, finished),
        null,
      ),
      // The period (when it was read) and the time (how long actually) differ.
      (
        l10n.readingSpanLabel,
        reading.spanDays == null ? null : l10n.daysCount(reading.spanDays!),
        null,
      ),
      (l10n.readingTimeLabel, _time(l10n, reading.readingTime), null),
    ];
    return Column(
      children: [
        for (final (label, value, open) in rows)
          if (value != null && value.isNotEmpty)
            _CopyableRow(label: label, value: value, open: open),
      ],
    );
  }
}

/// Lists the books sharing a value of the book, e.g. its publisher
/// (FR-07-07).
typedef _Open = ({String tooltip, VoidCallback onTap});

/// One label/value line whose value can be selected and copied in one tap.
class _CopyableRow extends StatelessWidget {
  final String label;
  final String value;

  final _Open? open;
  const _CopyableRow({required this.label, required this.value, this.open});

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = AppLocalizations.of(context).copiedToClipboard;
    await Clipboard.setData(ClipboardData(text: value));
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: SelectableText(value)),
        if (open case final open?)
          IconButton(
            key: ValueKey('open:$label'),
            icon: const Icon(Icons.library_books_outlined, size: 18),
            tooltip: open.tooltip,
            onPressed: open.onTap,
          ),
        IconButton(
          key: ValueKey('copy:$label'),
          icon: const Icon(Icons.copy, size: 18),
          tooltip: l10n.copyValue(label),
          onPressed: () => _copy(context),
        ),
      ],
    );
  }
}

class _LendingSection extends StatelessWidget {
  final int bookId;
  const _LendingSection({required this.bookId});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BlocBuilder<LendingCubit, LendingState>(
      builder: (context, state) {
        if (state is LendingActive) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: Text(l10n.lentTo(state.lending.borrowerName)),
              trailing: TextButton(
                onPressed: () =>
                    context.read<LendingCubit>().markReturned(state.lending.id),
                child: Text(l10n.markReturned),
              ),
            ),
          );
        }
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: _LendForm(key: const ValueKey('lend-form'), bookId: bookId),
          ),
        );
      },
    );
  }
}

/// Past lendings of the book (returned ones), collapsed by default.
class _LendingHistory extends StatelessWidget {
  final int bookId;
  const _LendingHistory({required this.bookId});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return StreamBuilder<List<LendingData>>(
      stream: context.read<LendingCubit>().history(bookId),
      builder: (context, snapshot) {
        final returned = [
          for (final l in snapshot.data ?? const <LendingData>[])
            if (l.returnedAt != null) l,
        ];
        if (returned.isEmpty) return const SizedBox.shrink();
        return Card(
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: const ValueKey('lending-history'),
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.history),
            title: Text(l10n.lendingHistory(returned.length)),
            children: [
              for (final l in returned)
                ListTile(
                  dense: true,
                  title: Text(l.borrowerName),
                  subtitle: Text(
                    '${formatDate(context, l.lentAt)} – '
                    '${formatDate(context, l.returnedAt!)}',
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LendForm extends StatefulWidget {
  final int bookId;
  const _LendForm({super.key, required this.bookId});

  @override
  State<_LendForm> createState() => _LendFormState();
}

class _LendFormState extends State<_LendForm> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            decoration: InputDecoration(hintText: l10n.borrowerNameHint),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () {
            if (_controller.text.trim().isEmpty) return;
            context.read<LendingCubit>().lend(
              widget.bookId,
              borrowerName: _controller.text.trim(),
            );
            _controller.clear();
          },
          child: Text(l10n.lend),
        ),
      ],
    );
  }
}
