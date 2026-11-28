import assert from 'node:assert/strict';
import test from 'node:test';
import { studentAccounts } from '../scripts/student-accounts.mjs';

test('siblings share the reset recipient but retain separate credentials and reset links', async () => {
  const parentEmail = 'parent@example.test';
  const ids = ['TSMA-154', 'TSMA-155'];
  const records = new Map();
  const passwords = new Map();
  for (const [i, id] of ids.entries()) {
    const uid = 'student-' + i;
    records.set('studentIds/' + id, { uid });
    records.set('profiles/' + uid, { status: 'active', tsmaId: id, parentEmail });
    passwords.set(uid, 'private-password-' + i);
  }
  const ref = (path) => ({ get: async () => ({
    exists: records.has(path), data: () => records.get(path),
  }) });
  const deliveries = [];
  const service = studentAccounts({
    db: { doc: ref, getAll: (...refs) => Promise.all(refs.map((r) => r.get())) },
    auth: {
      getUser: async (uid) => ({ email: uid + '@login.example.test', emailVerified: true }),
      createCustomToken: async (uid) => 'test-token-' + uid,
      generatePasswordResetLink: async (email) => 'https://reset.example.test/' + email,
    },
    verifyPassword: async (email, password) => {
      const uid = email.split('@')[0];
      return passwords.get(uid) === password ? uid : null;
    },
    sendSetup: async (message) => deliveries.push(message),
    rateLimit: async () => true,
  });
  assert.equal((await service.signIn({ id: ids[0], password: 'private-password-0' })).token, 'test-token-student-0');
  assert.equal((await service.signIn({ id: ids[1], password: 'private-password-0' })).status, 401);
  assert.deepEqual(await service.setup({ id: ids[0], parentEmail: 'wrong@example.test' }), { status: 202 });
  assert.equal(deliveries.length, 0);
  await service.setup({ id: ids[1], parentEmail });
  assert.deepEqual(deliveries, [{ to: parentEmail, id: ids[1], link: 'https://reset.example.test/student-1@login.example.test' }]);
  records.set('profiles/student-0', { status: 'contactPending', tsmaId: ids[0] });
  assert.equal((await service.signIn({ id: ids[0], password: 'private-password-0' })).status, 401);
  await service.setup({ id: ids[0], parentEmail });
  assert.equal(deliveries.length, 1);
});
