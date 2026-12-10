// The app's organic shape library, ported from app/lib/widgets/organic_shapes.dart.
// Every shape is resampled to a radius per angle around its centre, so two
// shapes morph by interpolating radii; paths are drawn with Catmull-Rom curves.

export type Shape =
  | 'circle' | 'squircle' | 'cookie4' | 'cookie6' | 'cookie7' | 'cookie9' | 'cookie12' | 'clover4' | 'clover8'
  | 'sunny' | 'verySunny' | 'softBurst' | 'flower' | 'puffy' | 'triangle' | 'pentagon' | 'diamond' | 'gem'
  | 'pill' | 'oval' | 'arch' | 'heart' | 'pebble' | 'mochi' | 'bean' | 'capsule' | 'droplet' | 'ghost';

type Pt = [number, number];
const { PI, cos, sin, abs, pow, sqrt, exp, atan2, min, max } = Math;
const N = 720;
// The app samples 180 angles; 64 keep the outline smooth at page sizes with a third of the path text.
export const SAMPLES = 64;

const polar = (r: (t: number) => number): Pt[] =>
  Array.from({ length: N }, (_, i) => {
    const t = (2 * PI * i) / N;
    const a = t - PI / 2;
    return [cos(a) * r(t), sin(a) * r(t)];
  });
const bump = (t: number, k: number, p: number) => pow((1 + cos(k * t)) / 2, p);
const superellipse = (t: number, a: number, b: number, n: number) => pow(pow(abs(sin(t) / a), n) + pow(abs(cos(t) / b), n), -1 / n);

function roundedPolygon(k: number, round: number, phase = 0): Pt[] {
  const verts: Pt[] = Array.from({ length: k }, (_, i) => {
    const a = -PI / 2 + phase + (2 * PI * i) / k;
    return [cos(a) * (1 - round), sin(a) * (1 - round)];
  });
  return Array.from({ length: N }, (_, i) => {
    const a = (2 * PI * i) / N;
    const nx = cos(a), ny = sin(a);
    let best = verts[0], bd = -Infinity;
    for (const v of verts) {
      const d = v[0] * nx + v[1] * ny;
      if (d > bd) { bd = d; best = v; }
    }
    return [best[0] + nx * round, best[1] + ny * round] as Pt;
  });
}

function stadium(w: number, h: number): Pt[] {
  return Array.from({ length: N }, (_, i) => {
    const a = (2 * PI * i) / N;
    const cx = cos(a) >= 0 ? w - h : -(w - h);
    return [cx + cos(a) * h, sin(a) * h] as Pt;
  });
}

function arch(): Pt[] {
  const out: Pt[] = [];
  for (let i = 0; i <= 180; i++) { const a = PI + (PI * i) / 180; out.push([cos(a), sin(a) - 0.15]); }
  for (let i = 1; i <= 40; i++) out.push([1, -0.15 + (0.85 * i) / 40]);
  const rc = 0.28;
  for (let i = 0; i <= 30; i++) { const a = (2 * PI * i) / 120; out.push([1 - rc + rc * cos(a), 0.7 + rc * sin(a)]); }
  for (let i = 1; i < 40; i++) out.push([1 - rc - ((2 - 2 * rc) * i) / 40, 0.98]);
  for (let i = 0; i <= 30; i++) { const a = PI / 2 + (2 * PI * i) / 120; out.push([-1 + rc + rc * cos(a), 0.7 + rc * sin(a)]); }
  for (let i = 1; i < 40; i++) out.push([-1, 0.7 - (0.85 * i) / 40]);
  return out;
}

function outline(s: Shape): Pt[] {
  switch (s) {
    case 'circle': return polar(() => 1);
    case 'squircle': return polar((t) => pow(pow(abs(cos(t)), 4) + pow(abs(sin(t)), 4), -0.25));
    case 'cookie4': return polar((t) => 1 + 0.11 * cos(4 * t));
    case 'cookie6': return polar((t) => 1 + 0.085 * cos(6 * t));
    case 'cookie7': return polar((t) => 1 + 0.075 * cos(7 * t));
    case 'cookie9': return polar((t) => 1 + 0.065 * cos(9 * t));
    case 'cookie12': return polar((t) => 1 + 0.05 * cos(12 * t));
    case 'clover4': return polar((t) => 0.6 + 0.4 * pow(abs(cos(2 * t)), 0.55));
    case 'clover8': return polar((t) => 0.74 + 0.26 * pow(abs(cos(4 * t)), 0.6));
    case 'sunny': return polar((t) => 0.86 + 0.14 * bump(t, 8, 1.6));
    case 'verySunny': return polar((t) => 0.8 + 0.2 * bump(t, 12, 2.6));
    case 'softBurst': return polar((t) => 0.78 + 0.22 * bump(t, 10, 1.4));
    case 'flower': return polar((t) => 0.55 + 0.45 * pow(abs(cos(3 * t)), 0.7));
    case 'puffy': return polar((t) => 0.84 + 0.16 * pow(abs(cos(5 * t)), 0.35));
    case 'triangle': return roundedPolygon(3, 0.32);
    case 'pentagon': return roundedPolygon(5, 0.26);
    case 'diamond': return roundedPolygon(4, 0.24).map(([x, y]) => [x * 0.82, y * 1.12]);
    case 'gem': return roundedPolygon(6, 0.2, PI / 6).map(([x, y]) => [x * 0.86, y * 1.1]);
    case 'pill': return stadium(1, 0.56);
    case 'oval': return polar((t) => 1 / sqrt(pow(cos(t), 2) + pow(sin(t) / 0.72, 2)));
    case 'arch': return arch();
    case 'pebble': return polar((t) => (1 + 0.035 * sin(2 * t + 0.6)) / sqrt(pow(cos(t), 2) + pow(sin(t) / 0.8, 2)));
    case 'mochi': return polar((t) => superellipse(t, 1, 0.86, 2.7) * (1 - 0.04 * cos(t)));
    case 'bean':
      return polar((t) => {
        const a = atan2(sin(t), cos(t));
        return superellipse(t, 1, 0.72, 2.2) * (1 - 0.1 * exp((-a * a) / 0.22));
      });
    case 'capsule': return stadium(1, 0.74);
    case 'droplet': return polar((t) => 0.74 + 0.26 * pow((1 + cos(t)) / 2, 3));
    case 'ghost': return polar((t) => (cos(t) > 0 ? 0.86 : superellipse(t, 0.86, 0.98, 3.4)));
    case 'heart':
      return Array.from({ length: N }, (_, i) => {
        const t = (2 * PI * i) / N;
        const x = 16 * pow(sin(t), 3);
        const y = -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t));
        return [x / 17, y / 17 + 0.08] as Pt;
      });
  }
}

