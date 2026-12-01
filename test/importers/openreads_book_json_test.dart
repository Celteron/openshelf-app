import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/data/importers/openreads_book_json.dart';

void main() {
  Map<String, dynamic> openreadsBook({Object? publisher}) => {
    'title': 'Die Vermessung der Welt',
    'author': 'Daniel Kehlmann',
    'status': 0,
    'rating': 40,
    'publisher': ?publisher,
  };

  test('keeps the publisher of an Openreads backup v3 (FR-07-03)', () {
    final book = bookImportFromOpenreadsJson(
      openreadsBook(publisher: 'Rowohlt'),
    );

    expect(book.publisher, 'Rowohlt');
  });

  test('older backups without a publisher, or a blank one, import as null', () {
    expect(bookImportFromOpenreadsJson(openreadsBook()).publisher, isNull);
    expect(
      bookImportFromOpenreadsJson(openreadsBook(publisher: '  ')).publisher,
      isNull,
    );
    expect(
      bookImportFromOpenreadsJson(openreadsBook(publisher: 42)).publisher,
      isNull,
    );
  });
}
