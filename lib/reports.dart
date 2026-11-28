import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xlsx;
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pdf;
import 'package:printing/printing.dart';

import 'backend.dart';
import 'common.dart';
import 'schedule.dart';

class ReportRow {
  const ReportRow(this.id, this.name, this.status, this.time);
  final String id;
  final String name;
  final String status;
  final String time;

  List<String> get cells => [id, name, status, time];
}

class ReportDay {
  const ReportDay(this.day, this.hours, this.rows, {this.completed = true});
  final int day;
  final SessionHours? hours;
  final List<ReportRow> rows;
  final bool completed;

  String get label => dateLabel(dateForDay(day));
  int get present => rows.where((row) => row.status == 'Present').length;
  int get absent => rows.where((row) => row.status == 'Absent').length;
  int get expected => rows.length;
}

class StudentAttendance {
  StudentAttendance(this.id, this.name);

  final String id;
  final String name;
  int attended = 0;
  int absent = 0;
  int get eligible => attended + absent;
  double? get rate => eligible == 0 ? null : attended / eligible;
  String get percentage =>
      rate == null ? '—' : '${(rate! * 100).toStringAsFixed(1)}%';
}

class MonthlyReport {
  const MonthlyReport(this.month, this.days, {this.roster = const {}});
  final DateTime month;
  final List<ReportDay> days;
  final Map<String, String> roster;

  String get label => '${month.year}-${twoDigits(month.month)}';

  Iterable<ReportDay> get sessions =>
      days.where((day) => day.hours != null || day.present > 0);

  List<StudentAttendance> get ranking {
    final students = {
      for (final student in roster.entries)
        student.key: StudentAttendance(student.key, student.value),
    };
    for (final day in sessions) {
      for (final row in day.rows) {
        if (row.id == '—') continue;
        final student = students.putIfAbsent(
          row.id,
          () => StudentAttendance(row.id, row.name),
        );
        if (!day.completed) continue;
        if (row.status == 'Present') student.attended++;
        if (row.status == 'Absent') student.absent++;
      }
    }
    return students.values.toList()..sort((a, b) {
      final score = (b.rate ?? -1).compareTo(a.rate ?? -1);
      if (score != 0) return score;
      final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return name == 0 ? a.id.compareTo(b.id) : name;
    });
  }

  static Future<MonthlyReport> load(Backend backend, DateTime month) async {
    final start = calendarDay(DateTime.utc(month.year, month.month));
    final end = calendarDay(DateTime.utc(month.year, month.month + 1));
    const server = GetOptions(source: Source.server);
    final db = backend.db;
    final results = await Future.wait([
      db
          .collection('profiles')
          .where('status', whereIn: ['active', 'graduated'])
          .get(server),
      db
          .collection('overrides')
          .where('day', isGreaterThanOrEqualTo: start)
          .where('day', isLessThan: end)
          .get(server),
      db
          .collection('attendance')
          .where('day', isGreaterThanOrEqualTo: start)
          .where('day', isLessThan: end)
          .get(server),
    ]);
    final roster = {for (final doc in results[0].docs) doc.id: doc.data()};
    final sorted = roster.entries.toList()
      ..sort(
        (a, b) => (a.value['name'] as String).toLowerCase().compareTo(
          (b.value['name'] as String).toLowerCase(),
        ),
      );
    final overrides = {
      for (final doc in results[1].docs) doc.data()['day']: doc.data(),
    };
    final records = <int, Map<String, Data>>{};
    for (final doc in results[2].docs) {
      final data = doc.data();
      (records[data['day'] as int] ??= {})[data['uid'] as String] = data;
    }
    final now = indiaClock(DateTime.now());
    final today = calendarDay(now);
    final days = <ReportDay>[];
    for (var day = start; day < end; day++) {
      final hours = SessionHours.forDay(day, overrides[day]);
      final recorded = records[day] ?? <String, Data>{};
      final deadline = dateForDay(day)
          .add(Duration(minutes: hours?.close ?? 1440));
      final completed = !now.isBefore(deadline);
      final rows = <ReportRow>[];
      for (final entry in sorted) {
        final data = entry.value;
        final mark = recorded[entry.key];
        final joinedAt = data['approvedAt'];
        final graduatedAt = data['graduatedAt'];
        final eligible =
            joinedAt is Timestamp &&
            indiaClock(joinedAt.toDate()).isBefore(deadline) &&
            (graduatedAt is! Timestamp ||
                !indiaClock(graduatedAt.toDate()).isBefore(deadline));
        if (mark == null && (!eligible || hours == null || day > today)) {
          continue;
        }
        rows.add(
          ReportRow(
            data['tsmaId'] as String,
            data['name'] as String,
            mark != null
                ? 'Present'
                : (completed ? 'Absent' : 'Not yet marked'),
            mark == null ? '' : markedTime(mark['markedAt']),
          ),
        );
      }
      for (final entry in recorded.entries.where(
        (entry) => !roster.containsKey(entry.key),
      )) {
        rows.add(
          ReportRow(
            '—',
            'Unavailable profile',
            'Present',
            markedTime(entry.value['markedAt']),
          ),
        );
      }
      days.add(ReportDay(day, hours, rows, completed: completed));
    }
    final cutoff = now.isBefore(dateForDay(end)) ? now : dateForDay(end);
    return MonthlyReport(
      month,
      days,
      roster: {
        for (final data in roster.values)
          if (data['approvedAt'] is Timestamp &&
              indiaClock((data['approvedAt'] as Timestamp).toDate())
                  .isBefore(cutoff))
            data['tsmaId'] as String: data['name'] as String,
      },
    );
  }

