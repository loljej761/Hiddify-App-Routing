import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/window/notifier/window_notifier.dart';
import 'package:hiddify/features/windows_tools/control.dart';

void main() {
  test('M03 wake coalesces due jobs and skips disabled triggers', () {
    final now = DateTime.utc(2026);
    final schedule = WatchSchedule();
    expect(schedule.next, isNull);
    for (final job in WatchJob.values) {
      schedule.configure(job, true, now);
    }
    schedule.configure(WatchJob.apps, false, now);
    final wake = now.add(const Duration(hours: 8));
    expect(schedule.take(wake), {WatchJob.wifi, WatchJob.fallback});
    expect(schedule.take(wake), isEmpty);
    expect(schedule.take(wake.add(const Duration(seconds: 4))), {WatchJob.fallback});
    expect(schedule.take(now), {WatchJob.wifi, WatchJob.fallback});
  });
  test('M09 move back from missing screen, preserve valid negative coordinates and fit work area', () {
    const left = Rect.fromLTWH(-1280, -120, 1280, 920);
    const main = Rect.fromLTWH(0, 0, 1536, 822);
    const saved = Rect.fromLTWH(-1100, 10, 620, 504);
    expect(fitWindowsBounds(saved, [main, left]), saved);
    expect(fitWindowsBounds(saved, [main]), const Rect.fromLTWH(0, 10, 620, 504));
    expect(fitWindowsBounds(saved, []), saved);
    expect(fitWindowsBounds(const Rect.fromLTWH(-60, -200, 1920, 1080), [left, main]), main);
    expect(
      fitWindowsBounds(const Rect.fromLTWH(-490, 750, 380, 254), [main, left]),
      const Rect.fromLTWH(-490, 546, 380, 254),
    );
  });
}
