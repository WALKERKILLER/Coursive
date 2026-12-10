import { argbFromHex, Hct, SchemeTonalSpot } from '@material/material-color-utilities';

import { SEEDS, SEED } from './seeds';

export { SEEDS, SEED };

// mdui variable suffix → scheme role. The app builds its scheme with
// ColorScheme.fromSeed (tonal spot, 2021 spec); SchemeTonalSpot gives the same tones.
const ROLES: Record<string, string> = {
  primary: 'primary', 'on-primary': 'onPrimary', 'primary-container': 'primaryContainer', 'on-primary-container': 'onPrimaryContainer',
  secondary: 'secondary', 'on-secondary': 'onSecondary', 'secondary-container': 'secondaryContainer', 'on-secondary-container': 'onSecondaryContainer',
  tertiary: 'tertiary', 'on-tertiary': 'onTertiary', 'tertiary-container': 'tertiaryContainer', 'on-tertiary-container': 'onTertiaryContainer',
  error: 'error', 'on-error': 'onError', 'error-container': 'errorContainer', 'on-error-container': 'onErrorContainer',
  background: 'background', 'on-background': 'onBackground', surface: 'surface', 'on-surface': 'onSurface',
  'surface-variant': 'surfaceVariant', 'on-surface-variant': 'onSurfaceVariant', 'surface-dim': 'surfaceDim', 'surface-bright': 'surfaceBright',
  'surface-container-lowest': 'surfaceContainerLowest', 'surface-container-low': 'surfaceContainerLow', 'surface-container': 'surfaceContainer',
  'surface-container-high': 'surfaceContainerHigh', 'surface-container-highest': 'surfaceContainerHighest',
  outline: 'outline', 'outline-variant': 'outlineVariant', 'inverse-surface': 'inverseSurface', 'inverse-on-surface': 'inverseOnSurface',
  'inverse-primary': 'inversePrimary', 'surface-tint-color': 'surfaceTint', shadow: 'shadow', scrim: 'scrim',
};

// Fixed roles the replica's assistant mascot is painted with (bot_avatar.dart botPalette).
const FIXED = { 'primary-fixed': 'primaryFixed', 'primary-fixed-dim': 'primaryFixedDim', 'on-primary-fixed': 'onPrimaryFixed', 'tertiary-fixed-dim': 'tertiaryFixedDim' };

const rgb = (argb: number) => `${(argb >> 16) & 255}, ${(argb >> 8) & 255}, ${argb & 255}`;
const hex = (argb: number) => `#${(argb & 0xffffff).toString(16).padStart(6, '0')}`;
const schemeOf = (seed: string, dark: boolean) => new SchemeTonalSpot(Hct.fromInt(argbFromHex(seed)), dark, 0);

/** mdui's colour variables for [seed], light and dark, as `name: "r, g, b"`, plus the fixed roles. */
export function schemeVars(seed: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const dark of [false, true]) {
    const scheme = schemeOf(seed, dark) as unknown as Record<string, number>;
    for (const [name, role] of Object.entries(ROLES)) out[`--mdui-color-${name}-${dark ? 'dark' : 'light'}`] = rgb(scheme[role]);
  }
  const light = schemeOf(seed, false) as unknown as Record<string, number>;
  for (const [name, role] of Object.entries(FIXED)) out[`--fixed-${name}`] = rgb(light[role]);
  return out;
}

const decls = (vars: Record<string, string>) => Object.entries(vars).map(([k, v]) => `${k}:${v}`).join(';');

/** The default scheme on :root and one class per curated seed on <html>. */
export function seedCss(): string {
  const rules = [`:root:root{${decls(schemeVars(SEED))}}`]; // doubled to win over mdui.css defaults
  for (const s of SEEDS.slice(1)) rules.push(`:root:root.seed-${s.id}{${decls(schemeVars(s.hex))}}`);
  return rules.join('');
}

// Course palettes, scoped by class: each role resolves per light/dark through light-dark().
const COURSE_ROLES = [
  'primary', 'onPrimary', 'primaryContainer', 'onPrimaryContainer', 'secondary', 'secondaryContainer', 'onSecondaryContainer',
  'tertiary', 'tertiaryContainer', 'onTertiaryContainer', 'surfaceContainerLow', 'surfaceContainerHigh', 'onSurface', 'onSurfaceVariant',
] as const;
const kebab = (s: string) => s.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`);

/** `.k-<id>{--k-primary:light-dark(#…,#…);…}` for each course seed. */
export function courseCss(courses: Record<string, string>): string {
  return Object.entries(courses)
    .map(([id, seed]) => {
      const l = schemeOf(seed, false) as unknown as Record<string, number>;
      const d = schemeOf(seed, true) as unknown as Record<string, number>;
      return `.k-${id}{${COURSE_ROLES.map((r) => `--k-${kebab(r)}:light-dark(${hex(l[r])},${hex(d[r])})`).join(';')}}`;
    })
    .join('');
}
