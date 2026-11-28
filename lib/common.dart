import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import 'backend.dart';
import 'schedule.dart';

class IndiaClockBuilder extends StatefulWidget {
  const IndiaClockBuilder({
    super.key,
    required this.builder,
    this.now = DateTime.now,
  });
  final Widget Function(BuildContext, DateTime) builder;
  final DateTime Function() now;

  @override
  State<IndiaClockBuilder> createState() => _IndiaClockBuilderState();
}

class _IndiaClockBuilderState extends State<IndiaClockBuilder>
    with WidgetsBindingObserver {
  Timer? _timer;
  late DateTime _time;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readClock();
  }

  void _readClock() {
    _timer?.cancel();
    final now = widget.now();
    _time = indiaClock(now);
    final untilNextMinute = 60000 - now.millisecondsSinceEpoch % 60000;
    _timer = Timer(
      Duration(milliseconds: untilNextMinute),
      () => setState(_readClock),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_readClock);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _time);
}

mixin BusyAction<T extends StatefulWidget> on State<T> {
  bool busy = false;

  Future<void> perform(
    Future<void> Function() action, {
    String? success,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted && success != null) showNotice(context, success);
    } catch (error) {
      if (mounted) showNotice(context, errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

void showNotice(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

String markedTime(Object? timestamp) {
  if (timestamp is! Timestamp) return 'Awaiting server';
  final local = indiaClock(timestamp.toDate());
  return '${dateLabel(local)}  ${timeLabel(local.hour * 60 + local.minute)} IST';
}

class SignOut extends StatelessWidget {
  const SignOut(this.backend, {super.key});
  final Backend backend;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Sign out',
    icon: const Icon(Icons.logout),
    onPressed: () async {
      final shouldSignOut = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Sign out?'),
          content: const Text('Are you sure you want to sign out?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Sign out'),
            ),
          ],
        ),
      );
      if (shouldSignOut != true || !context.mounted) return;
      try {
        await backend.auth.signOut();
      } catch (error) {
        if (context.mounted) showNotice(context, errorText(error));
      }
    },
  );
}

class FormPage extends StatelessWidget {
  const FormPage({super.key, required this.children, this.width = 540});
  final List<Widget> children;
  final double width;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        itemCount: children.length,
        itemBuilder: (context, index) => children[index],
        separatorBuilder: (context, index) => const SizedBox(height: 14),
      ),
    ),
  );
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.headlineSmall);
}

class EditField extends StatelessWidget {
  const EditField(
    this.controller,
    this.label, {
    super.key,
    this.keyboard,
    this.obscure = false,
    this.isPassword = false,
    this.suffixIcon,
  });
  final TextEditingController controller;
  final String label;
  final TextInputType? keyboard;
  final bool obscure;
  final bool isPassword;
  final Widget? suffixIcon;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    decoration: InputDecoration(labelText: label, suffixIcon: suffixIcon),
    keyboardType: keyboard,
    obscureText: obscure,
    autofillHints: isPassword || obscure
        ? const [AutofillHints.password]
        : keyboard == TextInputType.emailAddress
        ? const [AutofillHints.email]
        : null,
    autocorrect:
        !isPassword && !obscure && keyboard != TextInputType.emailAddress,
  );
}

class StatusText extends StatelessWidget {
  const StatusText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class Loading extends StatelessWidget {
  const Loading({super.key});

  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator());
}
