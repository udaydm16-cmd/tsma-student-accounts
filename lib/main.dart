import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'admin.dart';
import 'attendance_profile.dart';
import 'backend.dart';
import 'belts.dart';
import 'brand.dart';
import 'common.dart';
import 'fees.dart';
import 'schedule.dart';

const _phonePreview = bool.fromEnvironment('TSMA_PHONE_PREVIEW');
const _emulators = bool.fromEnvironment('FIREBASE_EMULATORS');
const _host = String.fromEnvironment(
  'EMULATOR_HOST',
  defaultValue: '127.0.0.1',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: _options());
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: false,
    );
    if (_emulators) {
      await FirebaseAuth.instance.useAuthEmulator(_host, 9099);
      FirebaseFirestore.instance.useFirestoreEmulator(_host, 8080);
    }
    runApp(const TsmaApp());
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error is UserNotice ? error.message : 'Firebase could not start. Check the app configuration and restart.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

FirebaseOptions _options() {
  if (_emulators) {
    final platform = kIsWeb
        ? 'web'
        : switch (defaultTargetPlatform) {
            TargetPlatform.android => 'android',
            TargetPlatform.iOS => 'ios',
            _ => 'web',
          };
    return FirebaseOptions(
      apiKey: 'demo-tsma-key',
      appId: '1:123456789:$platform:0123456789abcdef',
      messagingSenderId: '123456789',
      projectId: 'demo-tsma',
      authDomain: 'demo-tsma.firebaseapp.com',
    );
  }
  const authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  const options = FirebaseOptions(
    apiKey: String.fromEnvironment('FIREBASE_API_KEY'),
    appId: String.fromEnvironment('FIREBASE_APP_ID'),
    messagingSenderId: String.fromEnvironment('FIREBASE_SENDER_ID'),
    projectId: String.fromEnvironment('FIREBASE_PROJECT_ID'),
    // Android treats a supplied domain as a custom domain and rejects an empty string.
    authDomain: authDomain == '' ? null : authDomain,
    iosBundleId: String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID'),
  );
  if ([
    options.apiKey,
    options.appId,
    options.messagingSenderId,
    options.projectId,
  ].any((value) => value.isEmpty)) {
    throw const UserNotice(
      'Firebase is unconfigured. Use the local VS Code launch option or follow the README to connect your Spark project.',
    );
  }
  return options;
}

class TsmaApp extends StatefulWidget {
  const TsmaApp({super.key});

  @override
  State<TsmaApp> createState() => _TsmaAppState();
}

class _TsmaAppState extends State<TsmaApp> {
  final backend = Backend();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'TSMA',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.light,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: forest,
        surface: paper,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: paper,
      appBarTheme: const AppBarTheme(
        backgroundColor: paper,
        foregroundColor: forest,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: forest,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: forest,
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 3,
        shadowColor: forest.withValues(alpha: 0.25),
        color: Colors.white,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xffe0e6e1)),
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        height: 68,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Color(0xffdceee5),
      ),
    ),
    home: StreamBuilder<User?>(
      stream: backend.auth.userChanges(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(body: StatusText(errorText(snapshot.error!)));
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Loading());
        }
        final user = snapshot.data;
        if (user == null) return SignIn(backend: backend);
        return AccountGate(
          key: ValueKey(user.uid),
          user: user,
          backend: backend,
        );
      },
    ),
  );
}

class SignIn extends StatefulWidget {
  const SignIn({super.key, required this.backend});
  final Backend backend;

  @override
  State<SignIn> createState() => _SignInState();
}

