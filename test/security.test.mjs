import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { readFile } from 'node:fs/promises';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, doc, getDoc, getDocs, orderBy, query, runTransaction,
  serverTimestamp, setDoc, updateDoc, where, writeBatch,
} from 'firebase/firestore';

const day = Math.floor((Date.now() + 330 * 60000) / 86400000);
let env;
let teacher;
let secondTeacher;
let first;
let second;
let unverified;
let outsider;

const dbFor = (uid, verified = true) =>
  env.authenticatedContext(uid, { email: `${uid}@example.test`, email_verified: verified }).firestore();
const record = (actor, kind, target, details) => ({
  actor, kind, target, details, at: serverTimestamp(),
});
const profile = (uid) => ({
  name: uid, email: `${uid}@example.test`, phone: '+910000000000',
  status: 'pending', createdAt: serverTimestamp(),
});

before(async () => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'Use npm test to start a local emulator.');
  env = await initializeTestEnvironment({
    projectId: 'demo-tsma',
    firestore: { rules: await readFile(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
  await env.clearFirestore();
  teacher = dbFor('teacher');
  secondTeacher = dbFor('second-teacher');
  first = dbFor('student-one');
  second = dbFor('student-two');
  unverified = dbFor('not-verified', false);
  outsider = env.unauthenticatedContext().firestore();
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'admins/teacher'), {});
    await setDoc(doc(db, 'admins/second-teacher'), {});
    await setDoc(doc(db, 'settings/counter'), { sequence: 9, uid: '' });
  });
});

after(async () => env?.cleanup());

test('signup requires verified identity and allows a shared phone', async () => {
  await assertFails(setDoc(doc(unverified, 'profiles/not-verified'), profile('not-verified')));
  await assertFails(setDoc(doc(first, 'profiles/student-one'), { ...profile('student-one'), role: 'admin' }));
  await assertFails(setDoc(doc(first, 'profiles/student-one'), { ...profile('student-one'), email: 'other@example.test' }));
  await assertFails(setDoc(doc(first, 'admins/student-one'), {}));
  const application = { ...profile('student-one'), reason: 'To learn martial arts', batch: 'weekend' };
  await assertFails(setDoc(doc(first, 'profiles/student-one'), { ...application, batch: 'invalid' }));
  await assertFails(setDoc(doc(first, 'profiles/student-one'), { ...application, reason: '' }));
  await assertSucceeds(setDoc(doc(first, 'profiles/student-one'), application));
  await assertSucceeds(setDoc(doc(second, 'profiles/student-two'), profile('student-two')));
  await assertFails(getDoc(doc(first, 'profiles/student-two')));
  await assertFails(getDocs(collection(outsider, 'profiles')));
  await assertFails(getDoc(doc(first, 'settings/venue')));
});

async function approve(db, actor, uid) {
  const audit = doc(collection(db, 'audit'));
  const counter = doc(db, 'settings/counter');
  for (let attempt = 0; ; attempt++) {
    let previousSequence;
    try {
      await runTransaction(db, async (transaction) => {
        const target = doc(db, 'profiles', uid);
        if ((await transaction.get(target)).data().status === 'active') return;
        previousSequence = (await transaction.get(counter)).data().sequence;
        const sequence = previousSequence + 1;
        const id = `TSMA-${String(sequence).padStart(3, '0')}`;
        transaction.update(counter, { sequence, uid });
        transaction.update(target, {
          status: 'active', tsmaId: id, approvedAt: serverTimestamp(), auditId: audit.id,
        });
        transaction.set(doc(db, 'studentIds', id), { uid });
        transaction.set(audit, record(actor, 'approve', uid, id));
      });
      return;
    } catch (error) {
      if (error.code !== 'permission-denied' || attempt >= 4 ||
          previousSequence === undefined ||
          (await getDoc(counter)).data().sequence <= previousSequence) throw error;
    }
  }
}

test('two teachers allocate consecutive IDs and approval cannot be split', async () => {
  await assertFails(updateDoc(doc(first, 'profiles/student-one'), { status: 'active' }));
  await assertFails(updateDoc(doc(teacher, 'profiles/student-one'), { status: 'active' }));
  await assertFails(updateDoc(doc(teacher, 'settings/counter'), { sequence: 10, uid: 'student-one' }));
  await Promise.all([
    assertSucceeds(approve(teacher, 'teacher', 'student-one')),
    assertSucceeds(approve(secondTeacher, 'second-teacher', 'student-two')),
  ]);
  const docs = await getDocs(query(collection(teacher, 'profiles'), where('status', '==', 'active'), orderBy('createdAt')));
  assert.deepEqual(docs.docs.map((snapshot) => snapshot.data().tsmaId).sort(), ['TSMA-010', 'TSMA-011']);
  const audits = await getDocs(collection(teacher, 'audit'));
  assert.equal(audits.size, 2);
  await assertFails(updateDoc(audits.docs[0].ref, { actor: 'tampered' }));
  await assertFails(getDocs(collection(first, 'audit')));
});

