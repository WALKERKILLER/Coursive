import { getContext, setContext } from 'svelte';
import type { ReplicaText } from './content';
import type { Plugin } from '../data/plugins';
import { DEFAULT_TILES, type Tile } from './dash';

export type Page = 'home' | 'library' | 'course' | 'lecture' | 'schedule' | 'tasks' | 'downloads' | 'plugins' | 'settings' | 'canvas';
export interface Route { page: Page; course?: string; at?: number }

// Rail order, as the app's default NavLayout: four labelled destinations, then icons.
export const TABS: Page[] = ['home', 'library', 'schedule', 'tasks'];
export const ROOT: Record<Page, Page> = {
  home: 'home', library: 'library', course: 'library', lecture: 'library', canvas: 'home',
  schedule: 'schedule', tasks: 'tasks', downloads: 'downloads', plugins: 'plugins', settings: 'settings',
};

export class Replica {
  stack = $state<Route[]>([{ page: 'home' }]);
  assistant = $state(false);
  /** Seconds into lecture 5; the player and the transcript share it. */
  time = $state(627);
  playing = $state(false);
  done = $state<Record<string, boolean>>({});
  now = $state(new Date(2026, 11, 11, 23, 20));
  /** Bumped by the assistant so the lecture page seeks and scrolls. */
  seekTick = $state(0);
  /** The home dashboard and whether it is being arranged. */
  tiles = $state<Tile[]>(DEFAULT_TILES);
  editing = $state(false);
  /** The running download's progress, shared by the downloads page and its home tile. */
  dl = $state(0.38);
  constructor(public text: ReplicaText, public locale: string, public plugins: Plugin[] = []) {}

  get route() { return this.stack[this.stack.length - 1]; }
  get tab() { return ROOT[this.route.page]; }

  go(page: Page) {
    this.editing = false;
    if (ROOT[page] === page && this.tab === page && this.stack.length === 1) return;
    this.stack = [{ page }];
  }
  push(r: Route) { this.editing = false; this.stack = [...this.stack, r]; }
  back() { if (this.stack.length > 1) this.stack = this.stack.slice(0, -1); }
  seek(t: number) {
    this.time = t;
    this.seekTick++;
    if (this.route.page !== 'lecture') this.push({ page: 'lecture', course: 'cv' });
  }

  /** "{n}"-style placeholders; word order lives in the template. */
  fmt(s: string, vars: Record<string, string | number>) {
    return s.replace(/\{(\w+)\}/g, (_, k) => String(vars[k] ?? ''));
  }
  date(d: Date, tpl = this.text.monthDay) {
    const M = d.toLocaleDateString('en', { month: 'short' });
    return this.fmt(tpl, { m: d.getMonth() + 1, d: d.getDate(), y: d.getFullYear(), M });
  }
  lecture(n: number) { return this.fmt(this.text.demo.lecture, { n, t: this.text.demo.lectures[n - 1] }); }
  course(id: string) { return this.text.demo.courses[id]; }
}

const KEY = Symbol('replica');
export const provide = (r: Replica) => setContext(KEY, r);
export const use = () => getContext<Replica>(KEY);

export const clock = (s: number) => {
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = Math.floor(s % 60);
  const mm = String(m).padStart(2, '0'), ss = String(sec).padStart(2, '0');
  return h ? `${h}:${mm}:${ss}` : `${mm}:${ss}`;
};
