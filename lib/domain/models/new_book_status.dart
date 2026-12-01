import 'package:openreads/domain/models/enums.dart';

/// Status of a book added while the library shows the [listFilter] list: it
/// belongs to the list the user is looking at (FR-08-03). A new book is not
/// read again, so "re-reading" starts as "reading". Without a filter the
/// [fallback] from the settings applies.
BookStatus newBookStatus({
  required BookStatus? listFilter,
  required BookStatus fallback,
}) => switch (listFilter) {
  null => fallback,
  BookStatus.reReading => BookStatus.reading,
  final status => status,
};