async function save(db, actor, path, kind, value) {
  const target = doc(db, path);
  const audit = doc(collection(db, 'audit'));
  const data = { ...value, auditId: audit.id };
  const batch = writeBatch(db);
  batch.set(target, data);
  batch.set(audit, record(actor, kind, target.id, data));
  return batch.commit();
}

const venue = { latitude: 0, longitude: 0, radius: 100 };
const override = { day, mode: 'custom', classStart: 0, classEnd: 1, open: 0, close: 1440 };
const mark = (uid) => ({
  uid, day, markedAt: serverTimestamp(), latitude: 0, longitude: 0, accuracy: 5,
});

test('venue is owner-managed and date overrides require paired audit', async () => {
  await assertFails(save(first, 'student-one', 'settings/venue', 'venue', venue));
  await assertFails(save(teacher, 'teacher', 'settings/venue', 'venue', venue));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'settings/venue'), { ...venue, auditId: 'a'.repeat(20) });
  });
  await assertFails(save(teacher, 'teacher', 'settings/venue', 'venue', { ...venue, radius: 200 }));
  await assertSucceeds(getDoc(doc(first, 'settings/venue')));
  await assertFails(save(teacher, 'teacher', `overrides/${day + 1}`, 'schedule', override));
  await assertSucceeds(save(teacher, 'teacher', `overrides/${day}`, 'schedule', override));
});

test('attendance enforces server day, window, geofence, identity and immutability', async () => {
  const own = doc(first, 'attendance', `${day}_student-one`);
  const other = doc(first, 'attendance', `${day}_student-two`);
  await assertFails(setDoc(other, mark('student-two')));
  await assertFails(setDoc(own, { ...mark('student-one'), longitude: 0.005 }));
  await assertFails(setDoc(own, { ...mark('student-one'), accuracy: 60 }));
  await assertFails(setDoc(own, { ...mark('student-one'), markedAt: new Date(0) }));
  await assertFails(setDoc(doc(first, 'attendance', `${day - 1}_student-one`), { ...mark('student-one'), day: day - 1 }));
  await assertSucceeds(setDoc(own, mark('student-one')));
  await assertFails(setDoc(own, mark('student-one')));
  await assertFails(getDoc(doc(second, own.path)));
  await assertSucceeds(getDocs(query(collection(first, 'attendance'), where('uid', '==', 'student-one'), orderBy('day', 'desc'))));
  await assertFails(getDocs(collection(first, 'attendance')));
  const nowMinutes = Math.floor(((Date.now() + 330 * 60000) % 86400000) / 60000);
  const otherWindow = nowMinutes < 720 ? 1000 : 100;
  await assertSucceeds(save(secondTeacher, 'second-teacher', `overrides/${day}`, 'schedule', {
    ...override, open: otherWindow, close: otherWindow + 15,
  }));
  await assertFails(setDoc(doc(second, other.path), mark('student-two')));
  await assertSucceeds(save(secondTeacher, 'second-teacher', `overrides/${day}`, 'schedule', { ...override, mode: 'closed' }));
  await assertFails(setDoc(doc(second, other.path), mark('student-two')));
});

