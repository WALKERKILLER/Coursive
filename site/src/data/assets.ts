// Release shapes shared by the build (release.ts) and the download section,
// which refreshes them in the browser.

export const REPO = 'WALKERKILLER/Coursive';
export const PROBE = 'coursive-download-probe.png';
/** The release that holds versionless copies of the current packages (scripts/release-latest.mjs). */
export const CHANNEL = 'latest';

export type Platform = 'windows' | 'macos' | 'linux' | 'android';
export type Kind = 'setup' | 'winzip' | 'dmg' | 'maczip' | 'appimage' | 'deb' | 'rpm' | 'arch' | 'tar' | 'apk';
export interface Asset { name: string; url: string; size: number; platform: Platform; kind: Kind; arch: string }
export interface Release { tag: string; version: string; date: string; prerelease: boolean; url: string; assets: Asset[]; probe?: string }
export interface Mirror { id: string; name: string; template: string }

// coursive-[<version>-]<platform>-<arch>[-setup].<ext>; the channel's copies carry no version.
const PATTERN = /^coursive-(?:.+?-)?(windows|macos|linux|android)-([a-z0-9_-]+?)(-setup)?\.(exe|zip|dmg|AppImage|deb|rpm|pkg\.tar\.zst|tar\.gz|apk)$/;
function classify(name: string): Pick<Asset, 'platform' | 'kind' | 'arch'> | null {
  const m = PATTERN.exec(name);
  if (!m) return null;
  const [, platform, arch, setup, ext] = m;
  const kind: Kind | undefined =
    platform === 'windows' ? (setup ? 'setup' : ext === 'zip' ? 'winzip' : undefined)
    : platform === 'macos' ? (ext === 'dmg' ? 'dmg' : ext === 'zip' ? 'maczip' : undefined)
    : platform === 'android' ? (ext === 'apk' ? 'apk' : undefined)
    : ({ AppImage: 'appimage', deb: 'deb', rpm: 'rpm', 'pkg.tar.zst': 'arch', 'tar.gz': 'tar' } as Record<string, Kind>)[ext];
  return kind ? { platform: platform as Platform, kind, arch } : null;
}

interface Marker { tag: string; published: string; prerelease: boolean; url: string }
/** What the channel release's notes say it holds. */
export function marker(body: string | null | undefined): Marker | null {
  const m = /<!-- coursive-latest (\{.*?\}) -->/.exec(body ?? '');
  try { return m ? JSON.parse(m[1]) : null; } catch { return null; }
}

/** A GitHub release object as the site shows it; for the channel, version and date come from its marker. */
export function toRelease(r: any): Release | null {
  const mark = r.tag_name === CHANNEL ? marker(r.body) : null;
  if (r.tag_name === CHANNEL && !mark) return null;
  const assets: Asset[] = [];
  let probe: string | undefined;
  for (const a of r.assets ?? []) {
    if (a.name === PROBE) probe = a.browser_download_url;
    const c = classify(a.name);
    if (c) assets.push({ name: a.name, url: a.browser_download_url, size: a.size, ...c });
  }
  if (!assets.length) return null;
  const tag = mark?.tag ?? r.tag_name;
  return { tag, version: tag.replace(/^v/, ''), date: mark?.published ?? r.published_at, prerelease: mark?.prerelease ?? r.prerelease, url: mark?.url ?? r.html_url, assets, probe };
}
