import 'package:material_ui/material_ui.dart';
import 'package:tsma_attendance/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsma_attendance/schedule.dart';

void main() {
  test('IST day changes at 18:30 UTC', () {
    expect(
      dateLabel(dateForDay(indiaDay(DateTime.utc(2026, 11, 21, 18, 29)))),
      '2026-11-21',
    );
    expect(
      dateLabel(dateForDay(indiaDay(DateTime.utc(2026, 11, 21, 18, 30)))),
      '2026-11-22',
    );
  });

  testWidgets('the displayed India time rolls into the next day automatically', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 22, 18, 29, 59);
    await tester.pumpWidget(
      MaterialApp(
        home: IndiaClockBuilder(
          now: () => now,
          builder: (context, local) => Text(
            '${displayDate(local)} · ${displayTime(local.hour * 60 + local.minute)}',
          ),
        ),
      ),
    );
    expect(find.text('Sunday, 22 November 2026 · 11:59 pm'), findsOneWidget);

    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Monday, 23 November 2026 · 12:00 am'), findsOneWidget);

    now = DateTime.utc(2026, 11, 23, 18, 35);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('Tuesday, 24 November 2026 · 12:05 am'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('weekly hours follow the IST calendar', () {
    for (final date in [17, 19, 21]) {
      final hours = SessionHours.forDay(
        calendarDay(DateTime.utc(2026, 11, date)),
        null,
      )!;
      expect(
        [hours.classStart, hours.classEnd, hours.open, hours.close],
        [360, 450, 450, 510],
      );
    }
    final sunday = calendarDay(DateTime.utc(2026, 11, 22));
    final hours = SessionHours.forDay(sunday, null)!;
    expect(
      [hours.classStart, hours.classEnd, hours.open, hours.close],
      [390, 570, 510, 660],
    );
    expect(SessionHours.forDay(sunday, {'mode': 'closed'}), isNull);
    expect(SessionHours.forDay(sunday + 1, null), isNull);
  });

  test('custom hours replace the schedule and support midnight closing', () {
    final hours = SessionHours.forDay(0, {
      'mode': 'custom',
      'classStart': 360,
      'classEnd': 450,
      'open': 420,
      'close': 1440,
    })!;
    expect(hours.window, '07:00–24:00 IST');
    expect(displayTime(hours.close), 'midnight');
  });
}
