import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pdf;
import 'package:material_ui/material_ui.dart';

import 'backend.dart';
import 'brand.dart';
import 'common.dart';
import 'schedule.dart';
import 'reports.dart' show ReportPdfPage;

class AdminFees extends StatefulWidget {
  const AdminFees({super.key, required this.backend});
  final Backend backend;

  @override
  State<AdminFees> createState() => _AdminFeesState();
}

enum FeeType {
  classes('Class fees'),
  belt('Belt fees'),
  equipment('Equipment fees');

  const FeeType(this.label);
  final String label;

  String key(DateTime month) =>
      this == classes ? _period(month) : '${_period(month)}_$name';

  static FeeType fromKey(String key) => switch (key.split('_').last) {
    'belt' => belt,
    'equipment' => equipment,
    _ => classes,
  };
}

DateTime _feeMonth(String key) => DateTime.parse('${key.split('_').first}-01');

String _period(DateTime date) => '${date.year}-${twoDigits(date.month)}';
String _rupees(int paise) => '₹${(paise / 100).toStringAsFixed(2)}';
DateTime _deadline(DateTime month) =>
    DateTime.utc(month.year, month.month + 1, 0);

String _status(Data? fee, DateTime month, DateTime now) {
  if (fee == null) return 'Not assigned';
  final due = calendarDay(_deadline(month));
  if (fee['status'] == 'paid') {
    final paidAt = fee['paidAt'];
    final late = paidAt is Timestamp ? indiaDay(paidAt.toDate()) - due : 0;
    return late > 0 ? 'Paid · $late days late' : 'Paid';
  }
  final late = calendarDay(now) - due;
  return late > 0 ? 'Overdue · $late days' : 'Due';
}

Data _newFee(int amount, String uid) => {
  'amountPaise': amount,
  'currency': 'INR',
  'status': 'due',
  'createdAt': FieldValue.serverTimestamp(),
  'createdBy': uid,
};

typedef _RegisterRow = ({QueryDocumentSnapshot<Data> student, Data? fee});

class _AdminFeesState extends State<AdminFees> with BusyAction<AdminFees> {
  final today = indiaClock(DateTime.now());
  late DateTime month = DateTime.utc(today.year, today.month);
  late final roster = widget.backend.db
      .collection('profiles')
      .where('status', whereIn: ['active', 'graduated', 'contactPending'])
      .snapshots();
  String search = '';
  QuerySnapshot<Data>? loaded;
  DateTime? loadedMonth;
  FeeType feeType = FeeType.classes;
  Future<List<_RegisterRow>>? register;

  Future<List<_RegisterRow>> _load(
    List<QueryDocumentSnapshot<Data>> students,
    DateTime selected,
    FeeType type,
  ) async {
    final rows = <_RegisterRow>[];
    for (var i = 0; i < students.length; i += 20) {
      rows.addAll(
        await Future.wait(
          students.skip(i).take(20).map((student) async {
            final fee = await student.reference
                .collection('fees')
                .doc(type.key(selected))
                .get(const GetOptions(source: Source.server));
            return (student: student, fee: fee.data());
          }),
        ),
      );
    }
    return rows;
  }

  void _refresh() => setState(() => loadedMonth = null);

  Future<void> _applyAll(List<_RegisterRow> rows) async {
    final eligible = rows
        .where(
          (row) => row.student.get('status') == 'active' && row.fee == null,
        )
        .toList();
    final fee = await showDialog<({String period, int amount})>(
      context: context,
      builder: (_) =>
          _FeeDialog(period: feeType.key(month), forAll: eligible.length),
    );
    if (fee == null || !mounted) return;
    final actor = widget.backend.auth.currentUser;
    if (actor == null) throw const UserNotice('Please sign in again.');
    var added = 0;
    var failed = 0;
    for (var i = 0; i < eligible.length; i += 10) {
      await Future.wait(
        eligible.skip(i).take(10).map((row) async {
          try {
            final ref = row.student.reference
                .collection('fees')
                .doc(fee.period);
            final created = await widget.backend.db.runTransaction((tx) async {
              final existing = await tx.get(ref);
              if (existing.exists) return false;
              tx.set(ref, _newFee(fee.amount, actor.uid));
              return true;
            });
            if (created) added++;
          } catch (_) {
            failed++;
          }
        }),
      );
    }
    if (!mounted) return;
    _refresh();
    showNotice(
      context,
      failed == 0
          ? 'Fee assigned to $added students.'
          : 'Assigned to $added students. $failed could not be saved. Apply again to retry those still unassigned.',
    );
  }