function raySegment(dx: number, dy: number, p: Pt, q: Pt): number | null {
  const ex = q[0] - p[0], ey = q[1] - p[1];
  const den = dx * ey - dy * ex;
  if (abs(den) < 1e-12) return null;
  const t = (p[0] * ey - p[1] * ex) / den;
  const u = (p[0] * dy - p[1] * dx) / den;
  if (t <= 0 || u < -1e-9 || u > 1 + 1e-9) return null;
  return t;
}

function polarOf(pts: Pt[]): Float64Array {
  let cx = 0, cy = 0;
  for (const p of pts) { cx += p[0]; cy += p[1]; }
  cx /= pts.length; cy /= pts.length;
  const rel = pts.map(([x, y]) => [x - cx, y - cy] as Pt);
  const out = new Float64Array(SAMPLES);
  for (let i = 0; i < SAMPLES; i++) {
    const a = -PI / 2 + (2 * PI * i) / SAMPLES;
    const dx = cos(a), dy = sin(a);
    let best = 0;
    for (let j = 0; j < rel.length; j++) {
      const hit = raySegment(dx, dy, rel[j], rel[(j + 1) % rel.length]);
      if (hit !== null && hit > best) best = hit;
    }
    out[i] = best;
  }
  let m = 0;
  for (const v of out) m = max(m, v);
  for (let i = 0; i < out.length; i++) out[i] /= m;
  return out;
}

const cache = new Map<Shape, Float64Array>();
export const radii = (s: Shape) => {
  let r = cache.get(s);
  if (!r) cache.set(s, (r = polarOf(outline(s))));
  return r;
};

export function morph(a: Shape, b: Shape, t: number): Float64Array {
  const ra = radii(a), rb = radii(b);
  if (t <= 0) return ra;
  if (t >= 1) return rb;
  return ra.map((v, i) => v + (rb[i] - v) * t);
}

const f = (n: number) => +n.toFixed(1);

/** A closed SVG path for [r] rotated by [rotation] and fitted into the box (centred, aspect kept). */
export function shapeD(r: Float64Array | Shape, x: number, y: number, w: number, h: number, rotation = 0): string {
  const rr = typeof r === 'string' ? radii(r) : r;
  const n = rr.length;
  const pts: Pt[] = [];
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
  for (let i = 0; i < n; i++) {
    const a = -PI / 2 + (2 * PI * i) / n + rotation;
    const p: Pt = [cos(a) * rr[i], sin(a) * rr[i]];
    pts.push(p);
    minX = min(minX, p[0]); maxX = max(maxX, p[0]); minY = min(minY, p[1]); maxY = max(maxY, p[1]);
  }
  const s = min(w / (maxX - minX), h / (maxY - minY));
  const cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
  const m = pts.map(([px, py]) => [x + w / 2 + (px - cx) * s, y + h / 2 + (py - cy) * s] as Pt);
  let d = `M${f(m[0][0])} ${f(m[0][1])}`;
  for (let i = 0; i < n; i++) {
    const p0 = m[(i - 1 + n) % n], p1 = m[i], p2 = m[(i + 1) % n], p3 = m[(i + 2) % n];
    d += `C${f(p1[0] + (p2[0] - p0[0]) / 6)} ${f(p1[1] + (p2[1] - p0[1]) / 6)} ${f(p2[0] - (p3[0] - p1[0]) / 6)} ${f(p2[1] - (p3[1] - p1[1]) / 6)} ${f(p2[0])} ${f(p2[1])}`;
  }
  return d + 'Z';
}

/** shapeD in a square of side [d] centred on (cx, cy), as the painters' `sq()` does. */
export const sqD = (r: Float64Array | Shape, cx: number, cy: number, d: number, rotation = 0) => shapeD(r, cx - d / 2, cy - d / 2, d, d, rotation);