class _SignInState extends State<SignIn> with BusyAction<SignIn> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool registering = false;
  bool showPassword = false;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final fields = <Widget>[
      AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.centerLeft,
          children: [...previous, ?current],
        ),
        child: Heading(
          key: ValueKey(registering),
          registering ? 'Create a student account' : 'Welcome back',
        ),
      ),
      if (_phonePreview) const Text('Use your TSMA test account to sign in.'),
      EditField(
        email,
        registering || !Backend.studentAccountsEnabled
            ? 'Email'
            : 'Email or TSMA ID',
        keyboard: TextInputType.emailAddress,
      ),
      EditField(
        password,
        'Password',
        obscure: !showPassword,
        isPassword: true,
        suffixIcon: IconButton(
          tooltip: showPassword ? 'Hide password' : 'Show password',
          icon: Icon(
            showPassword
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
          onPressed: () => setState(() => showPassword = !showPassword),
        ),
      ),
      FilledButton(
        onPressed: busy
            ? null
            : () => perform(() async {
                final address = email.text.trim().toLowerCase();
                final secret = password.text;
                if (address.isEmpty || secret.isEmpty) {
                  throw const UserNotice(
                    'Enter your email or TSMA ID and password.',
                  );
                }
                if (registering) {
                  if (secret.length < 8) {
                    throw const UserNotice('Use at least eight characters.');
                  }
                  await widget.backend.registerStudent(address, secret);
                } else if (Backend.studentAccountsEnabled &&
                    !address.contains('@')) {
                  await widget.backend.signInStudent(address, secret);
                } else {
                  await widget.backend.auth.signInWithEmailAndPassword(
                    email: address,
                    password: secret,
                  );
                }
              }),
        child: Text(registering ? 'Continue to email verification' : 'Sign in'),
      ),
      if (!registering)
        OutlinedButton(
          onPressed: busy
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => StudentAccountPage(
                      backend: widget.backend,
                      initialInput: email.text,
                    ),
                  ),
                ),
          child: const Text('Set up or reset password'),
        ),
      if (!_phonePreview)
        TextButton(
          onPressed: busy
              ? null
              : () => setState(() => registering = !registering),
          child: Text(registering ? 'Back to sign in' : 'New student signup'),
        ),
      if (busy) const LinearProgressIndicator(),
    ];
    const banner = TsmaBanner(
      title: 'The School of Martial Arts',
      image: 'assets/brand/team.png',
    );
    final panel = Card(
      child: Padding(
        padding: EdgeInsets.all(wide ? 30 : 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, field) in fields.indexed) ...[
              if (index > 0) const SizedBox(height: 14),
              field,
            ],
          ],
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        leading: const Center(child: TsmaLogo(size: 34)),
        title: const Text('TSMA'),
      ),
      body: FormPage(
        width: wide ? 1060 : 540,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  flex: 6,
                  child: SizedBox(height: 395, child: banner),
                ),
                const SizedBox(width: 28),
                Expanded(flex: 5, child: panel),
              ],
            )
          else ...[
            banner,
            panel,
          ],
        ],
      ),
    );
  }
}

class StudentAccountPage extends StatefulWidget {
  const StudentAccountPage({
    super.key,
    required this.backend,
    required this.initialInput,
  });
  final Backend backend;
  final String initialInput;

  @override
  State<StudentAccountPage> createState() => _StudentAccountPageState();
}

class _StudentAccountPageState extends State<StudentAccountPage>
    with BusyAction<StudentAccountPage> {
  late final id = TextEditingController(
    text: widget.initialInput.contains('@') ? '' : widget.initialInput.trim(),
  );
  late final email = TextEditingController(
    text: widget.initialInput.contains('@') ? widget.initialInput.trim() : '',
  );
  late bool byId =
      Backend.studentAccountsEnabled && !widget.initialInput.contains('@');
  bool submitted = false;

  @override
  void initState() {
    super.initState();
    unawaited(widget.backend.prepareStudentSetup());
  }

  @override
  void dispose() {
    id.dispose();
    email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Set up or reset your password')),
    body: FormPage(
      children: [
        const TsmaBanner(
          title: 'Account access',
          subtitle: 'The School of Martial Arts',
          image: 'assets/brand/instructors.png',
        ),
        if (Backend.studentAccountsEnabled)
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('TSMA ID')),
              ButtonSegment(value: false, label: Text('Email only')),
            ],
            selected: {byId},
            onSelectionChanged: busy
                ? null
                : (selection) {
                    setState(() {
                      byId = selection.single;
                      submitted = false;
                    });
                  },
          ),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          child: byId
              ? EditField(
                  id,
                  'TSMA ID or roll number',
                  key: const ValueKey('id'),
                )
              : const SizedBox.shrink(),
        ),
        EditField(
          email,
          byId ? 'Email on file' : 'Signup email',
          keyboard: TextInputType.emailAddress,
        ),
        Text(
          byId
              ? 'Use the email TSMA has on file. Siblings can enter the same parent email with their own IDs.'
              : 'Use this option if you created your account through New student signup.',
        ),
        FilledButton.icon(
          onPressed: busy
              ? null
              : () => perform(() async {
                  final address = email.text.trim().toLowerCase();
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                      .hasMatch(address)) {
                    throw const UserNotice('Enter a valid email address.');
                  }
                  if (byId) {
                    await widget.backend.requestStudentSetup(id.text, address);
                  } else {
                    await widget.backend.auth.sendPasswordResetEmail(
                      email: address,
                    );
                  }
                  if (mounted) setState(() => submitted = true);
                }),
          icon: const Icon(Icons.mail_outline),
          label: Text(busy ? 'Requesting link…' : 'Email me a password link'),
        ),
        if (submitted)
          Card(
            child: ListTile(
              leading: const Icon(Icons.mark_email_read_outlined),
              title: const Text('Check your email'),
              subtitle: const Text(
                'If the details match an eligible account, a private link will arrive. Check Spam too.',
              ),
            ),
          ),
        if (byId)
          const Text(
            'Using a different email? Ask a TSMA admin to verify your student ID, new email, and joining date.',
          ),
        if (busy) const LinearProgressIndicator(),
      ],
    ),
  );
}