  Future<void> _report(List<_RegisterRow> rows) async {
    final assigned = rows.where((row) => row.fee != null).toList();
    final selected = month;
    final type = feeType;
    final font = pdf.Font.ttf(await rootBundle.load('assets/DejaVuSans.ttf'));
    final report = pdf.Document(theme: pdf.ThemeData.withFont(base: font));
    report.addPage(
      pdf.MultiPage(
        header: (_) => pdf.Padding(
          padding: const pdf.EdgeInsets.only(bottom: 12),
          child: pdf.Text(
            'TSMA ${type.label} · ${monthLabel(selected)}',
            style: const pdf.TextStyle(fontSize: 16),
          ),
        ),
        build: (_) => [
          pdf.Text('Payment due by ${dateLabel(_deadline(selected))}'),
          pdf.SizedBox(height: 10),
          if (assigned.isEmpty)
            pdf.Text('No fees were assigned for this type and month.')
          else
            pdf.TableHelper.fromTextArray(
              headers: ['TSMA ID', 'Student', 'Fee (INR)', 'Payment status'],
              data: [
                for (final row in assigned)
                  [
                    row.student.get('tsmaId') ?? '—',
                    row.student.get('name'),
                    row.fee == null
                        ? '—'
                        : ((row.fee!['amountPaise'] as int) / 100)
                              .toStringAsFixed(2),
                    _status(row.fee, selected, indiaClock(DateTime.now())),
                  ],
              ],
            ),
        ],
      ),
    );
    final bytes = await report.save();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReportPdfPage(
          title: 'Monthly fee report',
          bytes: bytes,
          download: () async {
            final name = 'TSMA-${type.name}-fees-${_period(selected)}';
            if (kIsWeb) {
              await FileSaver.instance.saveFile(
                name: name,
                bytes: bytes,
                fileExtension: 'pdf',
                mimeType: MimeType.pdf,
              );
            } else {
              await FileSaver.instance.saveAs(
                name: name,
                bytes: bytes,
                fileExtension: 'pdf',
                mimeType: MimeType.pdf,
              );
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<QuerySnapshot<Data>>(
    stream: roster,
    builder: (context, snapshot) {
      if (snapshot.hasError) return StatusText(errorText(snapshot.error!));
      if (!snapshot.hasData) return const Loading();
      final source = snapshot.data!.docs;
      if (!identical(loaded, snapshot.data) || loadedMonth != month) {
        loaded = snapshot.data;
        loadedMonth = month;
        final students = [...source]
          ..sort(
            (a, b) => (a.get('name') as String).toLowerCase().compareTo(
              (b.get('name') as String).toLowerCase(),
            ),
          );
        register = _load(students, month, feeType);
      }
      return FutureBuilder<List<_RegisterRow>>(
        future: register,
        builder: (context, result) {
          final rows = result.connectionState == ConnectionState.done
              ? result.data
              : null;
          final now = indiaClock(DateTime.now());
          final paid =
              rows?.where((row) => row.fee?['status'] == 'paid').length ?? 0;
          final due =
              rows?.where((row) => row.fee?['status'] == 'due').length ?? 0;
          final overdue = calendarDay(now) > calendarDay(_deadline(month))
              ? due
              : 0;
          return FormPage(
            width: 820,
            children: [
              const Heading('Monthly fee register'),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous month',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: busy
                        ? null
                        : () => setState(
                            () => month = DateTime.utc(
                              month.year,
                              month.month - 1,
                            ),
                          ),
                  ),
                  Expanded(
                    child: Text(
                      monthLabel(month),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: busy
                        ? null
                        : () => setState(
                            () => month = DateTime.utc(
                              month.year,
                              month.month + 1,
                            ),
                          ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh),
                    onPressed: busy ? null : _refresh,
                  ),
                ],
              ),
              DropdownButtonFormField<FeeType>(
                initialValue: feeType,
                decoration: const InputDecoration(labelText: 'Fee type'),
                items: [
                  for (final type in FeeType.values)
                    DropdownMenuItem(value: type, child: Text(type.label)),
                ],
                onChanged: busy
                    ? null
                    : (type) {
                        if (type != null) {
                          setState(() {
                            feeType = type;
                            loadedMonth = null;
                          });
                        }
                      },
              ),
              Text('Due by ${displayDate(_deadline(month))}'),
              if (result.hasError)
                StatusText(errorText(result.error!))
              else if (rows == null)
                const LinearProgressIndicator()
              else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('$paid paid')),
                    Chip(label: Text('${due - overdue} due')),
                    Chip(label: Text('$overdue overdue')),
                    Chip(
                      label: Text(
                        '${rows.where((row) => row.fee == null).length} not assigned',
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed:
                          busy ||
                              !rows.any(
                                (row) =>
                                    row.fee == null &&
                                    row.student.get('status') == 'active',
                              )
                          ? null
                          : () => perform(() => _applyAll(rows)),
                      icon: const Icon(Icons.group_add_outlined),
                      label: const Text('Apply fee to all'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => perform(() => _report(rows)),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('View fee report'),
                    ),
                  ],
                ),
                if (busy) const LinearProgressIndicator(),
                TextField(
                  onChanged: (value) =>
                      setState(() => search = value.trim().toLowerCase()),
                  decoration: const InputDecoration(
                    labelText: 'Search by student name or TSMA ID',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                for (final row in rows.where(
                  (row) =>
                      '${row.student.get('name')} ${row.student.get('tsmaId')}'
                          .toLowerCase()
                          .contains(search),
                ))
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.receipt_long_outlined),
                      ),
                      title: Text(row.student.get('name') as String),
                      subtitle: Text(
                        '${row.student.get('tsmaId')} · ${_status(row.fee, month, now)}',
                      ),
                      trailing: Text(
                        row.fee == null
                            ? '—'
                            : _rupees(row.fee!['amountPaise'] as int),
                      ),
                      onTap: busy
                          ? null
                          : () async {
                              await Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => FeeHistory(
                                    backend: widget.backend,
                                    uid: row.student.id,
                                    name: row.student.get('name') as String,
                                    canIssue: true,
                                    canCreate:
                                        row.student.get('status') == 'active',
                                    initialPeriod: feeType.key(month),
                                  ),
                                ),
                              );
                              if (mounted) _refresh();
                            },
                    ),
                  ),
              ],
            ],
          );
        },
      );
    },
  );
}

