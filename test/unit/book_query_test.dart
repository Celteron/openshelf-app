import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/book_query.dart';

Book book(
  String title, {
  String author = 'Autorin',
  String? subtitle,
  String? publisher,
  String? isbn13,
  String? isbn10,
}) => Book(
  id: 1,
  title: title,
  subtitle: subtitle,
  authors: [author],
  publisher: publisher,
  isbn13: isbn13,
  isbn10: isbn10,
  status: BookStatus.unread,
  rating: 0,
  editedFields: const [],
  currentPage: 0,
  isFavorite: false,
  coverNotFound: false,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

bool matches(Book b, String query) => BookQuery(query).matches(b);

void main() {
  test('ignores case beyond ASCII and folds umlauts and ß', () {
    expect(matches(book('Über Grenzen'), 'über'), isTrue);
    expect(matches(book('Über Grenzen'), 'uber'), isTrue);
    expect(matches(book('A', author: 'Bernhard Müller'), 'MULLER'), isTrue);
    expect(matches(book('Die Straße'), 'strasse'), isTrue);
    expect(matches(book('Les Misérables'), 'miserables'), isTrue);
  });

  test('ignores punctuation in the book and in the query', () {
    expect(matches(book('Harry Potter: Der Stein'), 'potter der'), isTrue);
    expect(matches(book('Tschick'), 'tschick!'), isTrue);
    expect(matches(book('A', author: "Flann O'Brien"), "o'brien"), isTrue);
  });

  test('needs every word, in any order, across fields', () {
    final b = book('Der Herr der Ringe', author: 'J. R. R. Tolkien');

    expect(matches(b, 'ringe herr'), isTrue);
    expect(matches(b, 'tolkien ringe'), isTrue);
    expect(matches(b, 'tolkien hobbit'), isFalse);
  });

  test('searches subtitle and publisher', () {
    expect(matches(book('A', subtitle: 'Ein Sommerroman'), 'sommer'), isTrue);
    expect(matches(book('A', publisher: 'Diogenes'), 'diogenes'), isTrue);
  });

  test('finds an ISBN with or without hyphens', () {
    // Only the ISBN-13 is stored when there is one.
    final b = book('A', isbn13: '9783257228007');

    expect(matches(b, '9783257228007'), isTrue);
    expect(matches(b, '978-3-257-22800-7'), isTrue);
    expect(matches(b, '978-3-446'), isFalse);
  });

  test('an ISBN-10 query finds the stored ISBN-13', () {
    // Check digits differ (4 vs. 9), so no substring match by chance.
    final b = book('A', isbn13: '9783499234569');

    expect(matches(b, '3-499-23456-4'), isTrue);
    expect(matches(b, '3499234564'), isTrue);
    expect(matches(b, '342315263X'), isFalse);
  });

  test('a hyphenated range in the book is found as typed', () {
    final b = book(
      'Der Erste Weltkrieg 1914-1918',
      isbn13: '978-3-257-22800-7',
    );

    expect(matches(b, '1914-1918'), isTrue);
    expect(matches(b, '1914'), isTrue);
    expect(matches(b, '9783257228007'), isTrue);
  });

  test('decomposed umlauts (NFD) fold like composed ones', () {
    const nfd = 'Mu\u0308ller';
    expect(matches(book('A', author: nfd), 'müller'), isTrue);
    expect(matches(book('A', author: 'Müller'), nfd), isTrue);
  });

  test('an empty or blank query matches everything', () {
    expect(BookQuery('').isEmpty, isTrue);
    expect(BookQuery('  ?! ').isEmpty, isTrue);
    expect(matches(book('A'), '   '), isTrue);
  });

  test('searchText folds every field the same way', () {
    expect(
      bookSearchText(book('Ärger', author: 'Zoë', publisher: 'S. Fischer')),
      contains('arger'),
    );
  });
}