class AccountGate extends StatelessWidget {
  const AccountGate({super.key, required this.user, required this.backend});
  final User user;
  final Backend backend;

  @override
  Widget build(BuildContext context) {
    if (!user.emailVerified) {
      return _frame(VerifyEmail(user: user, backend: backend));
    }
    return StreamBuilder<DocumentSnapshot<Data>>(
      stream: backend.admin(user.uid).snapshots(),
      builder: (context, role) {
        if (role.hasError) return _frame(StatusText(errorText(role.error!)));
        if (!role.hasData) return _frame(const Loading());
        if (role.data!.exists) return AdminConsole(backend: backend);
        return StreamBuilder<DocumentSnapshot<Data>>(
          stream: backend.profile(user.uid).snapshots(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _frame(StatusText(errorText(snapshot.error!)));
            }
            if (!snapshot.hasData) return _frame(const Loading());
            final profile = snapshot.data?.data();
            if (profile == null) {
              return _frame(ProfileForm(backend: backend, user: user));
            }
            if (profile['status'] == 'graduated' ||
                profile['belt'] == 'black') {
              return _frame(
                const StatusText(
                  'Black Belt · Student access closed. Contact TSMA about staff access.',
                ),
              );
            }
            if (profile['status'] == 'declined') {
              return _frame(
                const StatusText(
                  'TSMA declined your application. Contact the school if you have questions.',
                ),
              );
            }
            if (profile['status'] != 'active') {
              return _frame(
                const StatusText(
                  'Your application is pending. You can sign out and return once a TSMA admin approves it.',
                ),
              );
            }
            return _frame(
              StudentConsole(backend: backend, user: user, profile: profile),
            );
          },
        );
      },
    );
  }

  Widget _frame(Widget body) => Scaffold(
    appBar: AppBar(title: const Text('TSMA'), actions: [SignOut(backend)]),
    body: body,
  );
}

class ProfileForm extends StatefulWidget {
  const ProfileForm({super.key, required this.backend, required this.user});
  final Backend backend;
  final User user;

  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm>
    with BusyAction<ProfileForm> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final reason = TextEditingController();
  String? batch;

  final legacyId = TextEditingController();
  int? joiningDay;
  Belt requestedBelt = Belt.white;