class FeeHistory extends StatefulWidget {
  const FeeHistory({
    super.key,
    required this.backend,
    required this.uid,
    required this.name,
    this.canIssue = false,
    this.canCreate = false,
    this.initialPeriod,
  });
  final Backend backend;
  final String uid;
  final String name;
  final bool canIssue;
  final bool canCreate;
  final String? initialPeriod;

  @override
  State<FeeHistory> createState() => _FeeHistoryState();
}

class _FeeHistoryState extends State<FeeHistory> with BusyAction<FeeHistory> {
  FeeType? selectedType;
  late final fees = widget.backend.profile(widget.uid).collection('fees');
  late final records = fees.snapshots();

  Future<void> _saveFee({QueryDocumentSnapshot<Data>? previous}) async {
    final fee = await showDialog<({String period, int amount})>(
      context: context,
      builder: (_) => _FeeDialog(
        period: previous?.id,
        initialPeriod: widget.initialPeriod,
        paise: previous?.get('amountPaise') as int?,
      ),
    );
    if (fee == null || !mounted) return;
    final actor = widget.backend.auth.currentUser;
    if (actor == null) throw const UserNotice('Please sign in again.');
    final ref = fees.doc(fee.period);
    await widget.backend.db.runTransaction((transaction) async {
      final latest = (await transaction.get(ref)).data();
      if (previous != null) {
        if (latest?['status'] != 'due' ||
            latest?.containsKey('paymentLinkId') == true ||
            latest?['amountPaise'] != previous.get('amountPaise')) {
          throw const UserNotice(
            'This fee changed. Reopen it to review the latest details.',
          );
        }
        transaction.update(ref, {'amountPaise': fee.amount});
      } else {
        if (latest != null) {
          throw const UserNotice('A fee was already issued for this month.');
        }
        transaction.set(ref, _newFee(fee.amount, actor.uid));
      }
    });
    if (mounted) showNotice(context, 'Fee saved.');
  }

