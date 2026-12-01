import 'package:openreads/core/helpers/isbn.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/library_sort.dart';

/// A search typed by the user, folded once so it can be matched against many
/// books (FR-07-01).
///
/// Case, umlauts/accents and punctuation do not matter, and every word must
/// appear somewhere in the book (title, subtitle, authors, publisher, ISBNs),
/// in any order. SQLite `LIKE` cannot do this: it folds case for ASCII only.
class BookQuery {
  final List<String> words;

  BookQuery(String query) : words = _words(query);

  bool get isEmpty => words.isEmpty;

  bool matches(Book book) {
    if (words.isEmpty) return true;
    final text = bookSearchText(book);
    return words.every(text.contains);
  }

  // Only the ISBN-13 is stored when a book has one, so an ISBN-10 the user
  // types (older books print it) is looked up as its ISBN-13.
  static List<String> _words(String query) => [
    for (final word in searchKey(query).split(' '))
      if (word.isNotEmpty)
        word.length == 10 ? normalizeIsbn(word.toUpperCase()) ?? word : word,
  ];
}

/// Everything a search looks through for [book], folded with [searchKey].
String bookSearchText(Book book) => searchKey(
  [
    book.title,
    ?book.subtitle,
    ...book.authors,
    ?book.publisher,
    ?book.isbn13,
    ?book.isbn10,
  ].join(' '),
);

// Combining marks of decomposed (NFD) text, e.g. "u" + U+0308 for "ü":
// dropped, so they fold like the composed letters textSortKey handles.
final _marks = RegExp(r'\p{M}', unicode: true);
// A hyphen between digits groups an ISBN or a range ("1914-1918"): dropped
// on both sides of a search, so the number stays one word.
final _digitHyphen = RegExp(r'(?<=\d)-(?=[\dxX])');
final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// [textSortKey] with every run of punctuation and whitespace turned into a
/// single space, so "Potter: Der" and "potter der" fold alike. Applied to the
/// query and to the book alike.
String searchKey(String text) => textSortKey(
  text.replaceAll(_marks, '').replaceAll(_digitHyphen, ''),
).replaceAll(_punctuation, ' ').trim();
