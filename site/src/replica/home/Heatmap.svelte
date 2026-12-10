<script lang="ts">
  // ContributionHeatmap (app/lib/widgets/heatmap.dart): one column per week, Monday on
  // top, as many recent weeks as fit at the cell size the height allows; five steps from
  // the empty surface toward primary, levels from the quartiles of the days shown.
  import { use } from '../state.svelte';

  let { max = 12 }: { max?: number } = $props();
  const r = use();
  const t = r.text;
  const GAP = 3, LABEL = 28, MONTH = 18;
  let w = $state(0), h = $state(0);
  const cell = $derived(Math.floor(Math.min(max, Math.max(5, (h - MONTH - 6 * GAP) / 7))));
  const step = $derived(cell + GAP);
  const weeks = $derived(Math.max(1, Math.min(53, Math.floor((w - LABEL + GAP) / step))));
  const today = $derived(new Date(r.now.getFullYear(), r.now.getMonth(), r.now.getDate()));

  // Demo minutes for a day: steady on weekdays, lighter at weekends, the last days unbroken.
  function minutes(d: Date) {
    const k = Math.round((today.getTime() - d.getTime()) / 864e5);
    let x = (d.getFullYear() * 372 + d.getMonth() * 31 + d.getDate()) * 2654435761;
    x = (x ^ (x >>> 13)) >>> 0;
    const u = (x % 1000) / 1000;
    if (k < 5) return 40 + u * 80;
    const weekend = d.getDay() === 0 || d.getDay() === 6;
    return u < (weekend ? 0.55 : 0.28) ? 0 : Math.round(15 + u * (weekend ? 60 : 140));
  }
  const grid = $derived.by(() => {
    const monday = new Date(today);
    monday.setDate(today.getDate() - ((today.getDay() + 6) % 7) - (weeks - 1) * 7);
    const cols = Array.from({ length: weeks }, (_, c) => Array.from({ length: 7 }, (_, i) => {
      const d = new Date(monday); d.setDate(monday.getDate() + c * 7 + i); return d > today ? null : d;
    }));
    const vals = cols.flat().filter((d): d is Date => !!d).map(minutes).filter((v) => v > 0).sort((a, b) => a - b);
    const q = (p: number) => { if (!vals.length) return 0; const i = (vals.length - 1) * p, lo = Math.floor(i), hi = Math.ceil(i); return vals[lo] + (vals[hi] - vals[lo]) * (i - lo); };
    const th = [q(0.25), q(0.5), q(0.75)];
    const level = (v: number) => (v <= 0 ? 0 : v <= th[0] ? 1 : v <= th[1] ? 2 : v <= th[2] ? 3 : 4);
    const months: [number, number][] = [];
    let last = -3;
    cols.forEach((col, c) => {
      const first = col.find((d) => d?.getDate() === 1) ?? (c === 0 ? col.find((d) => d) : undefined);
      if (first && c - last >= 3 && !(c === 0 && cols.slice(1, 3).some((cc) => cc.some((d) => d?.getDate() === 1)))) { months.push([c, first.getMonth()]); last = c; }
    });
    return { cols, level, months };
  });
  const width = $derived(LABEL + weeks * step - GAP);
  const fmtMonth = (m: number) => r.fmt(t.dash.month, { m: m + 1, M: new Date(2000, m, 1).toLocaleDateString('en', { month: 'short' }) });
</script>

<div class="hm" bind:clientWidth={w} bind:clientHeight={h}>
  {#if w && h}
    <svg width={width} height={MONTH + 7 * step - GAP} aria-hidden="true">
      {#each [0, 2, 4] as row, i}<text x="0" y={MONTH + row * step + cell / 2} dominant-baseline="central">{t.dash.heatRows[i]}</text>{/each}
      {#each grid.months as [c, m]}<text x={LABEL + c * step} y="9" dominant-baseline="central">{fmtMonth(m)}</text>{/each}
      {#each grid.cols as col, c}
        {#each col as d, i}
          {#if d}
            <rect x={LABEL + c * step} y={MONTH + i * step} width={cell} height={cell} rx={Math.min(3, cell / 4)} class="l{grid.level(minutes(d))}" class:today={d.getTime() === today.getTime()} />
          {/if}
        {/each}
      {/each}
    </svg>
  {/if}
</div>

<style>
  .hm { position: absolute; inset: 0; display: flex; justify-content: flex-end; align-items: flex-start; overflow: hidden; }
  svg { flex: none; }
  text { font-size: 11px; font-weight: 500; fill: var(--c-on-surface-variant); }
  .l0 { fill: var(--c-surface-highest); }
  .l1 { fill: color-mix(in srgb, var(--c-primary) 30%, var(--c-surface-highest)); }
  .l2 { fill: color-mix(in srgb, var(--c-primary) 52%, var(--c-surface-highest)); }
  .l3 { fill: color-mix(in srgb, var(--c-primary) 76%, var(--c-surface-highest)); }
  .l4 { fill: var(--c-primary); }
  .today { stroke: var(--c-outline); stroke-width: 1.5; paint-order: stroke; }
</style>
