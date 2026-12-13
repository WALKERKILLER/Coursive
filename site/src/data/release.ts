// Release data, read once at build time from the GitHub API, and the mirror
// list the app itself uses (coursive-plugins/mirrors.json). Downloads come from
// the `latest` release, whose file names never change, so a page built before
// a release still links to the current packages; while it is missing or behind,
// the release it follows is linked directly. A failed request leaves the
// download section pointing at the GitHub releases page.
import { channels, REPO, type Mirror, type Release } from './assets';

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

let pending: Promise<{ stable: Release | null; beta: Release | null; mirrors: Mirror[] }> | undefined;

/** The newest stable and the newest pre-release (each from the `latest` channel where it is up to date) and the mirrors that serve release files. */
export function loadDownloads() {
  return (pending ??= (async () => {
    let stable: Release | null = null;
    let beta: Release | null = null;
    let mirrors: Mirror[] = [{ id: 'direct', name: 'GitHub', template: '{url}' }];
    try {
      const list = (await json(`https://api.github.com/repos/${REPO}/releases?per_page=30`)) as any[];
      ({ stable, beta } = channels(list));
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
    return { stable, beta, mirrors };
  })());
}