  Uint8List excelBytes() {
    final workbook = xlsx.Excel.createExcel();
    final first = workbook.getDefaultSheet()!;
    workbook.rename(first, 'Student Ranking');
    final ranked = workbook['Student Ranking'];
    final summary = workbook['Summary'];
    final details = workbook['Attendance'];
    void append(xlsx.Sheet sheet, List<Object> values, {bool header = false}) {
      final row = sheet.maxRows;
      sheet.appendRow(
        values
            .map(
              (value) => switch (value) {
                xlsx.CellValue cell => cell,
                _ => xlsx.TextCellValue(value.toString()),
              },
            )
            .toList(),
      );
      if (header) {
        for (var column = 0; column < values.length; column++) {
          sheet
              .cell(
                xlsx.CellIndex.indexByColumnRow(
                  columnIndex: column,
                  rowIndex: row,
                ),
              )
              .cellStyle = xlsx.CellStyle(
            bold: true,
          );
        }
      }
    }

    final students = ranking;
    final completed = sessions.where((day) => day.completed).toList();
    append(ranked, ['Attendance report · ${monthLabel(month)}'], header: true);
    append(ranked, ['Scheduled classes', xlsx.IntCellValue(sessions.length)]);
    append(ranked, ['Classes ended', xlsx.IntCellValue(completed.length)]);
    append(ranked, ['Students listed', xlsx.IntCellValue(students.length)]);
    append(ranked, [
      'TSMA ID',
      'Student name',
      'Attended',
      'Absent',
      'Eligible classes',
      'Attendance %',
    ], header: true);
    final rankedThrough = completed.isEmpty
        ? DateTime.utc(month.year, month.month)
        : dateForDay(completed.last.day + 1);
    final lower = 'DATE(${month.year},${month.month},1)';
    final upper =
        'DATE(${rankedThrough.year},${rankedThrough.month},${rankedThrough.day})';
    for (final student in students) {
      final row = ranked.maxRows + 1;
      final id =
          '"="&SUBSTITUTE(SUBSTITUTE(SUBSTITUTE(A$row,"~","~~"),"*","~*"),"?","~?")';
      final filter =
          'Attendance!B:B,$id,Attendance!A:A,">="&$lower,Attendance!A:A,"<"&$upper';
      append(ranked, [
        student.id,
        student.name,
        xlsx.FormulaCellValue('COUNTIFS($filter,Attendance!D:D,"Present")'),
        xlsx.FormulaCellValue('COUNTIFS($filter,Attendance!D:D,"Absent")'),
        xlsx.FormulaCellValue('C$row+D$row'),
        xlsx.FormulaCellValue('IF(E$row=0,"—",C$row/E$row)'),
      ]);
      ranked
          .cell(
            xlsx.CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: row - 1),
          )
          .cellStyle = xlsx.CellStyle(
        numberFormat: xlsx.NumFormat.standard_10,
      );
    }
    append(ranked, ['Percentages use classes that had ended at export time.']);
    append(ranked, [
      'When adding a missed mark, use the student’s TSMA ID to update their percentage.',
    ]);
    append(ranked, [
      'Rows are sorted when exported. You can sort Attendance % again after editing.',
    ]);
    for (var column = 0; column < 6; column++) {
      ranked.setColumnWidth(
        column,
        [22.0, 32.0, 14.0, 14.0, 18.0, 18.0][column],
      );
    }

