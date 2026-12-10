import { en, type Dict } from './en';
import { zhCN } from './zh-cn';
import { zhTW } from './zh-tw';
import { replicaText, type ReplicaText } from '../replica/content';
import { toTraditional } from './tw';

export const LOCALES = ['en', 'zh-cn', 'zh-tw'] as const;
export type Locale = (typeof LOCALES)[number];
export const LOCALE_NAMES: Record<Locale, string> = { en: 'English', 'zh-cn': '简体中文', 'zh-tw': '繁體中文' };

const dicts: Record<Locale, Dict> = { en, 'zh-cn': zhCN, 'zh-tw': zhTW };
export const dict = (l: Locale) => dicts[l];

/** The replica's strings; Traditional Chinese is converted from the app's Simplified strings. */
export const replicaFor = (l: Locale): ReplicaText => (l === 'en' ? replicaText.en : l === 'zh-cn' ? replicaText.zh : toTraditional(replicaText.zh));

/** A page path in [l] under the site's base, with the trailing slash the config asks for. */
export function localePath(l: Locale, path = '') {
  const base = import.meta.env.BASE_URL.replace(/\/$/, '');
  return `${base}${l === 'en' ? '' : `/${l}`}/${path}`;
}

export const fmt = (s: string, vars: Record<string, string | number>) => s.replace(/\{(\w+)\}/g, (_, k) => String(vars[k] ?? ''));
