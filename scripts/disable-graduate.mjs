import { connect } from './project.mjs';

async function run() {
  const { values, auth, db } = connect({ email: { type: 'string' } });
  const email = values.email?.trim().toLowerCase();
  if (!email) throw new Error('Pass the promoted student’s --email.');
  const user = await auth.getUserByEmail(email);
  const [profile, staff] = await db.getAll(
    db.doc(`profiles/${user.uid}`), db.doc(`admins/${user.uid}`),
  );
  if (staff.exists) throw new Error('This account already has staff access. It was preserved.');
  if (profile.data()?.status !== 'graduated' || profile.data()?.belt !== 'black') {
    throw new Error('This account is not a confirmed Black Belt graduate.');
  }
  if (!values.apply) {
    console.log(`Dry run: would disable the graduate’s Firebase Authentication sign-in for ${email}.`);
    return;
  }
  await auth.updateUser(user.uid, { disabled: true });
  await auth.revokeRefreshTokens(user.uid);
  if (!(await auth.getUser(user.uid)).disabled) throw new Error('The sign-in disable could not be verified.');
  console.log('Graduate Firebase Authentication sign-in disabled.');
}

run().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
