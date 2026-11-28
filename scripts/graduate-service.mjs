import { createServer } from 'node:http';
import { pathToFileURL } from 'node:url';
import { applicationDefault, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

export async function disableGraduate({ auth, db, token, uid }) {
  let operator;
  try {
    operator = await auth.verifyIdToken(token, true);
  } catch {
    return 401;
  }
  if (operator.email_verified !== true || !(await db.doc(`admins/${operator.uid}`).get()).exists) return 403;
  const target = db.doc(`profiles/${uid}`);
  const [profile, staff] = await db.getAll(target, db.doc(`admins/${uid}`));
  const data = profile.data();
  if (operator.uid === uid || staff.exists || data?.status !== 'graduated' || data.belt !== 'black') return 409;
  const user = await auth.getUser(uid);
  if (!user.disabled) await auth.updateUser(uid, { disabled: true });
  if (!data.graduateAuthDisabledAt || !user.disabled) {
    await auth.revokeRefreshTokens(uid);
    await target.update({ graduateAuthDisabledAt: FieldValue.serverTimestamp() });
  }
  return 204;
}

function start() {
  const projectId = process.env.TSMA_FIREBASE_PROJECT;
  if (!projectId) throw new Error('TSMA_FIREBASE_PROJECT is required.');
  const app = initializeApp({ projectId, credential: applicationDefault() });
  const auth = getAuth(app);
  const db = getFirestore(app);
  const allowed = new Set((process.env.TSMA_ALLOWED_ORIGINS ?? '').split(',').map(origin => origin.trim()).filter(Boolean));
  createServer(async (req, res) => {
    const send = (status) => {
      res.writeHead(status, { 'Cache-Control': 'no-store' });
      res.end();
    };
    const origin = req.headers.origin;
    if (origin && !allowed.has(origin)) return send(403);
    if (origin) {
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
      res.setHeader('Access-Control-Allow-Headers', 'Authorization');
      res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
    }
    if (req.method === 'GET' && req.url === '/health') return send(200);
    const match = /^\/graduates\/([A-Za-z0-9_-]{1,128})\/disable$/.exec(req.url ?? '');
    if (!match) return send(404);
    if (req.method === 'OPTIONS') return send(204);
    if (req.method !== 'POST') return send(405);
    const token = /^Bearer (\S+)$/.exec(req.headers.authorization ?? '')?.[1];
    if (!token) return send(401);
    try {
      return send(await disableGraduate({ auth, db, token, uid: match[1] }));
    } catch {
      console.error('Graduate sign-in disable failed.');
      return send(503);
    }
  }).listen(Number(process.env.PORT ?? 10000), '0.0.0.0');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) start();
