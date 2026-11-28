import { connect, operationEvent, requireOperator } from './project.mjs';

async function run() {
  const { values, db, auth } = connect({
    email: { type: 'string' },
    operator: { type: 'string' },
    'start-after': { type: 'string' },
    revoke: { type: 'boolean' },
  });
  const operator = requireOperator(values);
  const email = values.email?.trim().toLowerCase();
  if (!email) throw new Error('Pass --email for the existing Firebase Auth account.');
  const start = values['start-after'];
  if (start !== undefined && !/^(0|[1-9][0-9]{0,8})$/.test(start)) {
    throw new Error('--start-after must be a whole number from 0 to 999999999.');
  }
  if (start !== undefined && values.revoke) {
    throw new Error('--start-after cannot be used with --revoke.');
  }
  const user = await auth.getUserByEmail(email);
  if (!values.revoke && (user.disabled || !user.emailVerified)) {
    throw new Error('The admin account must be enabled and its email verified before granting access.');
  }
  const role = db.collection('admins').doc(user.uid);
  const counter = db.doc('settings/counter');
  const audit = db.collection('audit').doc();
  if (!values.apply) {
    console.log(`Dry run for ${values.project}. Would ${values.revoke ? 'revoke' : 'grant'} admin access for ${email}.`);
    return;
  }
  await db.runTransaction(async (transaction) => {
    const roleDoc = await transaction.get(role);
    const allocation = await transaction.get(counter);
    if (values.revoke) {
      if (!roleDoc.exists) return;
      const roles = await transaction.get(db.collection('admins').limit(2));
      if (roles.size <= 1) throw new Error('Grant another administrator before revoking the last administrator.');
      transaction.delete(role);
      transaction.create(audit, operationEvent('admin revoke', user.uid, email, operator));
      return;
    }
    if (allocation.exists && start !== undefined) {
      throw new Error('The ID counter is already initialized. Omit --start-after.');
    }
    if (!allocation.exists) {
      transaction.create(counter, { sequence: Number(start ?? 0), uid: '' });
    }
    if (!roleDoc.exists) {
      transaction.create(role, { grantedBy: operator });
      transaction.create(audit, operationEvent('admin grant', user.uid, email, operator));
    }
  });
  console.log(`Admin access ${values.revoke ? 'revoked' : 'granted'} in ${values.project}.`);
}

run().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