  @override
  void dispose() {
    legacyId.dispose();
    name.dispose();
    phone.dispose();
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormPage(
    children: [
      const Heading('Student details'),
      Text(widget.user.email ?? ''),
      EditField(name, 'Full name'),
      EditField(phone, 'Phone number', keyboard: TextInputType.phone),
      EditField(reason, 'Reason for joining the class'),
      DropdownButtonFormField<String>(
        decoration: const InputDecoration(labelText: 'Preferred batch'),
        items: const [
          DropdownMenuItem(value: 'weekend', child: Text('Weekend')),
          DropdownMenuItem(value: 'fullTime', child: Text('Full-time')),
        ],
        onChanged: busy ? null : (value) => setState(() => batch = value),
      ),
      DropdownButtonFormField<Belt>(
        initialValue: requestedBelt,
        decoration: const InputDecoration(
          labelText: 'Current belt',
          helperText: 'Leave White if TSMA has not assigned a belt.',
        ),
        items: [
          for (final belt in Belt.values)
            DropdownMenuItem(value: belt, child: Text(belt.label)),
        ],
        onChanged: busy
            ? null
            : (belt) {
                if (belt != null) setState(() => requestedBelt = belt);
              },
      ),
      EditField(legacyId, 'Existing TSMA ID (optional)'),
      OutlinedButton.icon(
        onPressed: busy
            ? null
            : () async {
                final now = indiaClock(DateTime.now());
                final today = DateTime(now.year, now.month, now.day);
                final date = await showDatePicker(
                  context: context,
                  initialDate: joiningDay == null
                      ? today
                      : dateForDay(joiningDay!),
                  firstDate: DateTime(1900),
                  lastDate: today,
                  helpText: 'Choose your joining date',
                );
                if (date != null && mounted) {
                  setState(() => joiningDay = calendarDay(date));
                }
              },
        icon: const Icon(Icons.calendar_today_outlined),
        label: Text(
          joiningDay == null
              ? 'Choose joining date'
              : displayDate(dateForDay(joiningDay!)),
        ),
      ),
      FilledButton(
        onPressed: busy
            ? null
            : () => perform(() async {
                final fullName = name.text.trim();
                final number = phone.text.replaceAll(RegExp(r'[\s()-]'), '');
                if (fullName.length < 2 || fullName.length > 120) {
                  throw const UserNotice(
                    'Enter a name between 2 and 120 characters.',
                  );
                }
                if (!RegExp(r'^\+?[0-9]{7,15}$').hasMatch(number)) {
                  throw const UserNotice(
                    'Enter a valid phone number with 7 to 15 digits.',
                  );
                }
                final joinReason = reason.text.trim();
                final selectedBatch = batch;
                if (joinReason.isEmpty || joinReason.length > 500) {
                  throw const UserNotice(
                    'Enter a reason of up to 500 characters.',
                  );
                }
                if (selectedBatch == null) {
                  throw const UserNotice('Select Weekend or Full-time.');
                }
                final input = legacyId.text.trim().toUpperCase();
                final roll = RegExp(r'^(?:TSMA[ -]?)?([0-9]{1,3})$')
                    .firstMatch(input);
                final numberOnFile = int.tryParse(roll?.group(1) ?? '');
                if (input.isNotEmpty &&
                    (numberOnFile == null ||
                        numberOnFile < 1 ||
                        numberOnFile >= 700)) {
                  throw const UserNotice(
                    'Enter your original TSMA ID or contact TSMA.',
                  );
                }
                final day = joiningDay;
                if (day == null ||
                    (input.isEmpty && day != indiaDay(DateTime.now()))) {
                  throw const UserNotice(
                    'Choose your original joining date if you have an ID, or today’s date if you are new.',
                  );
                }
                await widget.backend.submitProfile(
                  widget.user,
                  fullName,
                  number,
                  joinReason,
                  selectedBatch,
                  joiningDay: day,
                  requestedBelt: requestedBelt,
                  requestedId: numberOnFile == null
                      ? null
                      : 'TSMA-${numberOnFile.toString().padLeft(3, '0')}',
                );
              }),
        child: const Text('Submit for approval'),
      ),
      const Text(
        'Enter your ID if TSMA has already provided one, or contact TSMA. New students can leave the ID blank.',
      ),
    ],
  );
}

class VerifyEmail extends StatefulWidget {
  const VerifyEmail({super.key, required this.user, required this.backend});
  final User user;
  final Backend backend;

  @override
  State<VerifyEmail> createState() => _VerifyEmailState();
}

class _VerifyEmailState extends State<VerifyEmail>
    with BusyAction<VerifyEmail> {
  bool sent = false;

  @override
  void initState() {
    super.initState();
    if (widget.backend.takeAutomaticVerification(widget.user)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !busy) unawaited(_sendVerification());
      });
    }
  }

  Future<void> _sendVerification() => perform(() async {
    await widget.user.sendEmailVerification();
    if (mounted) setState(() => sent = true);
  }, success: 'Verification email sent.');

  @override
  Widget build(BuildContext context) => FormPage(
    children: [
      const Heading('Verify your email'),
      Text(
        sent
            ? 'Check ${widget.user.email} for your link, including Spam. Open it, then return here.'
            : 'Your verification link goes to ${widget.user.email}. Open it, then return here.',
      ),
      FilledButton(
        onPressed: busy ? null : _sendVerification,
        child: Text(
          sent ? 'Resend verification email' : 'Send verification email',
        ),
      ),
      OutlinedButton(
        onPressed: busy
            ? null
            : () => perform(() async {
                await widget.user.reload();
                final refreshed = FirebaseAuth.instance.currentUser;
                if (refreshed?.emailVerified != true) {
                  throw const UserNotice(
                    'Open the verification link in your email first.',
                  );
                }
                await refreshed!.getIdToken(true);
              }),
        child: const Text('I verified my email'),
      ),
    ],
  );
}

class StudentConsole extends StatefulWidget {
  const StudentConsole({
    super.key,
    required this.backend,
    required this.user,
    required this.profile,
  });
  final Backend backend;
  final User user;
  final Data profile;

