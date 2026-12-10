// Build-time conversion of the replica's Simplified Chinese strings to Traditional
// Chinese with Taiwan phrasing (OpenCC cn → twp). Runs during the static build only.
import * as OpenCC from 'opencc-js';

const convert = OpenCC.Converter({ from: 'cn', to: 'twp' });
// App terms OpenCC leaves in mainland usage.
const terms: [RegExp, string][] = [[/視頻/g, '影片'], [/文字稿/g, '逐字稿'], [/課件/g, '講義'], [/插件/g, '外掛'], [/助手/g, '助理'], [/日程/g, '行事曆']];

function deep<T>(v: T): T {
  if (typeof v === 'string') return terms.reduce((s, [re, to]) => s.replace(re, to), convert(v)) as T;
  if (Array.isArray(v)) return v.map(deep) as T;
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, deep(x)])) as T;
  return v;
}

let cached: unknown;
export const toTraditional = <T>(v: T): T => (cached ??= deep(v)) as T;
