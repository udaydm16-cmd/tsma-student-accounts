import { execFile } from 'node:child_process';
import { writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { parseArgs, promisify } from 'node:util';

const run = promisify(execFile);
const require = createRequire(import.meta.url);

async function configure() {
  const { values } = parseArgs({
    options: { project: { type: 'string' }, 'app-id': { type: 'string' } },
  });
  const project = values.project ?? '';
  const appId = values['app-id'];
  if (!/^[a-z][a-z0-9-]{4,28}[a-z0-9]$/.test(project) || project.startsWith('demo-')) {
    throw new Error('Pass the real project ID using --project.');
  }
  if (appId && !/^1:[0-9]+:web:[a-f0-9]+$/.test(appId)) {
    throw new Error('Pass a Firebase Web app ID using --app-id.');
  }
  const cli = require.resolve('firebase-tools/lib/bin/firebase.js');
  const args = [cli, 'apps:sdkconfig', 'WEB'];
  if (appId) args.push(appId);
  args.push('--project', project, '--non-interactive', '--json');
  const { stdout } = await run(process.execPath, args);
  const response = JSON.parse(stdout);
  const config = response.result?.sdkConfig;
  if (response.status !== 'success' || config?.projectId !== project ||
      (appId && config.appId !== appId) ||
      !/^1:[0-9]+:web:[a-f0-9]+$/.test(config.appId ?? '') ||
      ![config.apiKey, config.authDomain, config.messagingSenderId].every(
        (value) => typeof value === 'string' && value.trim(),
      )) {
    throw new Error('Firebase returned an incomplete Web configuration or a different project.');
  }
  const defines = {
    FIREBASE_API_KEY: config.apiKey,
    FIREBASE_APP_ID: config.appId,
    FIREBASE_SENDER_ID: config.messagingSenderId,
    FIREBASE_PROJECT_ID: config.projectId,
    FIREBASE_AUTH_DOMAIN: config.authDomain,
  };
  await writeFile('firebase.local.json', JSON.stringify(defines, null, 2) + '\n', { flag: 'wx' });
  console.log(`Configured the VS Code web launch for ${project}.`);
}

configure().catch((error) => {
  if (error.code === 'EEXIST') {
    console.error('firebase.local.json already exists. Review the current target before replacing it.');
  } else if (error.stdout) {
    try {
      console.error(JSON.parse(error.stdout).error ?? 'Firebase CLI could not retrieve the Web app configuration.');
    } catch {
      console.error('Firebase CLI could not retrieve the Web app configuration. Check the CLI sign-in and project access.');
    }
  } else {
    console.error(error.message);
  }
  process.exitCode = 1;
});
