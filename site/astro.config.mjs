// @ts-check
import { defineConfig } from 'astro/config';
import svelte from '@astrojs/svelte';
import sitemap from '@astrojs/sitemap';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { FONT_MIRROR } from './src/fonts.mjs';

// Without SITE_URL the site builds for GitHub Pages at /Coursive/. The Pages
// workflow passes the origin and base path from the Pages settings; a custom
// domain such as https://co.ryusel.com comes with an empty base path.
const site = process.env.SITE_URL || 'https://walkerkiller.github.io';
const base = process.env.SITE_URL ? process.env.SITE_BASE || '/' : '/Coursive';

// @fontsource faces load from the font mirror at the installed package's version;
// the bundled copy is the next source when that request fails.
function mirrorFonts() {
  return {
    name: 'coursive:font-mirror',
    enforce: /** @type {const} */ ('pre'),
    /** @param {string} code @param {string} id */
    transform(code, id) {
      const m = id.match(/node_modules\/(@fontsource-variable\/[^/]+)\/[^/?]+\.css$/);
      if (!m) return;
      const { version } = JSON.parse(readFileSync(join(dirname(id), 'package.json'), 'utf8'));
      const files = `${FONT_MIRROR}/${m[1]}/${version}/files/files/`;
      return code.replace(/src: url\(\.\/files\/([^)]+)\) format\('([^']+)'\);/g, (_, f, fmt) => `src: url(${files}${f}) format('${fmt}'), url(./files/${f}) format('${fmt}');`);
    },
  };
}

export default defineConfig({
  site,
  base,
  trailingSlash: 'always',
  i18n: {
    locales: ['en', 'zh-cn', 'zh-tw'],
    defaultLocale: 'en',
    routing: { prefixDefaultLocale: false },
  },
  integrations: [
    svelte(),
    sitemap({ i18n: { defaultLocale: 'en', locales: { en: 'en', 'zh-cn': 'zh-CN', 'zh-tw': 'zh-TW' } } }),
  ],
  vite: {
    plugins: [mirrorFonts()],
    // The colour utilities import without file extensions, which only a bundler resolves.
    ssr: { noExternal: ['@material/material-color-utilities'] },
    environments: { prerender: { resolve: { noExternal: ['@material/material-color-utilities'] } } },
    // Brand files stay in assets/brand, their single source; pages import them from there.
    server: { fs: { allow: ['..'] } },
  },
});