  Future<void> _removeFee(QueryDocumentSnapshot<Data> row) async {
    final fee = row.data();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove this fee?'),
        content: Text(
          '${FeeType.fromKey(row.id).label} for ${monthLabel(_feeMonth(row.id))} '
          '(${_rupees(fee['amountPaise'] as int)}) will be removed from '
          '${widget.name}’s fee history and future reports.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remove fee'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.backend.db.runTransaction((transaction) async {
      final current = (await transaction.get(row.reference)).data();
      if (current == null) return;
      if (current['status'] != 'due' ||
          current.containsKey('paymentLinkId') ||
          current['amountPaise'] != fee['amountPaise'] ||
          current['createdAt'] != fee['createdAt']) {
        throw const UserNotice(
          'This fee changed. Review its latest details before removing it.',
        );
      }
      transaction.delete(row.reference);
    });
    if (mounted) showNotice(context, 'Fee removed.');
  }

  Future<void> _recordPaid(QueryDocumentSnapshot<Data> row) async {
    final actor = widget.backend.auth.currentUser;
    if (actor == null) throw const UserNotice('Please sign in again.');
    final amount = row.get('amountPaise') as int;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Record payment received?'),
        content: Text(
          'Confirm you received ${_rupees(amount)} today for ${monthLabel(_feeMonth(row.id))}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Record paid'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.backend.db.runTransaction((transaction) async {
      final current = (await transaction.get(row.reference)).data();
      if (current?['status'] != 'due' ||
          current?['amountPaise'] != amount ||
          current?.containsKey('paymentLinkId') == true) {
        throw const UserNotice('This fee changed. Check its latest status.');
      }
      transaction.update(row.reference, {
        'status': 'paid',
        'paidAt': FieldValue.serverTimestamp(),
        'paidBy': actor.uid,
        'paymentMethod': 'manual',
      });
    });
    if (mounted) showNotice(context, 'Payment recorded.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.canIssue ? 'Student fees' : 'My fees')),
    body: StreamBuilder<QuerySnapshot<Data>>(
      stream: records,
      builder: (context, snapshot) {
        if (snapshot.hasError) return StatusText(errorText(snapshot.error!));
        if (!snapshot.hasData) return const Loading();
        final docs = [...snapshot.data!.docs]
          ..sort((a, b) => b.id.compareTo(a.id));
        final due = docs
            .where((d) => d.get('status') == 'due')
            .fold(0, (total, d) => total + (d.get('amountPaise') as int));
        return FormPage(
          width: 700,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Heading(widget.name),
                    const SizedBox(height: 10),
                    const Text('Outstanding fees'),
                    Text(
                      _rupees(due),
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            color: forest,
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.canCreate)
              FilledButton.icon(
                onPressed: busy ? null : () => perform(() => _saveFee()),
                icon: const Icon(Icons.add),
                label: const Text('Set monthly fee'),
              ),
            DropdownButtonFormField<FeeType?>(
              initialValue: selectedType,
              decoration: const InputDecoration(labelText: 'Fee type'),
              items: [
                const DropdownMenuItem(value: null, child: Text('All fees')),
                for (final type in FeeType.values)
                  DropdownMenuItem(value: type, child: Text(type.label)),
              ],
              onChanged: (type) => setState(() => selectedType = type),
            ),
            const Heading('Fee history'),
            if (docs.isEmpty) const Text('No fees have been assigned yet.'),
            for (final row in docs.where(
              (row) =>
                  selectedType == null ||
                  FeeType.fromKey(row.id) == selectedType,
            ))
              Card(
                child: ListTile(
                  leading: const Icon(Icons.calendar_month_outlined),
                  title: Text(
                    '${FeeType.fromKey(row.id).label} · ${monthLabel(_feeMonth(row.id))}',
                  ),
                  subtitle: Text(
                    '${_rupees(row.get('amountPaise') as int)} · ${_status(row.data(), _feeMonth(row.id), indiaClock(DateTime.now()))}',
                  ),
                  trailing:
                      widget.canIssue &&
                          row.get('status') == 'due' &&
                          !row.data().containsKey('paymentLinkId')
                      ? PopupMenuButton<String>(
                          enabled: !busy,
                          onSelected: (action) => perform(
                            () => switch (action) {
                              'edit' => _saveFee(previous: row),
                              'remove' => _removeFee(row),
                              _ => _recordPaid(row),
                            },
                          ),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'edit',
                              child: Text('Edit fee'),
                            ),
                            PopupMenuItem(
                              value: 'paid',
                              child: Text('Record payment'),
                            ),
                            PopupMenuItem(
                              value: 'remove',
                              child: Text('Remove fee'),
                            ),
                          ],
                        )
                      : null,
                ),
              ),
            if (busy) const LinearProgressIndicator(),
          ],
        );
      },
    ),
  );
}

