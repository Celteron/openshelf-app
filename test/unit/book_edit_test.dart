import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/data/database/daos/books_dao.dart';
import 'package:openreads/data/repositories/book_repository_impl.dart';
import 'package:openreads/domain/models/book_draft.dart';
import 'package:openreads/domain/models/enums.dart';

void main() {
  late AppDatabase db;
  late BookRepositoryImpl repository;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repository = BookRepositoryImpl(BooksDao(db));
  });

  tearDown(() async {
    await db.close();
  });

  test('updates an existing book and records edited fields', () async {
    final id = await repository.insertBook(
      BooksCompanion.insert(
        title: 'Alter Titel',
        authors: const ['Autor'],
        editedFields: const [],
        metadataSource: const Value(MetadataSource.dnb),
      ),
    );

    await repository.updateBookDraft(
      id,
      const BookDraft(
        title: 'Neuer Titel',
        authors: ['Neuer Autor'],
        publisher: 'Verlag',
        status: BookStatus.read,
        editedFields: {'title', 'authors'},
      ),
    );

    final book = await repository.getBook(id);
    expect(book!.title, 'Neuer Titel');
    expect(book.authors, ['Neuer Autor']);
    expect(book.publisher, 'Verlag');
    expect(book.status, BookStatus.read);
    expect(book.editedFields, containsAll(['title', 'authors']));
  });

  group('a saved form', () {
    final old = DateTime(2025, 3, 1);
    const isbn = '9783161484100';

    Future<Book> edit(
      BookDraft draft, {
      BookStatus status = BookStatus.unread,
      String? coverUrl,
    }) async {
      final id = await repository.insertBook(
        BooksCompanion.insert(
          title: 'T',
          authors: const ['A'],
          editedFields: const [],
          isbn13: const Value(isbn),
          status: Value(status),
          coverUrl: Value(coverUrl),
          createdAt: Value(old),
          updatedAt: Value(old),
        ),
      );
      await repository.updateBookDraft(id, draft);
      return (await repository.getBook(id))!;
    }

    test('marked read gets a finish date, like the status menu', () async {
      const draft = BookDraft(
        title: 'T',
        isbn13: isbn,
        status: BookStatus.read,
      );
      expect((await edit(draft)).finishedAt, isNotNull);
    });

    test('that was already read keeps its finish date', () async {
      const draft = BookDraft(
        title: 'T',
        isbn13: isbn,
        status: BookStatus.read,
      );
      expect((await edit(draft, status: BookStatus.read)).finishedAt, isNull);
    });

    test('counts as a change of the book', () async {
      final book = await edit(const BookDraft(title: 'Neu', isbn13: isbn));
      expect(book.updatedAt.isAfter(old), isTrue);
    });

    test('keeps an ISBN-10 next to the ISBN-13', () async {
      const draft = BookDraft(title: 'T', isbn13: isbn, isbn10: '316148410X');
      expect((await edit(draft)).isbn10, '316148410X');
    });

    test('without the former cover stops the automatic search', () async {
      const draft = BookDraft(title: 'T', isbn13: isbn);
      final book = await edit(draft, coverUrl: 'https://example.org/c.jpg');
      expect(book.coverNotFound, isTrue);
    });
  });

  test('rating, favourite and bulk edits count as a change', () async {
    final old = DateTime(2025, 3, 1);
    final changes = <Future<void> Function(int)>[
      (id) => repository.updateRating(id, 4),
      (id) => repository.updateFavorite(id, true),
      (id) => repository.updateStatus(id, BookStatus.reading),
      (id) => repository.updateReview(id, 'Gut'),
      (id) => repository.bulkSetFormat([id], BookFormat.hardcover),
      (id) => repository.bulkSetAuthors([id], ['B']),
      (id) => repository.bulkAssignLocation([id], null),
    ];
    for (final change in changes) {
      final id = await repository.insertBook(
        BooksCompanion.insert(
          title: 'T',
          authors: const ['A'],
          editedFields: const [],
          updatedAt: Value(old),
        ),
      );
      await change(id);
      final book = (await repository.getBook(id))!;
      expect(book.updatedAt.isAfter(old), isTrue);
    }
  });

  test('bulk author and format edits are remembered as user edits', () async {
    final id = await repository.insertBook(
      BooksCompanion.insert(
        title: 'T',
        authors: const ['A'],
        editedFields: const ['title'],
      ),
    );
    await repository.bulkSetAuthors([id], ['B']);
    await repository.bulkSetFormat([id], BookFormat.hardcover);
    expect((await repository.getBook(id))!.editedFields, [
      'title',
      'authors',
      'format',
    ]);
  });

  test('getAllBooks returns every inserted book', () async {
    await repository.insertBook(
      BooksCompanion.insert(
        title: 'A',
        authors: const [],
        editedFields: const [],
      ),
    );
    await repository.insertBook(
      BooksCompanion.insert(
        title: 'B',
        authors: const [],
        editedFields: const [],
      ),
    );

    final all = await repository.getAllBooks();
    expect(all, hasLength(2));
  });
}
