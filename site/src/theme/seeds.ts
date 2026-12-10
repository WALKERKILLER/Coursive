/**
 * The app's curated seeds, in picker order, from app/lib/theme/prefs.dart
 * (kSeedPalette). The first is the default.
 */
export const SEEDS = [
  { id: 'azure', hex: '#3F6CB4' },
  { id: 'indigo', hex: '#2E6E6A' },
  { id: 'pine', hex: '#4F7A3A' },
  { id: 'amber', hex: '#B0782A' },
  { id: 'cinnabar', hex: '#B4443A' },
  { id: 'begonia', hex: '#B0507A' },
  { id: 'wisteria', hex: '#6E5AA8' },
  { id: 'graphite', hex: '#5D6670' },
] as const;
export type SeedId = (typeof SEEDS)[number]['id'];
export const SEED = SEEDS[0].hex;
