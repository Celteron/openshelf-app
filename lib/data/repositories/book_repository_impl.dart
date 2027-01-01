import 'package:drift/drift.dart';
import 'package:openreads/core/helpers/isbn.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/data/database/daos/books_dao.dart';
import 'package:openreads/domain/models/book_draft.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/import.dart';
import 'package:openreads/domain/repositories/book_repository.dart';
import 'package:openreads/domain/models/book_query.dart';

class BookRepositoryImpl implements BookRepository {
  final BooksDao _dao;

  BookRepositoryImpl(this._dao);

  @override
  Stream<List<Book>> watchBooks({
    String? query,
    BookStatus? status,
    int? locationId,
  }) {
    final books = _dao.watchBooks(status: status, locationId: locationId);
    final search = BookQuery(query ?? '');
    if (search.isEmpty) return books;
    return books.map((all) => all.where(search.matches).toList());
  }

  @override
  Future<List<Book>> searchLocal(String query) async {
    final search = BookQuery(query);
    return (await _dao.getAll()).where(search.matches).toList();
  }

  @override
  Future<List<Book>> getAllBooks() => _dao.getAll();

  @override
  Future<Book?> getBook(int id) => _dao.getById(id);

  @override
  Future<int> insertBook(BooksCompanion book) => _dao.insert(book);

  @override
  Future<int> addBook(BookDraft draft) => _dao.insert(_draftToCompanion(draft));

  /// Every change the user makes also moves the "modified" date; covers found
  /// in the background do not.
  Future<void> _change(int id, BooksCompanion book) =>
      _dao.update(id, book.copyWith(updatedAt: Value(DateTime.now())));

  @override
  Future<void> updateRating(int id, double rating) =>
      _change(id, BooksCompanion(rating: Value(rating)));

  @override
  Future<void> updateStatus(int id, BookStatus status) async {
    // Phase 2 (FR-P2-04): record when a book transitions into `read`.
    final current = await _dao.getById(id);
    await _change(
      id,
      BooksCompanion(
        status: Value(status),
        finishedAt: _finishedAt(current, status),
      ),
    );
  }

  static Value<DateTime?> _finishedAt(Book? before, BookStatus status) =>
      status == BookStatus.read && before?.status != BookStatus.read
      ? Value(DateTime.now())
      : const Value.absent();

  BooksCompanion _draftToCompanion(BookDraft draft) {
    // Normalize ISBNs so the canonical 13-digit form is always stored.
    final isbn13 = normalizeIsbn(draft.isbn13) ?? normalizeIsbn(draft.isbn10);
    return BooksCompanion.insert(
      title: draft.title,
      authors: draft.authors,
      editedFields: draft.editedFields.toList(),
      isbn13: Value(isbn13),
      isbn10: Value(cleanIsbn(draft.isbn10)),
      subtitle: Value(draft.subtitle),
      publisher: Value(draft.publisher),
      publishedYear: Value(draft.publishedYear),
      pageCount: Value(draft.pageCount),
      format: Value(draft.format),
      language: Value(draft.language),
      description: Value(draft.description),
      coverUrl: Value(draft.coverUrl),
      coverLocalPath: Value(draft.coverLocalPath),
      olid: Value(draft.olid),
      seriesVolume: Value(draft.seriesVolume),
      status: Value(draft.status),
      rating: Value(draft.rating),
      metadataSource: Value(draft.metadataSource),
      locationId: Value(draft.locationId),
      seriesId: Value(draft.seriesId),
      genre: Value(draft.genre),
      priceCents: Value(draft.priceCents),
      receivedAt: Value(draft.receivedAt),
      receivedAs: Value(draft.receivedAs),
      readingSeconds: Value(draft.readingSeconds),
    );
  }

  @override
  Future<int> insertAll(List<BooksCompanion> books) => _dao.insertAll(books);

  @override
  Future<ImportBatchOutcome> importBatch(
    List<ImportedBook> books, {
    Map<String, int> knownIds = const {},
  }) => _dao.importBatch(books, knownIds: knownIds);

  @override
  Future<void> importExtras(ImportExtras extras) => _dao.importExtras(extras);

  @override
  Future<void> deleteBook(int id) => _dao.trash([id], DateTime.now());

  @override
  Future<void> deleteBooks(List<int> ids) => _dao.trash(ids, DateTime.now());

  @override
  Stream<List<Book>> watchTrashedBooks() => _dao.watchTrashed();

