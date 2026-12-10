// Light, dark or system appearance plus the accent seed, shared by the header
// menu and the replica's settings page. The inline script in Base.astro applies
// the stored choice before first paint; this module changes it afterwards.
import { SEEDS, type SeedId } from '../theme/seeds';

export type Mode = 'system' | 'light' | 'dark';
export interface ThemeState { mode: Mode; seed: SeedId; dark: boolean }

const MODE_KEY = 'coursive.theme';
const SEED_KEY = 'coursive.seed';
const EVENT = 'coursive-theme';
const root = () => document.documentElement;
const media = () => matchMedia('(prefers-color-scheme: dark)');

function read<T extends string>(key: string, allowed: readonly T[], fallback: T): T {
  try {
    const v = localStorage.getItem(key) as T | null;
    return v && allowed.includes(v) ? v : fallback;
  } catch {
    return fallback;
  }
}
function write(key: string, value: string) {
  try {
    localStorage.setItem(key, value);
  } catch {
    // Private browsing: the choice lasts for this page only.
  }
}

const seedIds = SEEDS.map((s) => s.id);
export const getMode = () => read<Mode>(MODE_KEY, ['system', 'light', 'dark'], 'system');
export const getSeed = () => read<SeedId>(SEED_KEY, seedIds, 'azure');
export const state = (): ThemeState => ({ mode: getMode(), seed: getSeed(), dark: root().classList.contains('mdui-theme-dark') });

function apply() {
  const mode = getMode();
  const dark = mode === 'dark' || (mode === 'system' && media().matches);
  const cl = root().classList;
  cl.toggle('mdui-theme-dark', dark);
  cl.toggle('mdui-theme-light', !dark);
  for (const id of seedIds) cl.toggle(`seed-${id}`, id === getSeed() && id !== 'azure');
  const surface = getComputedStyle(root()).getPropertyValue('--mdui-color-surface').trim();
  document.querySelector('meta[name="theme-color"]')?.setAttribute('content', `rgb(${surface})`);
  document.dispatchEvent(new CustomEvent<ThemeState>(EVENT, { detail: state() }));
}

export interface Origin { x: number; y: number }

/** Runs [change] with a circular reveal from [from], a short cross-fade without View Transitions, or instantly under reduced motion. */
function transition(change: () => void, from?: Origin) {
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (reduce) return change();
  if (!document.startViewTransition) {
    root().classList.add('theme-fading');
    change();
    setTimeout(() => root().classList.remove('theme-fading'), 400);
    return;
  }
  const x = from?.x ?? innerWidth / 2, y = from?.y ?? 0;
  const r = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
  const vt = document.startViewTransition(change);
  vt.ready.then(() => {
    root().animate(
      { clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${r}px at ${x}px ${y}px)`] },
      { duration: 560, easing: 'cubic-bezier(0.2, 0, 0, 1)', pseudoElement: '::view-transition-new(root)' },
    );
  }, () => {});
}

export function setMode(mode: Mode, from?: Origin) {
  if (mode === getMode()) return;
  const wasDark = root().classList.contains('mdui-theme-dark');
  const willDark = mode === 'dark' || (mode === 'system' && media().matches);
  write(MODE_KEY, mode);
  // Picking "system" while already matching it changes nothing on screen.
  if (wasDark === willDark) return apply();
  transition(apply, from);
}

export function setSeed(seed: SeedId, from?: Origin) {
  if (seed === getSeed()) return;
  write(SEED_KEY, seed);
  transition(apply, from);
}

export const onTheme = (fn: (s: ThemeState) => void) => {
  const h = (e: Event) => fn((e as CustomEvent<ThemeState>).detail);
  document.addEventListener(EVENT, h);
  return () => document.removeEventListener(EVENT, h);
};

/** Follows the system while in system mode and keeps tabs in step; call once per page. */
export function watchTheme() {
  media().addEventListener('change', () => getMode() === 'system' && transition(apply));
  addEventListener('storage', (e) => (e.key === MODE_KEY || e.key === SEED_KEY) && apply());
}

export const originOf = (el: Element): Origin => {
  const r = el.getBoundingClientRect();
  return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
};
