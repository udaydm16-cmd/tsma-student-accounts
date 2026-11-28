import { parseArgs } from 'node:util';
import { applicationDefault, initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

export function connect(options) {
  const { values } = parseArgs({
    options: {
      project: { type: 'string' },
      apply: { type: 'boolean' },
      ...options,
    },
  });
  const project = values.project ?? '';
  if (!/^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(project)) {
    throw new Error('Pass the exact Firebase project ID with --project.');
  }
  const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
  const dbHost = process.env.FIRESTORE_EMULATOR_HOST;
  const local = project.startsWith('demo-');
  const localHost = (host) => /^(localhost|127\.0\.0\.1):[0-9]+$/.test(host ?? '');
  if (local ? !localHost(authHost) || !localHost(dbHost) : authHost || dbHost) {
    throw new Error('Demo projects require both local emulators. Live projects require both emulator variables unset.');
  }
  const app = initializeApp(local
    ? { projectId: project }
    : { projectId: project, credential: applicationDefault() });
  return { values, db: getFirestore(app), auth: getAuth(app) };
}

export function operationEvent(kind, target, details, operator) {
  return {
    kind, target, details, at: FieldValue.serverTimestamp(), actor: operator,
  };
}

export function requireOperator(values) {
  const operator = values.operator?.trim();
  if (!operator || operator.length > 150) {
    throw new Error('Pass --operator with the accountable operator email for the audit log.');
  }
  return operator;
}