class _FeeDialog extends StatefulWidget {
  const _FeeDialog({this.period, this.paise, this.initialPeriod, this.forAll});
  final String? period;
  final int? paise;
  final String? initialPeriod;
  final int? forAll;

  @override
  State<_FeeDialog> createState() => _FeeDialogState();
}

class _FeeDialogState extends State<_FeeDialog> {
  late final amount = TextEditingController(
    text: widget.paise == null ? '' : (widget.paise! / 100).toStringAsFixed(2),
  );
  final today = indiaClock(DateTime.now());
  late final initialKey =
      widget.period ?? widget.initialPeriod ?? _period(today);
  late DateTime month = _feeMonth(initialKey);
  late FeeType type = FeeType.fromKey(initialKey);
  String? error;

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  void _submit() {
    final match = RegExp(r'^([0-9]{1,7})(?:\.([0-9]{1,2}))?$')
        .firstMatch(amount.text.trim());
    final paise = match == null
        ? 0
        : int.parse(match.group(1)!) * 100 +
              int.parse((match.group(2) ?? '').padRight(2, '0'));
    if (paise <= 0 || paise > 100000000) {
      setState(() => error = 'Enter ₹0.01 to ₹10,00,000.');
      return;
    }
    Navigator.pop(context, (period: type.key(month), amount: paise));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.forAll != null
          ? 'Apply fee to all'
          : widget.period == null
          ? 'Set monthly fee'
          : 'Edit monthly fee',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (widget.period == null)
              IconButton(
                tooltip: 'Previous month',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(
                  () => month = DateTime.utc(month.year, month.month - 1),
                ),
              ),
            Flexible(child: Text(monthLabel(month))),
            if (widget.period == null)
              IconButton(
                tooltip: 'Next month',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setState(
                  () => month = DateTime.utc(month.year, month.month + 1),
                ),
              ),
          ],
        ),
        if (widget.period == null)
          DropdownButtonFormField<FeeType>(
            initialValue: type,
            decoration: const InputDecoration(labelText: 'Fee type'),
            items: [
              for (final option in FeeType.values)
                DropdownMenuItem(value: option, child: Text(option.label)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => type = value);
            },
          )
        else
          Text(type.label),
        if (type == FeeType.equipment)
          const Text('Includes weapons, gloves and uniforms.'),
        if (widget.forAll case final int count)
          Text(
            'Assign this fee to $count active students with no fee for this month. Existing fees are kept.',
          ),
        const SizedBox(height: 12),
        TextField(
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Fee amount',
            prefixText: '₹ ',
            errorText: error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Save fee')),
    ],
  );
}
