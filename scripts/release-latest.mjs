#!/usr/bin/env node
// release-latest.mjs — keeps the `latest` release (docs/release-policy.md,
// "The latest channel"): copies of the current release's packages under names
// without a version, so a link such as
//   https://github.com/<repo>/releases/download/latest/coursive-windows-x64-setup.exe
// always fetches the current build. The website links there.
//
//   node scripts/release-latest.mjs [--repo owner/name] [--dry-run]
//
// The channel follows GitHub's latest release, the newest stable one, or the
// newest pre-release while no stable release exists. Packages are copied
// unchanged once their size and SHA-256 match GitHub's digest; the download
// probe comes from the brand assets and SHA256SUMS.txt lists every file.
// Files that already match are skipped, the channel never moves to an older
// version, and a `latest` release this script did not make is left alone.
// The release is a pre-release with a non-v tag, so GitHub's Latest marker
// and the app's update check (v* tags) both ignore it. Needs an authenticated gh.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import process from 'node:process';
import { pathToFileURL } from 'node:url';
import { compare, parse } from './release.mjs';

export const ALIAS = 'latest';
export const PROBE = 'coursive-download-probe.png';
export const SUMS = 'SHA256SUMS.txt';
const PROBE_SOURCE = path.join(path.dirname(new URL(import.meta.url).pathname), '..', 'assets/brand/logo/coursive-rounded-128.png');
const MARK = /<!-- coursive-latest (\{.*?\}) -->/;

export class ChannelError extends Error {}

const versionOf = (r) => r.tag_name.slice(1);
const published = (r) => !r.draft && r.tag_name.startsWith('v') && parse(r.tag_name.slice(1)) !== null;

/** The release the channel follows: the newest stable one, else the newest pre-release; null when none. */
export function source(releases) {
  const list = releases.filter(published);
  const stable = list.filter((r) => !r.prerelease);
  return [...(stable.length ? stable : list)].sort((a, b) => compare(versionOf(a), versionOf(b))).at(-1) ?? null;
}

/** The versionless name of one of a release's packages, or null for a file the channel doesn't carry. */
export function channelName(name, version) {
  const prefix = `coursive-${version}-`;
  return name.startsWith(prefix) ? `coursive-${name.slice(prefix.length)}` : null;
}

/** What the channel's notes record about the release it holds, or null. */
export function marker(body) {
  const m = MARK.exec(body ?? '');
  if (!m) return null;
  try { return JSON.parse(m[1]); } catch { return null; }
}

export function notes(src) {
  const version = versionOf(src);
  const mark = JSON.stringify({ tag: src.tag_name, published: src.published_at, prerelease: src.prerelease, url: src.html_url });
  return [
    `<!-- coursive-latest ${mark} -->`,
    `Coursive ${version}, under file names that stay the same from one version to the next, so a download link here always fetches the current build. Release notes, source code and the original packages are in [Coursive ${version}](${src.html_url}).`,
    '',
    'This release is refreshed automatically after each release. Its tag and source archives do not follow the version.',
  ].join('\n');
}

const hex = (digest) => (digest?.startsWith('sha256:') ? digest.slice(7) : null);

/** The files the channel should hold, the ones to copy and the ones to remove, given the current channel release. */
export function plan(src, alias) {
  const version = versionOf(src);
  const current = marker(alias?.body);
  if (alias && !current) throw new ChannelError(`the ${ALIAS} release has no channel marker; it was not made by this script`);
  if (alias && !alias.prerelease) throw new ChannelError(`the ${ALIAS} release is not a pre-release; refusing to change it`);
  if (current && compare(current.tag.slice(1), version) > 0) throw new ChannelError(`the channel holds ${current.tag}, newer than ${src.tag_name}`);
  const have = new Map((alias?.assets ?? []).map((a) => [a.name, a]));
  const files = src.assets.flatMap((a) => {
    const name = channelName(a.name, version);
    return name ? [{ from: a.name, name, size: a.size, sha256: hex(a.digest) }] : [];
  });
  if (!files.length) throw new ChannelError(`${src.tag_name} has no packages`);
  const copy = files.filter((f) => !f.sha256 || hex(have.get(f.name)?.digest) !== f.sha256);
  const keep = new Set([...files.map((f) => f.name), PROBE, SUMS]);
  const remove = [...have.keys()].filter((n) => !keep.has(n)).sort();
  return { version, files, copy, remove, notes: notes(src), current: current?.tag ?? null };
}

