// The home dashboard's layout rules, ported from app/lib/features/home/home_layout.dart:
// tile sizes in grid units, the form each size takes, the modules and the dense placement.
import type { IconName } from '../icons';

export interface Size { w: number; h: number }
export type Form = 'small' | 'tall' | 'wide' | 'large' | 'banner' | 'hero';
export type Module = 'greeting' | 'quote' | 'canvases' | 'continueWatching' | 'upNext' | 'downloads' | 'quickActions' | 'activity' | 'courses';
export interface Tile { module: Module; size: Size }
export interface Slot { col: number; row: number; w: number; h: number }

const S = (w: number, h: number): Size => ({ w, h });
const small = S(1, 1), tall = S(1, 2), wide = S(2, 1), large = S(2, 2), banner = S(4, 1), hero = S(4, 2);

/** Each module's sizes; the first is the one a newly added tile takes. */
export const MODULES: Record<Module, { sizes: Size[]; icon: IconName }> = {
  greeting: { sizes: [wide, small, banner, large], icon: 'wavingHand' },
  quote: { sizes: [wide, tall, large, banner], icon: 'formatQuote' },
  canvases: { sizes: [hero, large, wide, banner], icon: 'gridView' },
  continueWatching: { sizes: [large, small, wide, banner, hero], icon: 'playCircle' },
  upNext: { sizes: [tall, small, wide, large, banner], icon: 'eventNote' },
  downloads: { sizes: [small, wide, tall, large], icon: 'download' },
  quickActions: { sizes: [small, wide, tall, banner], icon: 'bolt' },
  activity: { sizes: [large, small, wide, banner, hero], icon: 'insights' },
  courses: { sizes: [large, small, wide, banner, hero], icon: 'schoolOutlined' },
};
export const ORDER = Object.keys(MODULES) as Module[];

export const DEFAULT_TILES: Tile[] = [
  { module: 'greeting', size: wide },
  { module: 'quote', size: wide },
  { module: 'canvases', size: hero },
  { module: 'continueWatching', size: large },
  { module: 'upNext', size: tall },
  { module: 'downloads', size: small },
  { module: 'quickActions', size: small },
  { module: 'activity', size: large },
  { module: 'courses', size: large },
];

export const same = (a: Size, b: Size) => a.w === b.w && a.h === b.h;
/** The size on a grid of [cols] columns: wider tiles shrink to it. */
export const fit = (s: Size, cols: number): Size => (s.w > cols ? S(cols, s.h) : s);
export const formOf = (s: Size): Form =>
  s.h === 1 ? (s.w === 1 ? 'small' : s.w >= 4 ? 'banner' : 'wide') : s.w === 1 ? 'tall' : s.w >= 4 ? 'hero' : 'large';
/** One row high: no room for a full header. */
export const strip = (f: Form) => f === 'small' || f === 'wide' || f === 'banner';
/** Content widths from which the grid has four columns. */
export const columnsFor = (width: number) => (width >= 720 ? 4 : 2);

/** CSS grid's dense auto flow: each tile at the first free cell, row by row, where it fits. */
export function place(sizes: Size[], cols: number): Slot[] {
  const taken = new Set<string>();
  const free = (c: number, r: number, w: number, h: number) => {
    if (c + w > cols) return false;
    for (let y = r; y < r + h; y++) for (let x = c; x < c + w; x++) if (taken.has(`${x},${y}`)) return false;
    return true;
  };
  return sizes.map((s) => {
    const w = Math.min(s.w, cols), h = s.h;
    let col = 0, row = 0;
    while (!free(col, row, w, h)) if (++col + w > cols) { col = 0; row++; }
    for (let y = row; y < row + h; y++) for (let x = col; x < col + w; x++) taken.add(`${x},${y}`);
    return { col, row, w, h };
  });
}
