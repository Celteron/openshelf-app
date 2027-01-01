import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:openreads/data/database/app_database.dart';
import 'package:openreads/domain/models/enums.dart';
import 'package:openreads/domain/models/goal_progress.dart';
import 'package:openreads/domain/models/reading_stats.dart';
import 'package:openreads/domain/models/shelf_partition.dart';
import 'package:openreads/domain/models/statistics.dart';
import 'package:openreads/domain/repositories/book_repository.dart';
import 'package:openreads/domain/repositories/goal_repository.dart';
import 'package:openreads/domain/repositories/location_repository.dart';
import 'package:openreads/domain/repositories/reading_repository.dart';
import 'package:rxdart/rxdart.dart';

sealed class StatisticsState {
  const StatisticsState();
}

class StatisticsLoading extends StatisticsState {
  const StatisticsLoading();
}

class StatisticsLoaded extends StatisticsState {
  final BookStatistics statistics;

  /// The goal of the running year, whatever year is selected.
  final GoalProgress? currentGoal;
  const StatisticsLoaded(this.statistics, {this.currentGoal});
}

class StatisticsError extends StatisticsState {
  const StatisticsError();
}

typedef _Input = ({
  int? year,
  List<Book> books,
  ReadingGoal? goal,
  ReadingGoal? currentGoal,
  List<ReadingSession> sessions,
});

/// Computes collection metrics reactively: every book, goal or reading
/// session change recomputes the aggregate (spec §6.5, Phase 2 FR-P2-08).
///
/// The goal and reading repositories are optional so the Phase 1 collection
/// statistics keep working without them.
class StatisticsCubit extends Cubit<StatisticsState> {
  final BookRepository _bookRepository;
  final LocationRepository _locationRepository;
  final GoalRepository? _goalRepository;
  final ReadingRepository? _readingRepository;
  final DateTime Function() _now;
  StreamSubscription<StatisticsState>? _subscription;

  /// The selected year (`null` = all years).
  final _year = BehaviorSubject<int?>.seeded(null);

  StatisticsCubit(
    this._bookRepository,
    this._locationRepository, {
    GoalRepository? goalRepository,
    ReadingRepository? readingRepository,
    DateTime Function()? clock,
  }) : _goalRepository = goalRepository,
       _readingRepository = readingRepository,
       _now = clock ?? DateTime.now,
       super(const StatisticsLoading());

  /// The calendar year the goal card refers to: the selected year, else the
  /// current one.
  int get goalYear => _year.value ?? _now().year;

  int get currentYear => _now().year;

  /// The selected year, or `null` for all years.
  int? get selectedYear => _year.value;

  /// Shows the statistics of one year (`null` = all years).
  void selectYear(int? year) => _year.add(year);

  void load() {
    _subscription?.cancel();
    final sessions =
        _readingRepository?.watchAllSessions() ??
        Stream.value(const <ReadingSession>[]);

    _subscription = _year
        .distinct()
        .switchMap(
          (year) =>
              Rx.combineLatest4<
                List<Book>,
                ReadingGoal?,
                ReadingGoal?,
                List<ReadingSession>,
                _Input
              >(
                _bookRepository.watchBooks(),
                _watchGoal(year ?? currentYear),
                _watchGoal(currentYear),
                sessions,
                (books, goal, currentGoal, sessions) => (
                  year: year,
                  books: books,
                  goal: goal,
                  currentGoal: currentGoal,
                  sessions: sessions,
                ),
              ),
        )
        .asyncMap(_compute)
        .listen(emit, onError: (_) => emit(const StatisticsError()));
  }

  Stream<ReadingGoal?> _watchGoal(int year) =>
      _goalRepository?.watchGoal(year) ?? Stream.value(null);

  GoalProgress? _progress(ReadingGoal? goal, List<Book> books) => goal == null
      ? null
      : GoalProgress.compute(
          year: goal.year,
          target: goal.targetBooks,
          targetPages: goal.targetPages,
          books: books,
          now: _now(),
        );

  Future<StatisticsState> _compute(_Input input) async {
    try {
      final (:year, :books, :goal, :currentGoal, sessions: allSessions) = input;
      // Sessions of the books in scope only (all books, or the year's).
      final scopeIds = year == null
          ? null
          : {
              for (final b in ShelfPartition.of(books).readable)
                if (b.status == BookStatus.read &&
                    BookStatistics.finishedOn(b).year == year)
                  b.id,
            };
      final sessions = scopeIds == null
          ? allSessions
          : [
              for (final s in allSessions)
                if (scopeIds.contains(s.bookId)) s,
            ];
      final locations = await _locationRepository.getLocations();
      return StatisticsLoaded(
        BookStatistics.compute(
          books,
          locations,
          goal: _progress(goal, books),
          reading: ReadingStats.compute(
            sessions,
            manualSeconds: [
              for (final b in ShelfPartition.of(books).readable)
                if (scopeIds == null || scopeIds.contains(b.id))
                  b.readingSeconds ?? 0,
            ].fold(0, (sum, s) => sum + s),
          ),
          year: year,
          sessions: sessions,
          now: _now(),
        ),
        currentGoal: _progress(currentGoal, books),
      );
    } catch (_) {
      return const StatisticsError();
    }
  }

  /// Sets the goal of [year], by default the one the statistics show.
  Future<void> setGoal(int targetBooks, {int? targetPages, int? year}) =>
      _goalRepository?.setGoal(
        year ?? goalYear,
        targetBooks,
        targetPages: targetPages,
      ) ??
      Future.value();

  Future<void> clearGoal({int? year}) =>
      _goalRepository?.clearGoal(year ?? goalYear) ?? Future.value();

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    await _year.close();
    return super.close();
  }
}