  @override
  Future<void> restoreBook(int id) => _dao.restore(id);

  @override
  Future<void> purgeBook(int id) async {
    await _dao.purge(id);
  }

  @override
  Future<int> emptyTrash() => _dao.emptyTrash();

  @override
  Future<int> trashAllBooks() => _dao.trashAll(DateTime.now());

  @override
  Future<int> deleteAllBooksPermanently() => _dao.deleteAll();

  @override
  Future<List<Book>> getVolumes(int id, {bool includeTrashed = false}) =>
      _dao.getVolumes(id, includeTrashed: includeTrashed);

  @override
  Future<List<int>> splitIntoVolumes(int id, List<VolumeDraft> volumes) async {
    if (volumes.length < 2) {
      throw ArgumentError.value(volumes, 'volumes', 'at least two');
    }
    return _dao.splitIntoVolumes(id, [
      for (final v in volumes) (title: v.title.trim(), pageCount: v.pageCount),
    ], DateTime.now());
  }

  @override
  Future<void> bulkSetFormat(List<int> bookIds, BookFormat format) =>
      _dao.bulkSetFormat(bookIds, format);

  @override
  Future<void> bulkSetAuthors(List<int> bookIds, List<String> authors) =>
      _dao.bulkSetAuthors(bookIds, authors);

  @override
  Future<void> updateFavorite(int id, bool isFavorite) =>
      _change(id, BooksCompanion(isFavorite: Value(isFavorite)));

  @override
  Future<void> setCoverLocalPath(int id, String? path) => _dao.update(
    id,
    BooksCompanion(
      coverLocalPath: Value(path),
      coverNotFound: path == null ? const Value.absent() : const Value(false),
    ),
  );

  @override
  Future<void> setChosenCover(
    int id, {
    required String path,
    String? url,
  }) async {
    final book = await _dao.getById(id);
    if (book == null) return;
    await _change(
      id,
      BooksCompanion(
        coverLocalPath: Value(path),
        coverNotFound: const Value(false),
        coverUrl: url == null ? const Value.absent() : Value(url),
        editedFields: url == null
            ? const Value.absent()
            : Value({...book.editedFields, 'coverUrl'}.toList()),
      ),
    );
  }

  @override
  Future<void> setCoverNotFound(int id) =>
      _dao.update(id, const BooksCompanion(coverNotFound: Value(true)));

  @override
  Future<void> updateReview(int id, String? review) {
    final text = review?.trim();
    return _change(
      id,
      BooksCompanion(review: Value(text == null || text.isEmpty ? null : text)),
    );
  }

  @override
  Future<void> updateBook(int id, BooksCompanion book) => _change(id, book);

  @override
  Future<void> updateBookDraft(int id, BookDraft draft) async {
    final before = await getBook(id);
    final companion = _draftToCompanion(draft);
    // Kept as it is when unchanged: normalizing would drop an odd ISBN that
    // came with an import.
    Value<String?> isbn(String? old, String? edited, Value<String?> value) =>
        old != null && old == edited ? const Value.absent() : value;
    final hasCover = draft.coverUrl != null || draft.coverLocalPath != null;
    final hadCover = before?.coverUrl != null || before?.coverLocalPath != null;
    final Value<bool> coverNotFound;
    if (draft.coverChanged && hadCover && !hasCover) {
      // The user removed it: no background search may bring it back.
      coverNotFound = const Value(true);
    } else if (before != null &&
        ((draft.coverChanged && before.coverUrl != draft.coverUrl) ||
            before.isbn13 != draft.isbn13)) {
      // A new cover URL or ISBN is a new chance to find a cover online.
      coverNotFound = const Value(false);
    } else {
      coverNotFound = const Value.absent();
    }
    await _change(
      id,
      companion.copyWith(
        isbn13: isbn(before?.isbn13, draft.isbn13, companion.isbn13),
        isbn10: isbn(before?.isbn10, draft.isbn10, companion.isbn10),
        coverUrl: draft.coverChanged ? null : const Value.absent(),
        coverLocalPath: draft.coverChanged ? null : const Value.absent(),
        coverNotFound: coverNotFound,
        finishedAt: _finishedAt(before, draft.status),
      ),
    );
  }

  @override
  Future<void> bulkAssignLocation(List<int> bookIds, int? locationId) =>
      _dao.bulkAssignLocation(bookIds, locationId);

  @override
  Future<bool> isbnExists(String isbn13) => _dao.isbnExists(isbn13);
}
