import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:geolocator/geolocator.dart';

import 'package:http/http.dart' as http;

import 'belts.dart';
import 'schedule.dart';

typedef Data = Map<String, dynamic>;

class UserNotice implements Exception {
  const UserNotice(this.message);
  final String message;
}

String errorText(Object error) {
  if (error is UserNotice) return error.message;
  if (error is FirebaseAuthException) {
    return switch (error.code) {
      'invalid-credential' ||
      'user-not-found' ||
      'wrong-password' => 'Check your email and password.',
      'email-already-in-use' =>
        'This email already has an account. Sign in or reset your password.',
      'invalid-email' => 'Enter a valid email address.',
      'weak-password' => 'Choose a stronger password.',
      'too-many-requests' =>
        'Too many attempts. Wait a few minutes and try again.',
      'network-request-failed' => 'Check your connection and try again.',
      'user-disabled' => 'This account is disabled. Contact TSMA.',
      _ => 'Authentication failed (${error.code}).',
    };
  }
  if (error is FirebaseException) {
    return switch (error.code) {
      'permission-denied' => 'The server denied this action. Check your account access and try again.',
      'unavailable' || 'deadline-exceeded' =>
        'The server is unavailable. Check your connection and try again.',
      'resource-exhausted' =>
        'Firebase has reached a usage limit. Contact TSMA.',
      _ => 'Firebase could not complete the request (${error.code}).',
    };
  }
  return 'Something went wrong. Try again.';
}

class Backend {
  final auth = FirebaseAuth.instance;
  final db = FirebaseFirestore.instance;

  static const studentAccountUrl = String.fromEnvironment(
    'TSMA_STUDENT_ACCOUNT_URL',
  );
  static bool get studentAccountsEnabled => studentAccountUrl.isNotEmpty;

  String? _signupEmail;

