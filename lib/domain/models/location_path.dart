import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/library_sort.dart';

/// A place with its full path ("Living room › Shelf › Compartment"): several
/// rooms can each have a "Compartment 1".
typedef LocationPath = ({int id, String label});

/// Every location with its path, in the order of the tree.
List<LocationPath> locationPaths(List<Location> locations) {
  final known = {for (final l in locations) l.id};
  final byParent = <int?, List<Location>>{};
  for (final l in locations) {
    final parent = known.contains(l.parentId) ? l.parentId : null;
    (byParent[parent] ??= []).add(l);
  }
  final paths = <LocationPath>[];
  void walk(int? parent, String prefix) {
    final children = [...?byParent[parent]]
      ..sort(
        (a, b) => a.sortOrder != b.sortOrder
            ? a.sortOrder.compareTo(b.sortOrder)
            : textSortKey(a.name).compareTo(textSortKey(b.name)),
      );
    for (final l in children) {
      paths.add((id: l.id, label: '$prefix${l.name}'));
      walk(l.id, '$prefix${l.name} › ');
    }
  }

  walk(null, '');
  return paths;
}
