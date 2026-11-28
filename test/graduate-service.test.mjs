import assert from 'node:assert/strict';
import { test } from 'node:test';
import { disableGraduate } from '../scripts/graduate-service.mjs';

function fixture({ verified = true, admin = true, staff = false, status = 'graduated',
  belt = 'black', disabled = false, stamped = false } = {}) {
  const actions = [];
  const auth = {
    verifyIdToken: async () => ({ uid: 'operator', email_verified: verified }),
    getUser: async () => ({ disabled }),
    updateUser: async (_, change) => actions.push(change),
    revokeRefreshTokens: async () => actions.push('revoked'),
  };
  const db = {
    doc: () => ({
      get: async () => ({ exists: admin }),
      update: async () => actions.push('logged'),
    }),
    getAll: async () => [
      { data: () => ({ status, belt, graduateAuthDisabledAt: stamped }) },
      { exists: staff },
    ],
  };
  return { request: { auth, db, token: 'fixture', uid: 'student' }, actions };
}

test('a verified admin can disable a graduated black belt and record completion', async () => {
  const { request, actions } = fixture();
  assert.equal(await disableGraduate(request), 204);
  assert.deepEqual(actions, [{ disabled: true }, 'revoked', 'logged']);
});

test('unauthorized callers, active students and accounts with staff access are preserved', async () => {
  for (const [options, result] of [
    [{ admin: false }, 403], [{ verified: false }, 403],
    [{ status: 'active' }, 409], [{ belt: 'brown' }, 409], [{ staff: true }, 409],
  ]) {
    const { request, actions } = fixture(options);
    assert.equal(await disableGraduate(request), result);
    assert.deepEqual(actions, []);
  }
});

test('repeating a completed disable does not change the account again', async () => {
  const { request, actions } = fixture({ disabled: true, stamped: true });
  assert.equal(await disableGraduate(request), 204);
  assert.deepEqual(actions, []);
});
