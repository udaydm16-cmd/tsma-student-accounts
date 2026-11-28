import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import 'backend.dart';
import 'belts.dart';
import 'brand.dart';
import 'common.dart';
import 'schedule.dart';

class AttendanceProfile extends StatefulWidget {
  const AttendanceProfile({
    super.key,
    required this.backend,
    required this.uid,
    required this.profile,
  });
  final Backend backend;
  final String uid;
  final Data profile;

  @override
  State<AttendanceProfile> createState() => _AttendanceProfileState();
}

class _AttendanceProfileState extends State<AttendanceProfile> {
  final now = indiaClock(DateTime.now());
  late final history = widget.backend
      .attendanceSince(
        widget.uid,
        calendarDay(DateTime.utc(now.year, now.month - 5)),
      )
      .snapshots();
  int period = 1;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Attendance profile')),
    body: FormPage(
      width: 720,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Heading(widget.profile['name'] as String),
                Text('Student ID ${widget.profile['tsmaId']}'),
                if (widget.profile['joiningDay'] case final int day)
                  Text('Joined ${displayDate(dateForDay(day))}'),
                BeltTag(Belt.fromValue(widget.profile['belt'])),
              ],
            ),
          ),
        ),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 1, label: Text('1 month')),
            ButtonSegment(value: 3, label: Text('3 months')),
            ButtonSegment(value: 6, label: Text('6 months')),
          ],
          selected: {period},
          onSelectionChanged: (selection) =>
              setState(() => period = selection.single),
        ),
        StreamBuilder<QuerySnapshot<Data>>(
          stream: history,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return StatusText(errorText(snapshot.error!));
            }
            if (!snapshot.hasData) return const Loading();
            final first = DateTime.utc(now.year, now.month - period + 1);
            final counts = List<int>.filled(
              period == 1 ? (now.day + 6) ~/ 7 : period,
              0,
            );
            for (final mark in snapshot.data!.docs) {
              if (mark.metadata.hasPendingWrites) continue;
              final day = dateForDay(mark.get('day') as int);
              if (day.isBefore(first) || calendarDay(day) > calendarDay(now)) {
                continue;
              }
              final bucket = period == 1
                  ? (day.day - 1) ~/ 7
                  : (day.year - first.year) * 12 + day.month - first.month;
              counts[bucket]++;
            }
            final max = counts.fold(1, (a, b) => a > b ? a : b);
            final total = counts.fold(0, (a, b) => a + b);
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Heading('$total classes present'),
                    Text(
                      period == 1
                          ? monthLabel(now)
                          : '${monthLabel(first)} – ${monthLabel(now)}',
                    ),
                    const SizedBox(height: 16),
                    for (var i = 0; i < counts.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 108,
                              child: Text(
                                period == 1
                                    ? '${i * 7 + 1}–${(i * 7 + 7).clamp(1, now.day)}'
                                    : monthLabel(
                                        DateTime.utc(
                                          first.year,
                                          first.month + i,
                                        ),
                                      ),
                              ),
                            ),
                            Expanded(
                              child: LinearProgressIndicator(
                                value: counts[i] / max,
                                minHeight: 14,
                                borderRadius: BorderRadius.circular(8),
                                color: forest,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text('${counts[i]}'),
                          ],
                        ),
                      ),
                    if (total == 0)
                      const Text('No attendance recorded in this period.'),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    ),
  );
}

class ManualAttendancePage extends StatefulWidget {
  const ManualAttendancePage({super.key, required this.backend});
  final Backend backend;

  @override
  State<ManualAttendancePage> createState() => _ManualAttendancePageState();
}

class _ManualAttendancePageState extends State<ManualAttendancePage>
    with BusyAction<ManualAttendancePage> {
  final day = indiaDay(DateTime.now());
  late final schedule = widget.backend.overrideFor(day).snapshots();
  late final marks = widget.backend.attendanceForDay(day).snapshots();
  late final roster = widget.backend.db
      .collection('profiles')
      .where('status', isEqualTo: 'active')
      .snapshots();
  String search = '';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Manual attendance')),
    body: StreamBuilder<DocumentSnapshot<Data>>(
      stream: schedule,
      builder: (context, session) {
        if (session.hasError) return StatusText(errorText(session.error!));
        if (!session.hasData) return const Loading();
        if (SessionHours.forDay(day, session.data?.data()) == null) {
          return const StatusText('No class is scheduled today.');
        }
        return StreamBuilder<QuerySnapshot<Data>>(
          stream: roster,
          builder: (context, students) => StreamBuilder<QuerySnapshot<Data>>(
            stream: marks,
            builder: (context, attendance) {
              if (students.hasError || attendance.hasError) {
                return StatusText(
                  errorText(students.error ?? attendance.error!),
                );
              }
              if (!students.hasData || !attendance.hasData) {
                return const Loading();
              }
              final present = attendance.data!.docs
                  .where((d) => !d.metadata.hasPendingWrites)
                  .map((d) => d.get('uid') as String)
                  .toSet();
              final matches =
                  students.data!.docs.where((doc) {
                    final data = doc.data();
                    return data['belt'] != 'black' &&
                        '${data['name']} ${data['tsmaId']}'
                            .toLowerCase()
                            .contains(search);
                  }).toList()..sort(
                    (a, b) => (a.get('name') as String).toLowerCase().compareTo(
                      (b.get('name') as String).toLowerCase(),
                    ),
                  );
              return FormPage(
                width: 720,
                children: [
                  Heading(displayDate(dateForDay(day))),
                  const Text(
                    'Tick a student to record them as present for today’s class.',
                  ),
                  TextField(
                    onChanged: (value) =>
                        setState(() => search = value.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      labelText: 'Search by name or TSMA ID',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  if (matches.isEmpty) const Text('No matching students.'),
                  for (final student in matches)
                    Card(
                      child: CheckboxListTile(
                        title: Text(student.get('name') as String),
                        subtitle: Text(
                          '${student.get('tsmaId')}${present.contains(student.id) ? ' · Present' : ''}',
                        ),
                        value: present.contains(student.id),
                        onChanged: busy || present.contains(student.id)
                            ? null
                            : (_) => perform(
                                () => widget.backend.markManually(
                                  student.id,
                                  day,
                                ),
                                success: 'Attendance recorded.',
                              ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    ),
  );
}
