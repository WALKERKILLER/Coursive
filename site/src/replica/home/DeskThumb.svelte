<script lang="ts">
  // _DeskThumbPainter (app/lib/features/home/canvas_start.dart): the canvas in miniature,
  // in its own palette — dotted paper, an organic wash, as many cards as it holds (up to
  // four) joined by a thread of ink. Hovered, the cards rise at different depths.
  import { shapeD } from '../shapes';

  let { w, h, cards, seed, lecture = false }: { w: number; h: number; cards: number; seed: string; lecture?: boolean } = $props();

  // A small seeded generator, so each title keeps its own arrangement.
  function rng(s: string) {
    let a = 0;
    for (const ch of s) a = (Math.imul(a, 31) + ch.charCodeAt(0)) | 0;
    return () => {
      a = (a + 0x6d2b79f5) | 0;
      let t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }
  const fills = ['var(--c-surface-lowest)', 'var(--k-secondary-container)', 'var(--k-tertiary-container)', 'var(--k-primary-container)'];
  const scene = $derived.by(() => {
    const rnd = rng(seed);
    const wash = h * 1.1;
    const wx = rnd() < 0.5 ? w - wash * 0.55 : -wash * 0.45;
    const washD = shapeD('cookie7', wx, h - wash * 0.5, wash, wash, rnd());
    const n = cards <= 0 ? 1 : Math.min(cards, 4);
    const rects = Array.from({ length: n }, (_, i) => {
      const cw = w * (0.3 + rnd() * 0.16), ch = h * (0.28 + rnd() * 0.16);
      const x = w * 0.08 + (w * 0.84 - cw) * ((i + rnd() * 0.6) / n);
      const y = h * 0.12 + (h * 0.68 - ch) * rnd();
      return { x, y, w: cw, h: ch, depth: 0.5 + i * 0.35 };
    });
    let thread = '';
    if (rects.length > 1) {
      const f = rects[0];
      let px = f.x + f.w / 2, py = f.y + f.h - 4, bx = px, by = py;
      thread = `M${px} ${py}`;
      for (const r of rects.slice(1)) {
        const cx = r.x + r.w / 2, cy = r.y + r.h - 4;
        thread += `C${bx + 16} ${by + 18} ${r.x - 14} ${r.y + r.h + 10} ${cx} ${cy}`;
        bx = Math.max(bx, cx, r.x - 14, px + 16); by = Math.max(by, cy, r.y + r.h + 10, py + 18);
        px = cx; py = cy;
      }
    }
    return { washD, rects, thread };
  });
</script>

<svg class="th" viewBox="0 0 {w} {h}" width={w} height={h} aria-hidden="true">
  <rect width={w} height={h} fill="var(--k-surface-container-high)" />
  <defs><pattern id="dot-{seed.length}-{w}" x="9" y="9" width="13" height="13" patternUnits="userSpaceOnUse"><circle cx="0" cy="0" r=".9" fill="var(--c-outline-variant)" fill-opacity=".55" /></pattern></defs>
  <rect width={w} height={h} fill="url(#dot-{seed.length}-{w})" />
  <path d={scene.washD} fill="var(--k-primary-container)" fill-opacity=".7" />
  {#each scene.rects as c, i}
    <g class="cd" style:--d={c.depth}>
      <rect x={c.x} y={c.y + 1.5} width={c.w} height={c.h} rx="7" class="sh" />
      <rect x={c.x} y={c.y} width={c.w} height={c.h} rx="7" fill={fills[i % 4]} />
      <rect x={c.x + 7} y={c.y + 7} width={c.w * 0.5} height="4.5" rx="2.25" fill={i === 0 && lecture ? 'var(--k-tertiary)' : 'var(--k-primary)'} fill-opacity=".8" />
      <rect x={c.x + 7} y={c.y + 16} width={c.w * 0.68} height="3.5" rx="1.75" fill="var(--c-outline)" fill-opacity=".35" />
    </g>
  {/each}
  {#if scene.thread}<path d={scene.thread} fill="none" stroke="var(--k-primary)" stroke-opacity=".55" stroke-width="1.6" stroke-linecap="round" />{/if}
</svg>

<style>
  .th { display: block; width: 100%; height: 100%; }
  .cd { transition: translate .4s var(--ease-emphasized); }
  .sh { fill: rgb(0 0 0 / .1); filter: blur(2px); transition: translate .4s var(--ease-emphasized), fill .4s; }
  :global(.lift:hover) .cd { translate: 0 calc(var(--d) * -4px); }
  :global(.lift:hover) .sh { translate: 0 calc(var(--d) * 5px); fill: rgb(0 0 0 / .18); }
</style>