  Future<void> registerStudent(String email, String password) async {
    _signupEmail = email;
    try {
      await auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (_) {
      _signupEmail = null;
      rethrow;
    }
  }

  bool takeAutomaticVerification(User user) {
    if (_signupEmail == null || _signupEmail != user.email) return false;
    _signupEmail = null;
    return true;
  }

  Future<void> prepareStudentSetup() async {
    final uri = Uri.tryParse(studentAccountUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    try {
      await http
          .get(uri.resolve('/health'))
          .timeout(const Duration(seconds: 75));
    } on Exception {
      // The actual setup request reports any connectivity error.
    }
  }

  Future<void> signInStudent(String id, String password) async {
    final response = await _studentAccountRequest('sign-in', {
      'id': id,
      'password': password,
    });
    final token = (jsonDecode(response.body) as Map<String, dynamic>)['token'];
    if (token is! String || token.isEmpty) {
      throw const UserNotice('Student sign-in is temporarily unavailable.');
    }
    await auth.signInWithCustomToken(token);
  }

  Future<void> requestStudentSetup(String id, String parentEmail) async {
    await _studentAccountRequest('setup', {
      'id': id,
      'parentEmail': parentEmail,
    });
  }

  Future<void> verifyStudentContact(
    String uid,
    String email,
    String phone,
  ) async {
    final base = Uri.parse(studentAccountUrl);
    final token = await auth.currentUser?.getIdToken();
    if (base.scheme != 'https' || base.host.isEmpty || token == null) {
      throw const UserNotice('Contact verification is unavailable.');
    }
    final result = await http
        .post(
          base.resolve('/students/${Uri.encodeComponent(uid)}/verify-contact'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'email': email, 'phone': phone}),
        )
        .timeout(const Duration(seconds: 30));
    if (result.statusCode == 400) {
      throw const UserNotice('Enter a valid parent email and phone number.');
    }
    if (result.statusCode == 409) {
      throw const UserNotice(
        'This student no longer needs contact verification.',
      );
    }
    if (result.statusCode != 204) {
      throw const UserNotice(
        'Could not verify the contact details. Please try again.',
      );
    }
  }

  Future<http.Response> _studentAccountRequest(String action, Data data) async {
    final input = (data['id'] as String).trim().toUpperCase();
    final roll = RegExp(r'^(?:TSMA[ -]?)?([0-9]{1,9})$').firstMatch(input);
    if (roll == null) {
      throw const UserNotice('Enter your TSMA ID, for example TSMA-154.');
    }
    final id = 'TSMA-${roll.group(1)!.padLeft(3, '0')}';
    final uri = Uri.parse(studentAccountUrl);
    if (uri.scheme != 'https' || uri.host.isEmpty) {
      throw const UserNotice('Student sign-in is temporarily unavailable.');
    }
    final response = await http
        .post(
          uri.resolve('/students/$action'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({...data, 'id': id}),
        )
        .timeout(Duration(seconds: action == 'setup' ? 75 : 30));
    if (response.statusCode == 401) {
      throw const UserNotice('Check your TSMA ID and password.');
    }
    if (response.statusCode == 429) {
      throw const UserNotice('Too many attempts. Please try again later.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const UserNotice(
        'Student account service is temporarily unavailable.',
      );
    }
    return response;
  }

  DocumentReference<Data> profile(String uid) =>
      db.collection('profiles').doc(uid);
  DocumentReference<Data> admin(String uid) => db.collection('admins').doc(uid);
  DocumentReference<Data> get venue => db.doc('settings/venue');
  DocumentReference<Data> overrideFor(int day) =>
      db.collection('overrides').doc('$day');

  Future<void> submitProfile(
    User user,
    String name,
    String phone,
    String reason,
    String batch, {
    required int joiningDay,
    String? requestedId,
    required Belt requestedBelt,
  }) => profile(user.uid).set({
    'name': name,
    'email': user.email,
    'phone': phone,
    'reason': reason,
    'batch': batch,
    'joiningDay': joiningDay,
    'requestedId': ?requestedId,
    'requestedBelt': requestedBelt.name,
    'status': 'pending',
    'createdAt': FieldValue.serverTimestamp(),
  });

  Data _event(String kind, String target, Object details) => {
    'actor': auth.currentUser!.uid,
    'kind': kind,
    'target': target,
    'at': FieldValue.serverTimestamp(),
    'details': details,
  };

  Future<void> declineApplication(String uid) async {
    final target = profile(uid);
    final audit = db.collection('audit').doc();
    await db.runTransaction((transaction) async {
      final student = (await transaction.get(target)).data();
      if (student?['status'] != 'pending') {
        throw const UserNotice('The application is no longer pending.');
      }
      transaction.update(target, {
        'status': 'declined',
        'declinedAt': FieldValue.serverTimestamp(),
        'auditId': audit.id,
      });
      transaction.set(audit, _event('decline', uid, 'declined'));
    });
  }

  Future<void> setJoiningDay(String uid, int day) =>
      profile(uid).update({'joiningDay': day});

  Future<void> approve(
    String uid, {
    required int joiningDay,
    required Belt belt,
  }) async {
    final counter = db.doc('settings/counter');
    final target = profile(uid);
    final audit = db.collection('audit').doc();
    const server = GetOptions(source: Source.server);
    for (var attempt = 0; ; attempt++) {
      int? previousSequence;
      try {
        await db.runTransaction((transaction) async {
          final student = (await transaction.get(target)).data();
          if (['active', 'graduated'].contains(student?['status'])) return;
          if (student?['status'] != 'pending') {
            throw const UserNotice('The request is no longer pending.');
          }
          final requestedId = student?['requestedId'] as String?;
          final String id;
          if (requestedId != null) {
            id = requestedId;
            if ((await transaction.get(db.collection('studentIds').doc(id)))
                .exists) {
              throw const UserNotice(
                'This TSMA ID is already assigned. Check the original records before approving.',
              );
            }
          } else {
            final current = (await transaction.get(counter))
                .data()?['sequence'];
            if (current is! int || current >= 999999999) {
              throw const UserNotice(
                'The ID counter is unavailable. Contact the project owner.',
              );
            }
            previousSequence = current;
            final sequence = current < 699 ? 700 : current + 1;
            id = 'TSMA-${sequence.toString().padLeft(3, '0')}';
            transaction.update(counter, {'sequence': sequence, 'uid': uid});
          }
          transaction.set(db.collection('studentIds').doc(id), {'uid': uid});
          transaction.update(target, {
            'status': belt == Belt.black ? 'graduated' : 'active',
            'belt': belt.name,
            if (belt == Belt.black) 'graduatedAt': FieldValue.serverTimestamp(),
            'tsmaId': id,
            'approvedAt': FieldValue.serverTimestamp(),
            'joiningDay': joiningDay,
            'auditId': audit.id,
          });
          transaction.set(audit, _event('approve', uid, id));
        });
        return;
      } on FirebaseException catch (error) {
        // Rules can reject a stale allocation before the transaction reports contention.
        if (error.code != 'permission-denied' ||
            previousSequence == null ||
            attempt >= 4) {
          rethrow;
        }
        final latest = (await counter.get(server)).data()?['sequence'];
        if (latest is! int || latest <= previousSequence!) rethrow;
      }
    }
  }

  Future<void> promote(String uid, Belt expected) async {
    final next = expected.next;
    if (next == null) {
      throw const UserNotice('This student already holds a Black Belt.');
    }
    final target = profile(uid);
    final audit = db.collection('audit').doc();
    await db.runTransaction((transaction) async {
      final current = (await transaction.get(target)).data();
      if (current?['status'] != 'active' ||
          Belt.fromValue(current?['belt']) != expected) {
        throw const UserNotice(
          'This student’s record has changed. Please try again.',
        );
      }
      transaction.update(target, {
        'belt': next.name,
        'beltPromotedAt': FieldValue.serverTimestamp(),
        'auditId': audit.id,
        if (next == Belt.black) ...{
          'status': 'graduated',
          'graduatedAt': FieldValue.serverTimestamp(),
        },
      });
      transaction.set(audit, _event('belt promotion', uid, next.name));
    });
  }

  static const graduateService = String.fromEnvironment(
    'TSMA_GRADUATE_SERVICE_URL',
  );

  Future<void> disableGraduateLogin(String uid) async {
    final service = Uri.tryParse(graduateService);
    if (service == null || service.scheme != 'https' || service.host.isEmpty) {
      throw const UserNotice(
        'Automatic login disable is waiting for project setup.',
      );
    }
    final token = await auth.currentUser?.getIdToken();
    if (token == null) {
      throw const UserNotice('Sign in as an administrator again.');
    }
    final url = service.resolve(
      '/graduates/${Uri.encodeComponent(uid)}/disable',
    );
    final client = http.Client();
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final response = await client
              .post(url, headers: {'Authorization': 'Bearer $token'})
              .timeout(const Duration(seconds: 72));
          if (response.statusCode == 204) return;
          if (response.statusCode < 500) break;
        } on http.ClientException {
          // A sleeping service can return a temporary network error.
        } on TimeoutException {
          // Retrying is safe even if the previous request completed at the service.
        }
      }
    } finally {
      client.close();
    }
    throw const UserNotice(
      'Student access is closed. Password sign-in disable is still pending.',
    );
  }

  Future<void> _saveWithAudit(
    DocumentReference<Data> target,
    String kind,
    Data value,
  ) async {
    final audit = db.collection('audit').doc();
    final data = {...value, 'auditId': audit.id};
    final batch = db.batch();
    batch.set(target, data);
    batch.set(audit, _event(kind, target.id, data));
    await batch.commit();
  }

  Future<void> saveOverride(int day, String mode, SessionHours hours) =>
      _saveWithAudit(overrideFor(day), 'schedule', {
        'day': day,
        'mode': mode,
        'classStart': hours.classStart,
        'classEnd': hours.classEnd,
        'open': hours.open,
        'close': hours.close,
      });

  Query<Data> history(String uid) => db
      .collection('attendance')
      .where('uid', isEqualTo: uid)
      .orderBy('day', descending: true)
      .limit(40);

  Query<Data> attendanceSince(String uid, int firstDay) => db
      .collection('attendance')
      .where('uid', isEqualTo: uid)
      .where('day', isGreaterThanOrEqualTo: firstDay)
      .orderBy('day', descending: true);

  Query<Data> attendanceForDay(int day) =>
      db.collection('attendance').where('day', isEqualTo: day);

  Future<void> markManually(String uid, int day) async {
    final account = auth.currentUser;
    if (account == null) throw const UserNotice('Please sign in again.');
    if (day != indiaDay(DateTime.now())) {
      throw const UserNotice('The date changed. Reopen the checklist.');
    }
    final entry = db.collection('attendance').doc('${day}_$uid');
    await db.runTransaction((tx) async {
      if ((await tx.get(entry)).exists) return;
      tx.set(entry, {
        'uid': uid,
        'day': day,
        'markedAt': FieldValue.serverTimestamp(),
        'source': 'manual',
        'markedBy': account.uid,
      });
    });
  }

  Future<void> mark(String uid) async {
    const server = GetOptions(source: Source.server);
    final day = indiaDay(DateTime.now());
    final settings = (await venue.get(server)).data();
    if (settings == null) {
      throw const UserNotice('TSMA has yet to set a training venue.');
    }
    final hours = SessionHours.forDay(
      day,
      (await overrideFor(day).get(server)).data(),
    );
    if (hours == null) {
      throw const UserNotice('There is no attendance session today.');
    }
    final position = await _position();
    final remaining = (settings['radius'] as num) - position.accuracy;
    final north = (position.latitude - (settings['latitude'] as num)) * 111700;
    final east = (position.longitude - (settings['longitude'] as num)) * 111700;
    if (position.accuracy < 0 || position.accuracy > 50) {
      throw const UserNotice(
        'Your location is too imprecise. Try again with precise location enabled.',
      );
    }
    if (remaining <= 0 || north * north + east * east > remaining * remaining) {
      throw const UserNotice(
        'Move closer to the training venue and try again.',
      );
    }
    final attendance = db.collection('attendance');
    try {
      await attendance.doc('${day}_$uid').set({
        'uid': uid,
        'day': day,
        'markedAt': FieldValue.serverTimestamp(),
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracy': position.accuracy,
      });
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
      final existing = await attendance
          .where('uid', isEqualTo: uid)
          .where('day', isEqualTo: day)
          .limit(1)
          .get(server);
      if (existing.docs.isNotEmpty) {
        throw const UserNotice(
          'You already marked attendance for this session.',
        );
      }
      throw UserNotice(
        'Attendance was declined. The attendance window is ${hours.window}. Check the date, venue, and try again.',
      );
    }
  }

  Future<Position> _position() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
      final result = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (result.isMocked) {
        throw const UserNotice('Turn off mock location and try again.');
      }
      return result;
    } on UserNotice {
      rethrow;
    } on Exception {
      throw const UserNotice(
        'A current location could not be obtained. Enable precise location and try again.',
      );
    }
  }
}
