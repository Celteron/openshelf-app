import 'package:flutter_test/flutter_test.dart';

/// Pumps in real time until [done] holds. For work off the fake clock
/// (isolates, files), which takes as long as the machine needs: a fixed
/// wait passes locally and fails on a slower CI runner.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  await tester.runAsync(() async {
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) {
        throw TestFailure('Not done within $timeout');
      }
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  await tester.pump();
}