export const sums = (entries) => [...entries].sort(([a], [b]) => (a < b ? -1 : 1)).map(([name, sha]) => `${sha}  ${name}\n`).join('');

const sha256 = (file) => createHash('sha256').update(readFileSync(file)).digest('hex');

function main(argv) {
  const option = (name) => (argv.includes(name) ? argv[argv.indexOf(name) + 1] : undefined);
  const dry = argv.includes('--dry-run');
  const gh = (args, opts = {}) => execFileSync('gh', args, { encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'inherit'], ...opts });
  const repo = option('--repo') ?? process.env.GITHUB_REPOSITORY ?? gh(['repo', 'view', '--json', 'nameWithOwner', '-q', '.nameWithOwner']).trim();
  const releases = JSON.parse(gh(['api', `repos/${repo}/releases?per_page=100`]));
  const src = source(releases);
  if (!src) throw new ChannelError('no published release to follow');
  const alias = releases.find((r) => r.tag_name === ALIAS) ?? null;
  const p = plan(src, alias);
  const dir = mkdtempSync(path.join(tmpdir(), 'coursive-latest-'));
  try {
    const digests = new Map(p.files.filter((f) => f.sha256).map((f) => [f.name, f.sha256]));
    for (const f of p.files.filter((f) => !f.sha256 || p.copy.includes(f))) {
      if (dry) continue;
      gh(['release', 'download', src.tag_name, '--repo', repo, '--pattern', f.from, '--dir', dir, '--clobber']);
      const got = path.join(dir, f.from);
      const sha = sha256(got);
      if (statSync(got).size !== f.size || (f.sha256 && sha !== f.sha256)) throw new ChannelError(`${f.from} does not match its size or digest on GitHub`);
      renameSync(got, path.join(dir, f.name));
      digests.set(f.name, sha);
    }
    copyFileSync(PROBE_SOURCE, path.join(dir, PROBE));
    digests.set(PROBE, sha256(path.join(dir, PROBE)));
    writeFileSync(path.join(dir, SUMS), sums(digests));
    const have = new Map((alias?.assets ?? []).map((a) => [a.name, hex(a.digest)]));
    const extra = [PROBE, SUMS].filter((n) => have.get(n) !== sha256(path.join(dir, n)));
    const upload = [...p.copy.map((f) => f.name), ...extra];
    console.log(JSON.stringify({ repo, source: src.tag_name, channel: p.current, upload, remove: p.remove, dryRun: dry }));
    if (dry) return;
    if (!alias) {
      // The alias tag does not follow the version. In Actions it marks the run's
      // own commit: the workflow token may not create a ref to an older commit
      // whose workflow files differ from the current ones (HTTP 403).
      const sha = process.env.GITHUB_SHA || gh(['api', `repos/${repo}/commits/${src.tag_name}`, '-q', '.sha']).trim();
      gh(['release', 'create', ALIAS, '--repo', repo, '--prerelease', '--latest=false', '--target', sha, '--title', 'Coursive (latest)', '--notes', p.notes]);
    }
    // One file at a time, so a failure leaves every other link working; a rerun finishes the rest.
    for (const name of upload) gh(['release', 'upload', ALIAS, '--repo', repo, '--clobber', path.join(dir, name)]);
    for (const name of p.remove) gh(['release', 'delete-asset', ALIAS, name, '--repo', repo, '--yes']);
    gh(['release', 'edit', ALIAS, '--repo', repo, '--prerelease', '--title', `Coursive ${p.version} (latest)`, '--notes', p.notes]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const isMain = process.argv[1] && pathToFileURL(path.resolve(process.argv[1])).href === import.meta.url;
if (isMain) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    console.error(`release-latest: ${error.message}`);
    process.exit(1);
  }
}
