const _dayMs = 86400000;
const indiaOffset = Duration(hours: 5, minutes: 30);

DateTime indiaClock(DateTime time) => time.toUtc().add(indiaOffset);
int indiaDay(DateTime time) =>
    indiaClock(time).millisecondsSinceEpoch ~/ _dayMs;
int calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    _dayMs;
DateTime dateForDay(int day) =>
    DateTime.fromMillisecondsSinceEpoch(day * _dayMs, isUtc: true);

String dateLabel(DateTime date) =>
    '${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)}';
String twoDigits(int value) => value.toString().padLeft(2, '0');
String timeLabel(int minutes) =>
    '${twoDigits(minutes ~/ 60)}:${twoDigits(minutes % 60)}';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String monthLabel(DateTime date) => '${_months[date.month - 1]} ${date.year}';
String displayDate(DateTime date) =>
    '${_weekdays[date.weekday - 1]}, ${date.day} ${monthLabel(date)}';
String displayTime(int minutes) {
  if (minutes == 1440) return 'midnight';
  final hour = minutes ~/ 60;
  final clockHour = hour % 12 == 0 ? 12 : hour % 12;
  final period = hour < 12 ? 'am' : 'pm';
  return '$clockHour:${twoDigits(minutes % 60)} $period';
}

class SessionHours {
  const SessionHours(this.classStart, this.classEnd, this.open, this.close);

  final int classStart;
  final int classEnd;
  final int open;
  final int close;

  static SessionHours? forDay(int day, Map<String, dynamic>? override) {
    if (override?['mode'] == 'closed') return null;
    if (override?['mode'] == 'custom') {
      return SessionHours(
        override!['classStart'] as int,
        override['classEnd'] as int,
        override['open'] as int,
        override['close'] as int,
      );
    }
    return switch (dateForDay(day).weekday) {
      DateTime.tuesday ||
      DateTime.thursday ||
      DateTime.saturday => const SessionHours(360, 450, 450, 510),
      DateTime.sunday => const SessionHours(390, 570, 510, 660),
      _ => null,
    };
  }

  String get window => '${timeLabel(open)}–${timeLabel(close)} IST';
}
