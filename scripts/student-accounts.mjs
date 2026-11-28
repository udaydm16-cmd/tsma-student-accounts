const idPattern = /^TSMA-[0-9]{3,9}$/;
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function studentAccounts({ auth, db, verifyPassword, sendSetup, rateLimit }) {
  async function resolveStudent(id) {
    const reservation = (await db.doc(`studentIds/${id}`).get()).data();
    if (!reservation || typeof reservation.uid !== 'string' || reservation.uid.includes('/')) return null;
    const uid = reservation.uid;
    const [profile, admin] = await db.getAll(db.doc(`profiles/${uid}`), db.doc(`admins/${uid}`));
    const data = profile.data();
    if (admin.exists || data?.status !== 'active' || data.tsmaId !== id || data.belt === 'black') return null;
    try {
      const account = await auth.getUser(uid);
      if (account.disabled || !account.email) return null;
      return { uid, account, parentEmail: data.parentEmail ?? (data.source !== 'roster' && account.emailVerified ? account.email : null) };
    } catch (error) {
      if (error.code === 'auth/user-not-found') return null;
      throw error;
    }
  }

  return {
    async signIn({ id, password, client }) {
      if (typeof id !== 'string' || !idPattern.test(id) ||
          typeof password !== 'string' || !password.length || password.length > 4096) return { status: 401 };
      if (!await rateLimit('sign-in', id, client)) return { status: 429 };
      const student = await resolveStudent(id);
      if (!student || !student.account.emailVerified ||
          await verifyPassword(student.account.email, password) !== student.uid) return { status: 401 };
      return { status: 200, token: await auth.createCustomToken(student.uid) };
    },

    async setup({ id, parentEmail, client }) {
      if (typeof id !== 'string' || !idPattern.test(id) || typeof parentEmail !== 'string' ||
          parentEmail.length > 254 || !emailPattern.test(parentEmail)) return { status: 202 };
      if (!await rateLimit('setup', id, client)) return { status: 429 };
      const student = await resolveStudent(id);
      if (!student || student.parentEmail !== parentEmail) return { status: 202 };
      const link = await auth.generatePasswordResetLink(student.account.email);
      await sendSetup({ to: student.parentEmail, id, link });
      return { status: 202 };
    },
  };
}
