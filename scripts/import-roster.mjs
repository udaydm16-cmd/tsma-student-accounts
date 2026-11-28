import { createHash, randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { FieldValue } from 'firebase-admin/firestore';
import { connect, operationEvent, requireOperator } from './project.mjs';

const canonicalId = /^TSMA-([0-9]{1,9})$/;
const digest = (value) => createHash('sha256').update(value).digest('hex');
const uidFor = (email) => `roster_${digest(email)}`;
const reservationFor = (id) => canonicalId.test(id) ? id : `legacy_${digest(id)}`;

function importBelt(raw = 'white') {
  if (typeof raw !== 'string') return null;
  const value = raw.trim().toLowerCase().replace(/belt/g, '').replace(/[-_\s]/g, '');
  if (/^brown[123]?$/.test(value)) return 'brown';
  return ['white', 'juniorYellow', 'seniorYellow', 'orange', 'green', 'blue', 'black']
    .find(belt => belt.toLowerCase() === value) ?? null;
}

function validateRoster(input, existingTsma, studentIdLogin) {
  if (!Array.isArray(input) || !input.length) throw new Error('Provide a nonempty JSON array.');
  const ids = new Set();
  const emails = new Set();
  return input.map((row, index) => {
    const error = (message) => new Error(`Row ${index + 1}: ${message}`);
    if (row == null || typeof row !== 'object' || Array.isArray(row) ||
        Object.keys(row).some(key => !['id', 'name', 'email', 'phone', 'belt'].includes(key)) ||
        !['id', 'name', 'email', 'phone'].every((key) => typeof row[key] === 'string')) {
      throw error('Expected id, name, email and phone as strings, with an optional belt.');
    }
    const roll = /^(?:TSMA-)?([0-9]{1,9})$/.exec(row.id)?.[1];
    if (existingTsma && !roll) throw error('Expected a numeric roll number or numeric TSMA ID.');
    const id = existingTsma ? 'TSMA-' + roll.padStart(3, '0') : row.id;
    const belt = existingTsma ? 'white' : importBelt(row.belt);
    if (!belt) throw error('Unknown belt. Use the TSMA belt name.');
    const name = row.name.trim();
    const email = row.email.trim().toLowerCase();
    const phone = row.phone.replace(/\.0+$/, '').replace(/[\s()-]/g, '');
    if (!id.trim() || id.length > 128 || /[\p{Cc}\p{Cf}]/u.test(id)) throw error('Invalid TSMA ID.');
    if (name.length < 2 || name.length > 120 || /[\p{Cc}]/u.test(name)) throw error('Invalid name.');
    if ((!studentIdLogin || email) && (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254)) throw error('Invalid email.');
    if ((!studentIdLogin || phone) && !/^\+?[0-9]{7,15}$/.test(phone)) throw error('Invalid phone.');
    if (ids.has(id) || (!studentIdLogin && emails.has(email))) throw error('Duplicate ID or email in the input.');
    ids.add(id);
    emails.add(email);
    return {
      id, name, email, phone, belt, studentIdLogin,
      uid: uidFor(studentIdLogin ? 'student-id:' + id : email),
      authEmail: studentIdLogin ? `${id.toLowerCase()}@student-login.tsma.invalid` : email,
      reservation: reservationFor(id),
      sequence: Number(canonicalId.exec(id)?.[1] ?? 0),
    };
  });
}

function checkExisting(row, existing, holder) {
  if (!existing && !holder) return false;
  if (holder?.uid !== row.uid || existing?.source !== 'roster' ||
      existing?.tsmaId !== row.id || existing.name !== row.name ||
      (!row.studentIdLogin && (existing.email !== row.email || existing.phone !== row.phone))) {
    throw new Error('A matching ID or profile already exists with different data.');
  }
  return true;
}

async function authFor(auth, row) {
  try {
    const user = await auth.getUserByEmail(row.authEmail);
    if (user.uid !== row.uid) throw new Error('This email already belongs to a different Auth account.');
    return user;
  } catch (error) {
    if (error.code === 'auth/user-not-found') return null;
    throw error;
  }
}

async function run() {
  const { values, db, auth } = connect({
    file: { type: 'string' },
    'existing-tsma': { type: 'boolean' },
    'student-id-login': { type: 'boolean' },
    operator: { type: 'string' },
  });
  const operator = requireOperator(values);
  if (!values.file) throw new Error('Pass --file with the roster JSON path.');
  if (values['student-id-login'] && !values['existing-tsma']) throw new Error('Student ID login import requires --existing-tsma.');
  const roster = validateRoster(JSON.parse(await readFile(values.file, 'utf8')), values['existing-tsma'], values['student-id-login']);
  const counter = db.doc('settings/counter');
  if (!(await counter.get()).exists) throw new Error('Bootstrap a verified admin before importing.');
  const refs = (row) => [
    db.collection('profiles').doc(row.uid),
    db.collection('studentIds').doc(row.reservation),
  ];
  let rowNumber = 0;
  let imported = 0;
  try {
    for (const row of roster) {
      rowNumber++;
      const [profile, id] = await db.getAll(...refs(row));
      checkExisting(row, profile.data(), id.data());
      await authFor(auth, row);
    }
    if (!values.apply) {
      console.log(`Dry run passed for ${roster.length} rows in ${values.project}.`);
      return;
    }
    rowNumber = 0;
    for (const row of roster) {
      rowNumber++;
      const [profile, reservation] = refs(row);
      if (!await authFor(auth, row)) {
        try {
          await auth.createUser({
            uid: row.uid, email: row.authEmail, displayName: row.name,
            emailVerified: row.studentIdLogin === true,
            password: randomBytes(32).toString('base64url'),
            disabled: row.belt === 'black',
          });
        } catch (error) {
          if (!['auth/uid-already-exists', 'auth/email-already-exists'].includes(error.code) ||
              !await authFor(auth, row)) throw error;
        }
      }
      const audit = db.collection('audit').doc();
      const created = await db.runTransaction(async (transaction) => {
        const allocation = await transaction.get(counter);
        const target = await transaction.get(profile);
        const holder = await transaction.get(reservation);
        if (checkExisting(row, target.data(), holder.data())) return false;
        const sequence = allocation.data()?.sequence;
        if (!Number.isInteger(sequence)) throw new Error('The ID counter is unavailable.');
        transaction.create(profile, {
          tsmaId: row.id, name: row.name, phone: row.phone,
          ...(row.studentIdLogin ? { parentEmail: row.email || null } : { email: row.email }),
          source: 'roster', belt: row.belt,
          status: row.studentIdLogin && !row.email ? 'contactPending' :
            row.belt === 'black' ? 'graduated' : 'active',
          ...(row.belt === 'black' ? { graduatedAt: FieldValue.serverTimestamp() } : {}),
          createdAt: FieldValue.serverTimestamp(), approvedAt: FieldValue.serverTimestamp(),
          auditId: audit.id,
        });
        transaction.create(reservation, { uid: row.uid });
        if (row.sequence > sequence) {
          transaction.update(counter, { sequence: row.sequence, uid: row.uid });
        }
        transaction.create(audit, operationEvent('import', row.uid, row.id, operator));
        return true;
      });
      if (created) imported++;
    }
  } catch (error) {
    throw new Error(`Stopped at row ${rowNumber} after importing ${imported} new profiles. Fix the conflict and rerun the same input. ${error.message}`);
  }
  console.log(`Imported ${imported} of ${roster.length} rows in ${values.project}; existing matches were kept.`);
}

run().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
