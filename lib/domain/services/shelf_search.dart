import 'package:openreads/domain/models/shelf_wall.dart';
import 'package:openreads/domain/models/book_query.dart';

/// The books on the wall that match [query], as the ids of their spines
/// (a volume stands for its slipcase), in the order of the wall.
///
/// Same rules as the library search ([BookQuery], FR-07-01).
List<int> findOnShelf(ShelfWall wall, String query) {
  final words = BookQuery(query).words;
  if (words.isEmpty) return const [];

  return [
    for (final row in wall.rows)
      for (final spine in row.spines)
        if (words.every(spine.searchText.contains)) spine.book.id,
  ];
}
