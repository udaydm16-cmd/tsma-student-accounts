import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsma_attendance/reports.dart';
import 'package:tsma_attendance/schedule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final date = DateTime.utc(2026, 11, 22);
  final day = calendarDay(date);
  final report = MonthlyReport(date, [
    ReportDay(day, SessionHours.forDay(day, null), const [
      ReportRow('0007', '=student', 'Present', '2026-11-22  09:15 IST'),
      ReportRow('TSMA-12', 'Student', 'Absent', ''),
    ]),
  ]);

  test('XLSX contains the session and keeps IDs and names as text', () {
    final workbook = Excel.decodeBytes(report.excelBytes());
    final summary = workbook['Summary'].rows;
    final details = workbook['Attendance'].rows;
    const dateCell = DateCellValue(year: 2026, month: 11, day: 22);
    expect(summary[1][0]!.value, dateCell);
    expect(details[1][0]!.value, dateCell);
    expect(
      summary[1][2]!.value,
      const FormulaCellValue(
        'COUNTIFS(Attendance!A:A,A2,Attendance!C:C,"<>",Attendance!D:D,"Present")',
      ),
    );
    expect(
      summary[1][3]!.value,
      const FormulaCellValue('COUNTIFS(Attendance!A:A,A2,Attendance!C:C,"<>")'),
    );
    expect(summary[2][0]!.value, TextCellValue('Monthly total'));
    expect(
      summary[2][2]!.value,
      const FormulaCellValue(
        'COUNTIFS(Attendance!A:A,">="&DATE(2026,11,1),Attendance!A:A,"<"&DATE(2026,12,1),Attendance!C:C,"<>",Attendance!D:D,"Present")',
      ),
    );
    expect(details[1][1]!.value, TextCellValue('0007'));
    expect(details[1][2]!.value, TextCellValue('=student'));
    expect(details[2][3]!.value, TextCellValue('Absent'));
  });

  test(
    'student rankings use completed eligible classes and sort by percentage',
    () {
      final hours = SessionHours.forDay(day, null)!;
      final rankedReport = MonthlyReport(
        date,
        [
          ReportDay(day - 1, hours, const [
            ReportRow('A', 'Asha', 'Present', ''),
            ReportRow('B', 'Bina', 'Absent', ''),
          ]),
          ReportDay(day, hours, const [
            ReportRow('A', 'Asha', 'Absent', ''),
            ReportRow('B', 'Bina', 'Present', ''),
            ReportRow('C', 'Chitra', 'Present', ''),
          ]),
          ReportDay(day + 2, hours, const [
            ReportRow('A', 'Asha', 'Present', ''),
            ReportRow('B', 'Bina', 'Not yet marked', ''),
          ], completed: false),
        ],
        roster: const {'D': 'Deepa'},
      );
      final ranking = rankedReport.ranking;
      expect(ranking.map((student) => student.name), [
        'Chitra',
        'Asha',
        'Bina',
        'Deepa',
      ]);
      expect(ranking.map((student) => student.percentage), [
        '100.0%',
        '50.0%',
        '50.0%',
        '—',
      ]);
      expect(ranking.map((student) => student.eligible), [1, 2, 2, 0]);
      final workbook = Excel.decodeBytes(rankedReport.excelBytes());
      final rows = workbook['Student Ranking'].rows;
      expect(workbook.getDefaultSheet(), 'Student Ranking');
      expect(rows[5][1]!.value, TextCellValue('Chitra'));
      expect(rows[6][1]!.value, TextCellValue('Asha'));
      expect(rows[7][1]!.value, TextCellValue('Bina'));
      expect(rows[8][1]!.value, TextCellValue('Deepa'));
      expect(rows[5][5]!.value, const FormulaCellValue('IF(E6=0,"—",C6/E6)'));
    },
  );

  test('PDF produces an export from the same attendance rows', () async {
    final bytes = await report.pdfBytes();
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
}
