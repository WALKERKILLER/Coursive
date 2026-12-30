#!/usr/bin/env node
// check-lockfiles.mjs — the npm lockfiles name the official registry.
// npm swaps registry.npmjs.org for whatever registry is configured, but leaves
// any other host as written, and npm 12 refuses to download from a host that is
// not the configured registry (EALLOWREMOTE). A lockfile written behind a
// mirror therefore installs only behind that same mirror.
// Zero dependencies; Node >= 18.
import { readFile } from 'node:fs/promises';
import process from 'node:process';

const OFFICIAL = 'https://registry.npmjs.org/';
const files = process.argv.length > 2 ? process.argv.slice(2) : ['agent/package-lock.json', 'site/package-lock.json', 'relay/cloudflare/package-lock.json'];

let failed = false;
for (const file of files) {
  const { packages } = JSON.parse(await readFile(file, 'utf8'));
  const foreign = Object.entries(packages).filter(([, entry]) => entry.resolved && !entry.resolved.startsWith(OFFICIAL));
  if (!foreign.length) continue;
  failed = true;
  console.error(`check-lockfiles: ${file} has ${foreign.length} packages outside ${OFFICIAL}, first: ${foreign[0][0]} (${foreign[0][1].resolved})`);
}
if (failed) {
  console.error('check-lockfiles: replace the mirror host with registry.npmjs.org in the "resolved" fields');
  process.exit(1);
}
console.log(`check-lockfiles: OK (${files.length} lockfiles)`);
