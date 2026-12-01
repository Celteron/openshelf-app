import 'package:flutter_test/flutter_test.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/new_book_status.dart';

void main() {
  test('a book added to a filtered list takes that status (FR-08-03)', () {
    expect(
      newBookStatus(
        listFilter: BookStatus.wishlist,
        fallback: BookStatus.unread,
      ),
      BookStatus.wishlist,
    );
    expect(
      newBookStatus(listFilter: BookStatus.read, fallback: BookStatus.unread),
      BookStatus.read,
    );
  });

  test('a new book is not read again: re-reading becomes reading', () {
    expect(
      newBookStatus(
        listFilter: BookStatus.reReading,
        fallback: BookStatus.unread,
      ),
      BookStatus.reading,
    );
  });

  test('without a list filter the default from the settings applies', () {
    expect(
      newBookStatus(listFilter: null, fallback: BookStatus.wishlist),
      BookStatus.wishlist,
    );
  });
}
