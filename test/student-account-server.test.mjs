import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import { deleteApp, getApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { gmailSender, startStudentAccountServer } from '../scripts/student-account-server.mjs';

test('Gmail transport creates a send-only message addressed to the parent', async () => {
  const calls = [];
  const send = gmailSender({
    sender: 'staff@example.test', clientId: 'client', clientSecret: 'secret', refreshToken: 'grant',
    async fetcher(url, options) {
      calls.push({ url, options });
      return Response.json({ access_token: 'test-token', expires_in: 3600 });
    },
  });
  await send({ id: 'TSMA-154', to: 'parent@example.test', link: 'https://example.test/reset' });
  assert.equal(calls.length, 2);
  assert.equal(calls[1].options.headers.Authorization, 'Bearer test-token');
  const raw = Buffer.from(JSON.parse(calls[1].options.body).raw, 'base64url').toString();
  assert.match(raw, /To: parent@example.test/);
  assert.match(raw, /TSMA-154/);
});

test('HTTP sign-in, sibling reset and verified-admin contact work against Firebase emulators', async (t) => {
  const host = process.env.FIREBASE_AUTH_EMULATOR_HOST;
  if (!host || !process.env.FIRESTORE_EMULATOR_HOST) return t.skip('Firebase emulators required');
  const messages = [];
  const project = 'demo-tsma';
  const server = startStudentAccountServer({
    ...process.env, PORT: '0', TSMA_FIREBASE_PROJECT: project, TSMA_FIREBASE_API_KEY: 'demo-key',
    TSMA_GMAIL_SENDER: 'staff@example.test', TSMA_GMAIL_CLIENT_ID: 'client',
    TSMA_GMAIL_CLIENT_SECRET: 'secret', TSMA_GMAIL_REFRESH_TOKEN: 'grant',
  }, async (message) => messages.push(message));
  t.after(async () => {
    server.close();
    await deleteApp(getApp());
  });
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port;
  const identity = 'http://' + host + '/identitytoolkit.googleapis.com/v1/accounts:';
  const post = (url, payload, token) => fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: JSON.stringify(payload),
  });
  const auth = getAuth();
  const db = getFirestore();
  const parentEmail = 'shared-parent@example.test';
  const siblings = [
    { id: 'TSMA-941', uid: 'id-test-first', password: 'private-first-123' },
    { id: 'TSMA-942', uid: 'id-test-second', password: 'private-second-456' },
    { id: 'TSMA-943', uid: 'id-test-no-contact', password: 'private-third-789' },
  ];
  for (const [index, student] of siblings.entries()) {
    await auth.createUser({ uid: student.uid, email: student.uid + '@student-login.tsma.invalid',
      password: student.password, emailVerified: true });
    await db.doc('studentIds/' + student.id).set({ uid: student.uid });
    await db.doc('profiles/' + student.uid).set({
      tsmaId: student.id, status: index === 2 ? 'contactPending' : 'active', source: 'roster',
      belt: 'white', name: 'Test Student', parentEmail: index === 2 ? null : parentEmail,
    });
  }
  const first = siblings[0], second = siblings[1], missing = siblings[2];
  const signIn = (student, password = student.password) =>
    post(base + '/students/sign-in', { id: student.id, password });
  const firstLogin = await signIn(first);
  assert.equal(firstLogin.status, 200);
  const exchanged = await post(identity + 'signInWithCustomToken?key=demo-key',
    { token: (await firstLogin.json()).token, returnSecureToken: true });
  assert.equal(exchanged.status, 200);
  assert.equal((await auth.verifyIdToken((await exchanged.json()).idToken)).uid, first.uid);
  assert.equal((await signIn(second, first.password)).status, 401);
  assert.equal((await post(base + '/students/setup', { id: second.id, parentEmail })).status, 202);
  assert.equal(messages.length, 1);
  assert.equal(messages[0].to, parentEmail);
  assert.equal(messages[0].id, second.id);
  const code = new URL(messages[0].link).searchParams.get('oobCode');
  const reset = await post(identity + 'resetPassword?key=demo-key',
    { oobCode: code, newPassword: 'replacement-456-password' });
  assert.equal(reset.status, 200);
  assert.equal((await signIn(second, 'replacement-456-password')).status, 200);
  assert.equal((await signIn(second)).status, 401);
  assert.equal((await signIn(first)).status, 200);
  assert.equal((await signIn(missing)).status, 401);
  const url = base + '/students/' + missing.uid + '/verify-contact';
  const contact = { email: parentEmail, phone: '+910000000000' };
  assert.equal((await post(url, contact)).status, 401);
  await auth.createUser({ uid: 'id-test-admin', email: 'id-test-admin@example.test',
    password: 'staff-only-private-password', emailVerified: true });
  const adminLogin = await post(identity + 'signInWithPassword?key=demo-key',
    { email: 'id-test-admin@example.test', password: 'staff-only-private-password', returnSecureToken: true });
  const adminToken = (await adminLogin.json()).idToken;
  assert.equal((await post(url, contact, adminToken)).status, 403);
  await db.doc('admins/id-test-admin').set({});
  assert.equal((await post(url, contact, adminToken)).status, 204);
  const profile = (await db.doc('profiles/' + missing.uid).get()).data();
  assert.equal(profile.parentEmail, parentEmail);
  assert.equal(profile.contactVerifiedBy, 'id-test-admin');
  assert.equal((await post(base + '/students/setup', { id: missing.id, parentEmail })).status, 202);
  assert.equal(messages[1].id, missing.id);
  const setupCode = new URL(messages[1].link).searchParams.get('oobCode');
  const activated = await post(identity + 'resetPassword?key=demo-key',
    { oobCode: setupCode, newPassword: 'activated-third-password' });
  assert.equal(activated.status, 200);
  assert.equal((await signIn(missing, 'activated-third-password')).status, 200);

});