  @override
  State<StudentConsole> createState() => _StudentConsoleState();
}

class _StudentConsoleState extends State<StudentConsole>
    with BusyAction<StudentConsole> {
  late final _history = widget.backend.history(widget.user.uid).snapshots();

  int? _scheduleDay;
  Stream<DocumentSnapshot<Data>>? _schedule;

  @override
  Widget build(BuildContext context) =>
      IndiaClockBuilder(builder: (context, now) => _buildForToday(now));

  Widget _buildForToday(DateTime now) {
    final day = calendarDay(now);
    final minute = now.hour * 60 + now.minute;
    if (_scheduleDay != day) {
      _scheduleDay = day;
      _schedule = widget.backend.overrideFor(day).snapshots();
    }
    return StreamBuilder<QuerySnapshot<Data>>(
      stream: _history,
      builder: (context, history) {
        final records =
            history.data?.docs
                .where((item) => !item.metadata.hasPendingWrites)
                .toList() ??
            [];
        final markedToday = records.any((item) => item.data()['day'] == day);
        return FormPage(
          children: [
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ColoredBox(
                    color: forest,
                    child: Image.asset(
                      'assets/brand/student-dashboard.png',
                      height: 280,
                      fit: BoxFit.contain,
                      semanticLabel: 'TSMA instructors at the training venue',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.profile['name'] as String,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              Text('Student ID ${widget.profile['tsmaId']}'),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        BeltTag(Belt.fromValue(widget.profile['belt'])),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xffe4f1ea),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.fact_check_outlined,
                            color: forest,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Today’s attendance',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              Text(displayDate(now)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (markedToday)
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.check_circle, color: forest),
                        title: Text('Attendance recorded'),
                        subtitle: Text('You’re checked in for today’s class.'),
                      )
                    else
                      StreamBuilder<DocumentSnapshot<Data>>(
                        key: ValueKey(day),
                        stream: _schedule,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return Text(errorText(snapshot.error!));
                          }
                          if (!snapshot.hasData) {
                            return const LinearProgressIndicator();
                          }
                          final hours = SessionHours.forDay(
                            day,
                            snapshot.data?.data(),
                          );
                          final isOpen =
                              hours != null &&
                              minute >= hours.open &&
                              minute < hours.close;
                          final status = hours == null
                              ? 'No class today.'
                              : minute < hours.open
                              ? 'Attendance opens at ${displayTime(hours.open)} IST.'
                              : isOpen
                              ? 'Attendance is open until ${displayTime(hours.close)} IST.'
                              : 'Attendance has closed for today.';
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AnimatedSwitcher(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 220),
                                child: DecoratedBox(
                                  key: ValueKey(status),
                                  decoration: BoxDecoration(
                                    color: isOpen
                                        ? const Color(0xffe4f1ea)
                                        : const Color(0xfff2f4f1),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      children: [
                                        Icon(
                                          isOpen
                                              ? Icons.check_circle_outline
                                              : Icons.schedule,
                                          color: forest,
                                          size: 20,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(child: Text(status)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: busy || !isOpen
                                    ? null
                                    : () => perform(
                                        () => widget.backend.mark(
                                          widget.user.uid,
                                        ),
                                        success: 'Attendance recorded.',
                                      ),
                                icon: const Icon(Icons.location_on_outlined),
                                label: Text(
                                  busy
                                      ? 'Checking location…'
                                      : 'Mark attendance',
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => AttendanceProfile(
                    backend: widget.backend,
                    uid: widget.user.uid,
                    profile: widget.profile,
                  ),
                ),
              ),
              icon: const Icon(Icons.bar_chart),
              label: const Text('My attendance chart'),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FeeHistory(
                    backend: widget.backend,
                    uid: widget.user.uid,
                    name: widget.profile['name'] as String,
                  ),
                ),
              ),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('My fees'),
            ),
            const Heading('Recent attendance'),
            if (history.hasError)
              Text(errorText(history.error!))
            else if (!history.hasData)
              const LinearProgressIndicator()
            else if (records.isEmpty)
              const Text('No attendance recorded yet.')
            else
              for (final record in records)
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.check_circle_outline,
                      color: forest,
                    ),
                    title: Text(
                      displayDate(dateForDay(record.data()['day'] as int)),
                    ),
                    subtitle: Text(markedTime(record.data()['markedAt'])),
                  ),
                ),
          ],
        );
      },
    );
  }
}
