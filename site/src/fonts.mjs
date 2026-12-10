// Webfonts come from npmmirror, the npm registry mirror inside mainland China, so
// pages read well where GitHub Pages and Google Fonts are slow. The @fontsource
// packages are rewritten to it at build time (astro.config.mjs); LXGW WenKai is
// linked on Chinese pages for the handwritten notes.
export const FONT_MIRROR = 'https://registry.npmmirror.com';
export const WENKAI_CSS = `${FONT_MIRROR}/lxgw-wenkai-webfont/1.7.0/files/lxgwwenkai-regular.css`;
