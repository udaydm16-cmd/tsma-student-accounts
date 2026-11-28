import { readFile } from 'node:fs/promises';
import { connect, operationEvent, requireOperator } from './project.mjs';

async function run() {
  const { values, db } = connect({
    operator: { type: 'string' },
    'confirm-venue-change': { type: 'boolean' },
    file: { type: 'string' },
  });
  const operator = requireOperator(values);
  const file = values.file ?? new URL('../config/venue.json', import.meta.url);
  const { latitude, longitude, radius } = JSON.parse(await readFile(file, 'utf8'));
  if (!Number.isFinite(latitude) || Math.abs(latitude) > 90 ||
      !Number.isFinite(longitude) || Math.abs(longitude) > 180 ||
      !Number.isFinite(radius) || radius < 20 || radius > 5000) {
    throw new Error('Provide valid venue coordinates and a radius from 20 to 5,000 metres.');
  }
  console.log(`Project ${values.project}: ${latitude}, ${longitude}, radius ${radius} m.`);
  if (!values.apply) {
    console.log('Preview only. Use --apply --confirm-venue-change to confirm changing where attendance is accepted.');
    return;
  }
  if (!values['confirm-venue-change']) {
    throw new Error('Confirm that you want to change the class location with --confirm-venue-change.');
  }
  const target = db.doc('settings/venue');
  const audit = db.collection('audit').doc();
  const changed = await db.runTransaction(async (transaction) => {
    const previous = (await transaction.get(target)).data();
    if (previous?.latitude === latitude && previous.longitude === longitude &&
        previous.radius === radius) return false;
    const data = { latitude, longitude, radius, auditId: audit.id };
    transaction.set(target, data);
    transaction.create(audit, operationEvent('venue', target.id, data, operator));
    return true;
  });
  console.log(changed ? 'Venue updated.' : 'Venue already matches this configuration.');
}

run().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