    append(summary, [
      'Date (IST)',
      'Attendance window',
      'Present',
      'Names listed',
      'Absent',
    ], header: true);
    append(details, [
      'Date (IST)',
      'TSMA ID',
      'Student',
      'Status',
      'Marked at (IST)',
    ], header: true);
    const dates = 'Attendance!A:A';
    const names = 'Attendance!C:C';
    const statuses = 'Attendance!D:D';
    for (final day in sessions) {
      final date = xlsx.DateCellValue.fromDateTime(dateForDay(day.day));
      final summaryRow = summary.maxRows + 1;
      final namedRows = '$dates,A$summaryRow,$names,"<>"';
      append(summary, [
        date,
        day.hours?.window ?? 'Closed',
        xlsx.FormulaCellValue('COUNTIFS($namedRows,$statuses,"Present")'),
        xlsx.FormulaCellValue('COUNTIFS($namedRows)'),
        xlsx.FormulaCellValue('COUNTIFS($namedRows,$statuses,"Absent")'),
      ]);
      for (final row in day.rows) {
        append(details, [date, ...row.cells]);
      }
    }
    final firstDay = 'DATE(${month.year},${month.month},1)';
    final nextMonth = DateTime.utc(month.year, month.month + 1);
    final nextFirstDay = 'DATE(${nextMonth.year},${nextMonth.month},1)';
    append(summary, [
      'Monthly total',
      'Attendance marks',
      xlsx.FormulaCellValue(
        'COUNTIFS($dates,">="&$firstDay,$dates,"<"&$nextFirstDay,$names,"<>",$statuses,"Present")',
      ),
    ], header: true);
    append(summary, [
      'To add a missed name, enter the date, name and Present in a new Attendance row. Copy an existing date cell if available.',
    ]);
    for (var column = 0; column < 5; column++) {
      details.setColumnWidth(column, [16.0, 18.0, 32.0, 20.0, 30.0][column]);
    }
    for (var column = 0; column < 5; column++) {
      summary.setColumnWidth(column, [16.0, 27.0, 13.0, 17.0, 14.0][column]);
    }
    final bytes = workbook.encode();
    if (bytes == null) {
      throw const UserNotice('The spreadsheet could not be generated.');
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> exportExcel() =>
      _save(excelBytes(), 'xlsx', MimeType.microsoftExcel);

  Future<Uint8List> pdfBytes() async {
    final font = pdf.Font.ttf(await rootBundle.load('assets/DejaVuSans.ttf'));
    final document = pdf.Document(theme: pdf.ThemeData.withFont(base: font));
    final students = ranking;
    document.addPage(
      pdf.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (_) => [
          pdf.Center(
            child: pdf.Text(
              'Attendance report · ${monthLabel(month)}',
              style: const pdf.TextStyle(fontSize: 17),
            ),
          ),
          pdf.SizedBox(height: 10),
          pdf.Center(
            child: pdf.Text(
              'Scheduled classes ${sessions.length}   •   Classes ended ${sessions.where((day) => day.completed).length}   •   Students ${students.length}',
              style: const pdf.TextStyle(fontSize: 10),
            ),
          ),
          pdf.SizedBox(height: 14),
          if (students.isEmpty)
            pdf.Center(child: pdf.Text('No students listed for this month.')),
          if (students.isNotEmpty)
            pdf.TableHelper.fromTextArray(
              headers: [
                'TSMA ID',
                'Student name',
                'Attended',
                'Absent',
                'Attendance %',
              ],
              data: [
                for (final student in students)
                  [
                    student.id,
                    student.name,
                    student.attended,
                    student.absent,
                    student.percentage,
                  ],
              ],
              columnWidths: const {1: pdf.FlexColumnWidth(3)},
              headerDecoration: const pdf.BoxDecoration(
                color: PdfColors.grey300,
              ),
              cellStyle: const pdf.TextStyle(fontSize: 9),
              headerStyle: const pdf.TextStyle(fontSize: 9),
            ),
          pdf.SizedBox(height: 10),
          pdf.Text(
            'Percentages use completed classes each student was eligible to attend.',
            style: const pdf.TextStyle(fontSize: 9),
          ),
        ],
      ),
    );
    const headers = ['Date', 'TSMA ID', 'Student', 'Status', 'Marked at (IST)'];
    final rows = <List<String>>[
      for (final day in sessions)
        for (final row in day.rows) [day.label, ...row.cells],
    ];
    document.addPage(
      pdf.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        header: (_) => pdf.Padding(
          padding: const pdf.EdgeInsets.only(bottom: 12),
          child: pdf.Text(
            'The School of Martial Arts  |  Attendance  |  $label (IST)',
            style: const pdf.TextStyle(fontSize: 15),
          ),
        ),
        footer: (context) => pdf.Align(
          alignment: pdf.Alignment.centerRight,
          child: pdf.Text('${context.pageNumber} / ${context.pagesCount}'),
        ),
        maxPages: 250,
        build: (_) => [
          pdf.TableHelper.fromTextArray(
            headers: [
              'Date',
              'Attendance window',
              'Present',
              'Absent',
              'Names listed',
            ],
            data: [
              for (final day in sessions)
                [
                  day.label,
                  day.hours?.window ?? 'Closed',
                  day.present,
                  day.absent,
                  day.expected,
                ],
            ],
            headerDecoration: const pdf.BoxDecoration(color: PdfColors.grey300),
            cellStyle: const pdf.TextStyle(fontSize: 9),
          ),
          pdf.SizedBox(height: 14),
          if (rows.isEmpty) pdf.Text('No attendance rows to display.'),
          if (rows.isNotEmpty)
            pdf.TableHelper.fromTextArray(
              headers: headers,
              data: rows,
              headerDecoration: const pdf.BoxDecoration(
                color: PdfColors.grey300,
              ),
              cellStyle: const pdf.TextStyle(fontSize: 8),
              columnWidths: const {
                0: pdf.FixedColumnWidth(75),
                1: pdf.FixedColumnWidth(105),
                2: pdf.FlexColumnWidth(),
                3: pdf.FixedColumnWidth(100),
                4: pdf.FixedColumnWidth(145),
              },
            ),
        ],
      ),
    );
    return document.save();
  }

  Future<void> exportPdf() async =>
      _save(await pdfBytes(), 'pdf', MimeType.pdf);

  Future<Uint8List> newStudentsPdfBytes(Backend backend) async {
    const indiaOffset = Duration(hours: 5, minutes: 30);
    final start = DateTime.utc(month.year, month.month).subtract(indiaOffset);
    final end = DateTime.utc(month.year, month.month + 1).subtract(indiaOffset);
    final profiles = backend.db.collection('profiles');
    const server = GetOptions(source: Source.server);
    final startDay = calendarDay(DateTime.utc(month.year, month.month));
    final endDay = calendarDay(DateTime.utc(month.year, month.month + 1));
    final results = await Future.wait([
      profiles
          .where('joiningDay', isGreaterThanOrEqualTo: startDay)
          .where('joiningDay', isLessThan: endDay)
          .get(server),
      profiles
          .where(
            'approvedAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(start),
          )
          .where('approvedAt', isLessThan: Timestamp.fromDate(end))
          .get(server),
    ]);
    final students = [
      ...results[0].docs.map((doc) => doc.data()),
      ...results[1].docs
          .map((doc) => doc.data())
          .where(
            (data) => data['joiningDay'] == null && data['source'] != 'roster',
          ),
    ];
    int joinedOn(Data student) =>
        student['joiningDay'] as int? ??
        indiaDay((student['approvedAt'] as Timestamp).toDate());
    students.sort((a, b) => joinedOn(a).compareTo(joinedOn(b)));
    final rows = <List<String>>[];
    for (final student in students) {
      rows.add([
        student['tsmaId'] as String? ?? '—',
        student['name'] as String? ?? '—',
        switch (student['batch']) {
          'weekend' => 'Weekend',
          'fullTime' => 'Full-time',
          _ => '—',
        },
        dateLabel(dateForDay(joinedOn(student))),
      ]);
    }
    final font = pdf.Font.ttf(await rootBundle.load('assets/DejaVuSans.ttf'));
    final document = pdf.Document(theme: pdf.ThemeData.withFont(base: font));
    document.addPage(
      pdf.MultiPage(
        maxPages: 100,
        header: (_) => pdf.Padding(
          padding: const pdf.EdgeInsets.only(bottom: 12),
          child: pdf.Text(
            'New students · ${monthLabel(month)}',
            style: const pdf.TextStyle(fontSize: 16),
          ),
        ),
        build: (_) => [
          pdf.Text('Students joined: ${rows.length}'),
          pdf.SizedBox(height: 10),
          if (rows.isEmpty)
            pdf.Text('No new students joined this month.')
          else
            pdf.TableHelper.fromTextArray(
              headers: const ['TSMA ID', 'Name', 'Batch', 'Joining date (IST)'],
              data: rows,
              headerDecoration: const pdf.BoxDecoration(
                color: PdfColors.grey300,
              ),
            ),
        ],
      ),
    );
    return document.save();
  }

  Future<void> downloadReportPdf(
    Uint8List bytes, {
    required bool newStudents,
  }) => _save(
    bytes,
    'pdf',
    MimeType.pdf,
    baseName: newStudents ? 'TSMA-new-students-$label' : null,
  );

  Future<void> _save(
    Uint8List bytes,
    String extension,
    MimeType mime, {
    String? baseName,
  }) async {
    final name = baseName ?? 'TSMA-attendance-$label';
    final saver = FileSaver.instance;
    if (kIsWeb) {
      await saver.saveFile(
        name: name,
        bytes: bytes,
        fileExtension: extension,
        mimeType: mime,
      );
      return;
    }
    final path = await saver.saveAs(
      name: name,
      bytes: bytes,
      fileExtension: extension,
      mimeType: mime,
    );
    if (path == null || path.isEmpty) {
      throw const UserNotice('No file was saved.');
    }
  }
}

