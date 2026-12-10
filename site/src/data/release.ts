// Release data, read once at build time from the GitHub API, and the mirror
// list the app itself uses (coursive-plugins/mirrors.json). Downloads come from
// the `latest` release, whose file names never change, so a page built before
// a release still links to the current packages; while it is missing or behind,
// the release it follows is linked directly. A failed request leaves the
// download section pointing at the GitHub releases page.
import { CHANNEL, REPO, toRelease, type Mirror, type Release } from './assets';

export { PROBE, REPO } from './assets';
export type { Asset, Kind, Mirror, Platform, Release } from './assets';

const MIRRORS = 'https://raw.githubusercontent.com/WALKERKILLER/coursive-plugins/main/mirrors.json';

const headers: Record<string, string> = { Accept: 'application/vnd.github+json', 'User-Agent': 'coursive-site' };
if (process.env.GITHUB_TOKEN) headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;

async function json(url: string) {
  const res = await fetch(url, { headers, signal: AbortSignal.timeout(15_000) });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  return res.json();
}

// The same order as scripts/release-latest.mjs: newest stable release, else newest pre-release.
const semver = /^v(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$/;
function newer(a: string, b: string) {
  const x = semver.exec(a)!, y = semver.exec(b)!;
  for (let i = 1; i <= 3; i++) if (+x[i] !== +y[i]) return +x[i] > +y[i];
  if (!x[4] || !y[4]) return !x[4] && !!y[4];
  const p = x[4].split('.'), q = y[4].split('.');
  for (let i = 0; i < Math.max(p.length, q.length); i++) {
    if (p[i] === undefined || q[i] === undefined) return q[i] === undefined;
    if (p[i] === q[i]) continue;
    const n = /^\d+$/.test(p[i]), m = /^\d+$/.test(q[i]);
    return n && m ? +p[i] > +q[i] : n !== m ? m : p[i] > q[i];
  }
  return false;
}

let pending: Promise<{ release: Release | null; mirrors: Mirror[] }> | undefined;

/** The current release (the `latest` channel where it is up to date) and the mirrors that serve release files. */
export function loadDownloads() {
  return (pending ??= (async () => {
    let release: Release | null = null;
    let mirrors: Mirror[] = [{ id: 'direct', name: 'GitHub', template: '{url}' }];
    try {
      const list = (await json(`https://api.github.com/repos/${REPO}/releases?per_page=30`)) as any[];
      const versions = list.filter((r) => !r.draft && semver.test(r.tag_name));
      const stable = versions.filter((r) => !r.prerelease);
      const source = (stable.length ? stable : versions).reduce<any>((best, r) => (!best || newer(r.tag_name, best.tag_name) ? r : best), null);
      const channel = list.find((r) => r.tag_name === CHANNEL);
      const alias = channel ? toRelease(channel) : null;
      release = alias && (!source || alias.tag === source.tag_name) ? alias : source ? toRelease(source) : null;
    } catch (e) {
      console.warn(`[site] release data unavailable: ${(e as Error).message}`);
    }
    try {
      const m = (await json(MIRRORS)) as { mirrors: { id: string; name: string; template: string; kinds: string[] }[] };
      const usable = m.mirrors.filter((x) => x.kinds.includes('release') && x.template.includes('{url}'));
      if (usable.length) mirrors = usable.map(({ id, name, template }) => ({ id, name, template }));
    } catch (e) {
      console.warn(`[site] mirror list unavailable: ${(e as Error).message}`);
    }
    return { release, mirrors };
  })());
}
