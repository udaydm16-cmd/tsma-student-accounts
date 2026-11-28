import { createServer } from 'node:http';
import { createHash } from 'node:crypto';
import { pathToFileURL } from 'node:url';
import { applicationDefault, cert, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { studentAccounts } from './student-accounts.mjs';

const emailPattern = /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/;
const uidPattern = /^[A-Za-z0-9_-]{1,128}$/;
const hash = (value) => createHash('sha256').update(value).digest('hex');
const timeout = () => AbortSignal.timeout(10000);

export function gmailSender({ sender, clientId, clientSecret, refreshToken, fetcher = fetch }) {
  let access;
  async function token() {
    if (access && access.expires > Date.now()) return access.token;
    const response = await fetcher('https://oauth2.googleapis.com/token', {
      method: 'POST',
      body: new URLSearchParams({
        client_id: clientId, client_secret: clientSecret,
        refresh_token: refreshToken, grant_type: 'refresh_token',
      }),
      signal: timeout(),
    });
    if (!response.ok) throw new Error('Gmail authorization failed.');
    const grant = await response.json();
    if (!grant.access_token) throw new Error('Gmail did not issue an access token.');
    access = { token: grant.access_token, expires: Date.now() + (grant.expires_in - 60) * 1000 };
    return access.token;
  }
  return async ({ to, id, link }) => {
    if (!emailPattern.test(sender) || !emailPattern.test(to) || /[\r\n]/.test(sender + to) ||
        !/^TSMA-[0-9]{3,9}$/.test(id)) throw new Error('Invalid Gmail message fields.');
    const raw = Buffer.from([
      `From: TSMA <${sender}>`, `To: ${to}`, `Subject: TSMA password setup for ${id}`,
      'MIME-Version: 1.0', 'Content-Type: text/plain; charset=utf-8', '',
      `Use this private link to set or reset the password for ${id}:`, link, '',
      'If you did not request this link, you can ignore this email.',
    ].join('\r\n')).toString('base64url');
    const response = await fetcher('https://gmail.googleapis.com/gmail/v1/users/me/messages/send', {
      method: 'POST',
      headers: { Authorization: `Bearer ${await token()}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ raw }), signal: timeout(),
    });
    if (!response.ok) throw new Error('Gmail did not accept the setup message.');
  };
}

export async function verifyStudentContact({ auth, db, token, uid, email, phone }) {
  if (!uidPattern.test(uid) || typeof email !== 'string' || email.length > 254 ||
      !emailPattern.test(email) || /[\r\n]/.test(email) ||
      typeof phone !== 'string' || !/^\+?[0-9]{7,15}$/.test(phone)) return 400;
  let operator;
  try {
    operator = await auth.verifyIdToken(token, true);
  } catch {
    return 401;
  }
  if (operator.email_verified !== true) return 403;
  return db.runTransaction(async (tx) => {
    const profile = db.doc(`profiles/${uid}`);
    const [role, target, targetRole] = await tx.getAll(
      db.doc(`admins/${operator.uid}`), profile, db.doc(`admins/${uid}`),
    );
    if (!role.exists) return 403;
    const data = target.data();
    if (targetRole.exists || data?.source !== 'roster' || data.status !== 'contactPending') return 409;
    const reserved = await tx.get(db.doc(`studentIds/${data.tsmaId}`));
    if (reserved.data()?.uid !== uid) return 409;
    tx.update(profile, {
      parentEmail: email.toLowerCase(), phone, status: 'active',
      contactVerifiedAt: FieldValue.serverTimestamp(), contactVerifiedBy: operator.uid,
    });
    const audit = db.collection('audit').doc();
    tx.create(audit, {
      actor: operator.uid, target: uid, kind: 'verify-roster-contact',
      at: FieldValue.serverTimestamp(), details: data.tsmaId,
    });
    return 204;
  });
}

function firestoreRateLimit(db) {
  return async (action, id, client) => {
    const minute = Math.floor(Date.now() / 600000);
    const limits = action === 'setup' ? [2, 8] : [8, 30];
    const refs = [id, client].map((key, i) =>
      db.doc(`accountThrottle/${hash(JSON.stringify([action, i, key]))}`));
    return db.runTransaction(async (tx) => {
      const snapshots = await tx.getAll(...refs);
      const counts = snapshots.map((snapshot) => {
        const previous = snapshot.data();
        return previous?.minute === minute ? previous.count : 0;
      });
      if (counts.some((count, i) => count >= limits[i])) return false;
      for (const [i, ref] of refs.entries()) tx.set(ref, { minute, count: counts[i] + 1 });
      return true;
    });
  };
}

async function jsonBody(req) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > 8192) throw new Error('Request too large.');
    chunks.push(chunk);
  }
  const payload = JSON.parse(Buffer.concat(chunks).toString('utf8'));
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) throw new Error('Invalid JSON.');
  return payload;
}

export function startStudentAccountServer(env = process.env, emulatorSender) {
  const projectId = env.TSMA_FIREBASE_PROJECT;
  const apiKey = env.TSMA_FIREBASE_API_KEY;
  const sender = env.TSMA_GMAIL_SENDER;
  const clientId = env.TSMA_GMAIL_CLIENT_ID;
  const clientSecret = env.TSMA_GMAIL_CLIENT_SECRET;
  const refreshToken = env.TSMA_GMAIL_REFRESH_TOKEN;
  if (![projectId, apiKey, sender, clientId, clientSecret, refreshToken].every(Boolean)) {
    throw new Error('Firebase and Gmail server settings are required.');
  }
  const local = projectId.startsWith('demo-');
  if (emulatorSender && !local) throw new Error('A test sender is only available in demo projects.');
  const authHost = env.FIREBASE_AUTH_EMULATOR_HOST;
  const firestoreHost = env.FIRESTORE_EMULATOR_HOST;
  const loopback = (host) => /^(127\.0\.0\.1|localhost):[0-9]+$/.test(host ?? '');
  if (local ? !loopback(authHost) || !loopback(firestoreHost) : Boolean(authHost || firestoreHost)) {
    throw new Error('Demo projects require both local emulators. Live projects require neither.');
  }
  const key = !local && env.TSMA_FIREBASE_SERVICE_ACCOUNT_JSON
    ? JSON.parse(env.TSMA_FIREBASE_SERVICE_ACCOUNT_JSON) : null;
  if (key && (key.project_id !== projectId || key.type !== 'service_account')) {
    throw new Error('The Firebase service account belongs to another project.');
  }
  if (!local && env.RENDER === 'true' && !key) {
    throw new Error('Render is missing the Firebase service account secret.');
  }
  const app = initializeApp(local ? { projectId } : {
    projectId, credential: key ? cert(key) : applicationDefault(),
  });
  const auth = getAuth(app);
  const db = getFirestore(app);
  const base = local ? `http://${authHost}/identitytoolkit.googleapis.com` : 'https://identitytoolkit.googleapis.com';
  const service = studentAccounts({
    auth, db, rateLimit: firestoreRateLimit(db),
    sendSetup: emulatorSender ?? gmailSender({ sender, clientId, clientSecret, refreshToken }),
    async verifyPassword(email, password) {
      const response = await fetch(`${base}/v1/accounts:signInWithPassword?key=${encodeURIComponent(apiKey)}`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email, password, returnSecureToken: true }), signal: timeout(),
      });
      if (response.status === 400 || response.status === 401) return null;
      if (!response.ok) throw new Error('Firebase sign-in unavailable.');
      return (await response.json()).localId;
    },
  });
  const origins = new Set((env.TSMA_ALLOWED_ORIGINS ?? '').split(',').map((s) => s.trim()).filter(Boolean));
  return createServer(async (req, res) => {
    function send(status, payload) {
      res.writeHead(status, { 'Cache-Control': 'no-store', 'Content-Type': 'application/json' });
      res.end(payload == null ? undefined : JSON.stringify(payload));
    }
    const origin = req.headers.origin;
    if (origin && !origins.has(origin)) return send(403);
    if (origin) {
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
      res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
      res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
    }
    if (req.method === 'GET' && req.url === '/health') return send(200);
    const contact = /^\/students\/([A-Za-z0-9_-]{1,128})\/verify-contact$/.exec(req.url ?? '');
    const route = req.url === '/students/sign-in' ? 'signIn' :
      req.url === '/students/setup' ? 'setup' : null;
    if (!route && !contact) return send(404);
    if (req.method === 'OPTIONS') return send(204);
    if (req.method !== 'POST') return send(405);
    let data;
    try {
      data = await jsonBody(req);
    } catch {
      return send(400);
    }
    try {
      if (contact) {
        const token = /^Bearer (\S+)$/.exec(req.headers.authorization ?? '')?.[1];
        if (!token) return send(401);
        return send(await verifyStudentContact({
          auth, db, token, uid: contact[1], email: data.email, phone: data.phone,
        }));
      }
      const realIp = env.RENDER === 'true'
        ? String(req.headers['x-forwarded-for'] ?? '').split(',').at(-1).trim() : '';
      const client = realIp || req.socket.remoteAddress || 'unknown';
      const result = await service[route]({ ...data, client });
      return send(result.status, result.token ? { token: result.token } : undefined);
    } catch {
      return send(503);
    }
  }).listen(Number(env.PORT ?? 10000), local ? '127.0.0.1' : '0.0.0.0');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  startStudentAccountServer();
}