class AttendanceReports extends StatefulWidget {
  const AttendanceReports({super.key, required this.backend});
  final Backend backend;

  @override
  State<AttendanceReports> createState() => _AttendanceReportsState();
}

class _AttendanceReportsState extends State<AttendanceReports>
    with BusyAction<AttendanceReports> {
  late DateTime month = indiaClock(DateTime.now());
  late Future<MonthlyReport> report = MonthlyReport.load(widget.backend, month);

  void changeMonth(int offset) {
    setState(() {
      month = DateTime.utc(month.year, month.month + offset);
      report = MonthlyReport.load(widget.backend, month);
    });
  }

  Future<void> _showReportPdf(
    MonthlyReport report, {
    bool newStudents = false,
  }) async {
    final bytes = newStudents
        ? await report.newStudentsPdfBytes(widget.backend)
        : await report.pdfBytes();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReportPdfPage(
          title: newStudents ? 'New students' : 'Attendance report',
          bytes: bytes,
          download: () =>
              report.downloadReportPdf(bytes, newStudents: newStudents),
        ),
      ),
    );
  }

  void _showClass(ReportDay day) {
    final groups = {
      'Present': day.rows.where((row) => row.status == 'Present'),
      'Absent': day.rows.where((row) => row.status == 'Absent'),
      'Not yet marked': day.rows.where((row) => row.status == 'Not yet marked'),
    };
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(displayDate(dateForDay(day.day))),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (day.rows.isEmpty)
                  const Text('No students are listed for this class.'),
                for (final group in groups.entries)
                  if (day.rows.isNotEmpty &&
                      (group.key != 'Not yet marked' ||
                          group.value.isNotEmpty)) ...[
                    const SizedBox(height: 12),
                    Text(
                      '${group.key} (${group.value.length})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final row in group.value)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(row.name),
                        subtitle: Text(
                          [
                            row.id,
                            if (row.time.isNotEmpty) row.time,
                          ].join(' · '),
                        ),
                      ),
                  ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MonthlyReport>(
    future: report,
    builder: (context, snapshot) {
      final data = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final today = indiaDay(DateTime.now());
      final sessions = data?.sessions.where((day) => day.day <= today).toList()
        ?..sort((a, b) => b.day.compareTo(a.day));
      return FormPage(
        width: 900,
        children: [
          const Heading('Monthly attendance'),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: busy ? null : () => changeMonth(-1),
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
              ),
              Text(monthLabel(month)),
              IconButton(
                onPressed: busy ? null : () => changeMonth(1),
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
              ),
              IconButton(
                onPressed: busy ? null : () => changeMonth(0),
                tooltip: 'Refresh attendance',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (data == null && snapshot.connectionState != ConnectionState.done)
            const LinearProgressIndicator(),
          if (snapshot.hasError) Text(errorText(snapshot.error!)),
          if (data != null) ...[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => perform(() => _showReportPdf(data)),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('View attendance PDF'),
                ),
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => perform(
                          data.exportExcel,
                          success: 'XLSX export ready.',
                        ),
                  icon: const Icon(Icons.table_view_outlined),
                  label: const Text('Export Excel'),
                ),
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => perform(
                          () => _showReportPdf(data, newStudents: true),
                        ),
                  icon: const Icon(Icons.person_add_outlined),
                  label: const Text('View new students PDF'),
                ),
              ],
            ),
            if (sessions!.isEmpty) const Text('No class dates to show yet.'),
            if (sessions.isNotEmpty)
              const Text('Open a class date to see the student names.'),
            for (final day in sessions)
              Card(
                child: ListTile(
                  onTap: () => _showClass(day),
                  title: Text(displayDate(dateForDay(day.day))),
                  trailing: const Icon(Icons.chevron_right),
                  subtitle: day.rows.isEmpty
                      ? Text(
                          day.completed
                              ? 'No students listed'
                              : 'No attendance recorded yet',
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${day.present} present · ${day.absent} absent'
                              '${day.expected > day.present + day.absent ? ' · ${day.expected - day.present - day.absent} not yet marked' : ''}',
                            ),
                            const SizedBox(height: 5),
                            LinearProgressIndicator(
                              value: day.present / day.expected,
                              semanticsLabel: 'Attendance on ${day.label}',
                              semanticsValue:
                                  '${day.present} of ${day.expected}',
                            ),
                          ],
                        ),
                ),
              ),
          ],
        ],
      );
    },
  );
}

class ReportPdfPage extends StatefulWidget {
  const ReportPdfPage({
    super.key,
    required this.title,
    required this.bytes,
    required this.download,
  });
  final String title;
  final Uint8List bytes;
  final Future<void> Function() download;

  @override
  State<ReportPdfPage> createState() => ReportPdfPageState();
}

class ReportPdfPageState extends State<ReportPdfPage>
    with BusyAction<ReportPdfPage> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: 'Download PDF',
          icon: const Icon(Icons.download_outlined),
          onPressed: busy ? null : () => perform(widget.download),
        ),
      ],
    ),
    body: PdfPreview(
      build: (_) async => widget.bytes,
      allowPrinting: false,
      allowSharing: false,
      canChangePageFormat: false,
      canChangeOrientation: false,
      canDebug: false,
    ),
  );
}
