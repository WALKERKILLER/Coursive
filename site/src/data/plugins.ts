// The plugin catalog the app's 发现 page reads: the index the coursive-plugins
// publish workflow signs (OfficialIndex in daemon/internal/sources/market.go),
// fetched once at build time. The replica's plugin page lists exactly these
// entries; a failed request leaves it with the app's own empty state.
const INDEX = 'https://raw.githubusercontent.com/WALKERKILLER/coursive-plugins/index/index.json';

export interface Plugin {
  id: string; title: string; summary: string; author: string; official: boolean; source: boolean;
  categories: string[]; homepage: string; version: string; published: string;
  /** A Material symbol name, or the file name of an image under plugin-icons/. */
  icon: string; image: boolean;
}
export interface PluginIcon { file: string; type: string; bytes: Uint8Array<ArrayBuffer> }

const DATA_URL = /^data:(image\/(?:svg\+xml|png|jpeg|webp));base64,(.+)$/;
const EXT: Record<string, string> = { 'image/svg+xml': 'svg', 'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp' };

let pending: Promise<{ plugins: Plugin[]; icons: PluginIcon[] }> | undefined;

export function loadPlugins() {
  return (pending ??= (async () => {
    const plugins: Plugin[] = [];
    const icons: PluginIcon[] = [];
    try {
      const res = await fetch(INDEX, { signal: AbortSignal.timeout(15_000) });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const index = (await res.json()) as { plugins: any[] };
      for (const p of index.plugins) {
        const v = p.versions?.[0] ?? {};
        const m = DATA_URL.exec(p.icon ?? '');
        let icon = typeof p.icon === 'string' && /^[a-z_]+$/.test(p.icon) ? p.icon : 'extension';
        if (m) {
          icon = `${p.id}.${EXT[m[1]]}`;
          icons.push({ file: icon, type: m[1], bytes: new Uint8Array(Buffer.from(m[2], 'base64')) });
        }
        plugins.push({
          id: p.id, title: p.title, summary: p.summary ?? '', author: p.author ?? '', official: p.official === true,
          source: (p.kinds ?? []).includes('sources') || (p.categories ?? []).includes('source'),
          categories: p.categories ?? [], homepage: p.homepage ?? '', version: v.version ?? '', published: v.published ?? '',
          icon, image: !!m,
        });
      }
    } catch (e) {
      console.warn(`[site] plugin catalog unavailable: ${(e as Error).message}`);
    }
    return { plugins, icons };
  })());
}