test('owner tooling imports exact IDs and repeated imports preserve accounts', async () => {
  const { execFile } = await import('node:child_process');
  const { mkdtemp, rm, writeFile } = await import('node:fs/promises');
  const { tmpdir } = await import('node:os');
  const { join } = await import('node:path');
  const { promisify } = await import('node:util');
  const { deleteApp, initializeApp } = await import('firebase-admin/app');
  const { getAuth } = await import('firebase-admin/auth');
  assert.ok(process.env.FIREBASE_AUTH_EMULATOR_HOST);
  const projectId = 'demo-tsma';
  const app = initializeApp({ projectId });
  const auth = getAuth(app);
  const dir = await mkdtemp(join(tmpdir(), 'tsma-roster-'));
  const operator = 'owner@example.test';
  const invoke = (script, extra) => promisify(execFile)(process.execPath, [
    `scripts/${script}.mjs`, '--project', projectId, '--operator', operator, ...extra,
  ]);
  try {
    const uid = 'verified-owner';
    await auth.createUser({ uid, email: operator, emailVerified: true });
    await invoke('admin', ['--email', operator]);
    await assertFails(getDocs(collection(dbFor(uid), 'profiles')));
    await env.withSecurityRulesDisabled((context) =>
      deleteDoc(doc(context.firestore(), 'settings/counter')));
    await invoke('admin', ['--email', operator, '--start-after', '20', '--apply']);
    assert.equal((await getDoc(doc(teacher, 'settings/counter'))).data().sequence, 20);
    await assertSucceeds(getDocs(collection(dbFor(uid), 'profiles')));
    const path = join(dir, 'roster.json');
    const make = (id, email) => ({ id, name: 'Emulator fixture', email, phone: '+910000000000' });
    const a = make('Legacy / 0007', 'legacy-one@example.test');
    const b = make('TSMA-42', 'legacy-two@example.test');
    await writeFile(path, JSON.stringify([a, b]));
    await invoke('import-roster', ['--file', path]);
    await assert.rejects(auth.getUserByEmail(a.email), { code: 'auth/user-not-found' });
    await invoke('import-roster', ['--file', path, '--apply']);
    await invoke('import-roster', ['--file', path, '--apply']);
    const aUser = await auth.getUserByEmail(a.email);
    const bUser = await auth.getUserByEmail(b.email);
    const aProfile = (await getDoc(doc(teacher, 'profiles', aUser.uid))).data();
    const bProfile = (await getDoc(doc(teacher, 'profiles', bUser.uid))).data();
    assert.equal(aProfile.tsmaId, a.id);
    assert.equal(bProfile.tsmaId, b.id);
    assert.equal(aProfile.phone, bProfile.phone);
    assert.equal(aUser.emailVerified, false);
    assert.equal((await getDoc(doc(teacher, 'settings/counter'))).data().sequence, 42);
    await writeFile(path, JSON.stringify([a, { ...b, id: a.id }]));
    await assert.rejects(invoke('import-roster', ['--file', path, '--apply']), /Duplicate ID/);
    await invoke('admin', ['--email', operator, '--revoke', '--apply']);
    await assertFails(getDocs(collection(dbFor(uid), 'profiles')));
  } finally {
    await rm(dir, { recursive: true });
    await deleteApp(app);
  }
});

test('belt promotions are sequential and Black Belt closes student access', async () => {
  const uid = 'belt-student';
  const student = dbFor(uid);
  await env.withSecurityRulesDisabled(async ctx => {
    await setDoc(doc(ctx.firestore(), 'profiles', uid), {
      ...profile(uid), status: 'active', tsmaId: 'BELT-TEST',
    });
  });
  const promote = async (db, actor, belt, status = 'active') => {
    const target = doc(db, 'profiles', uid);
    const audit = doc(collection(db, 'audit'));
    const batch = writeBatch(db);
    batch.update(target, {
      belt, status, beltPromotedAt: serverTimestamp(), auditId: audit.id,
      ...(status === 'graduated' ? { graduatedAt: serverTimestamp() } : {}),
    });
    batch.set(audit, record(actor, 'belt promotion', uid, belt));
    await batch.commit();
  };
  await assertFails(promote(student, uid, 'juniorYellow'));
  await assertFails(promote(teacher, 'teacher', 'seniorYellow'));
  await assertFails(updateDoc(doc(teacher, 'profiles', uid), {
    belt: 'juniorYellow', beltPromotedAt: serverTimestamp(),
  }));
  for (const belt of ['juniorYellow', 'seniorYellow', 'orange', 'green', 'blue', 'brown']) {
    await assertSucceeds(promote(teacher, 'teacher', belt));
  }
  await assertSucceeds(getDoc(doc(student, 'settings/venue')));
  await assertFails(promote(teacher, 'teacher', 'black'));
  await assertSucceeds(promote(teacher, 'teacher', 'black', 'graduated'));
  const saved = (await getDoc(doc(student, 'profiles', uid))).data();
  assert.equal(saved.belt, 'black');
  assert.equal(saved.status, 'graduated');
  assert.equal((await getDoc(doc(student, 'admins', uid))).exists(), false);
  await assertFails(getDoc(doc(student, 'settings/venue')));
  await assertFails(setDoc(doc(student, 'attendance', `${day}_${uid}`), mark(uid)));
});
