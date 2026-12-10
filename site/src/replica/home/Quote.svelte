<script lang="ts">
  // _QuoteTile: a line beside an organic quote mark; tapped, the mark morphs toward a
  // burst while the next line arrives. Tall and large tiles set it large under the mark.
  import { fly } from 'svelte/transition';
  import Icon from '../../components/Icon.svelte';
  import { morph, shapeD } from '../shapes';
  import { use } from '../state.svelte';
  import { cubicBezier } from '../motion';
  import type { Form } from '../dash';

  let { form }: { form: Form } = $props();
  const r = use();
  const t = r.text;
  const all = $derived([[t.quote.text, t.quote.by], ...t.demo.quotes]);
  let i = $state(0);
  let hover = $state(0);
  let spin = $state(0);
  let busy = $state(false);
  const column = $derived(form === 'tall' || form === 'large');
  const m = $derived(column ? 56 : 48);
  const mark = $derived(shapeD(morph('cookie6', 'softBurst', Math.max(hover * 0.35, Math.sin(spin * Math.PI))), 0, 0, m, m, ((spin + hover * 0.04) * Math.PI * 2) / 3));
  const burst = shapeD('softBurst', 0, 0, 180, 180, 0.05);
  const ease = cubicBezier(0.2, 0, 0, 1);

  function animate(to: number, ms: number, set: (v: number) => void, from: number) {
    const t0 = performance.now();
    return new Promise<void>((done) => {
      const step = (now: number) => {
        const k = Math.min(1, (now - t0) / ms);
        set(from + (to - from) * ease(k));
        k < 1 ? requestAnimationFrame(step) : done();
      };
      requestAnimationFrame(step);
    });
  }
  async function next() {
    if (busy) return;
    busy = true;
    const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (!reduce) await animate(1, 1100, (v) => (spin = v), 0);
    spin = 0;
    i = (i + 1) % all.length;
    busy = false;
  }
  const hov = (v: number) => animate(v, 400, (x) => (hover = x), hover);
</script>

<div class="qt" class:column>
  {#if column}<svg class="bg" viewBox="0 0 180 180" aria-hidden="true"><path d={burst} /></svg>{/if}
  <button class="mk" class:on={busy || hover > 0.5} style:width="{m}px" style:height="{m}px" title={t.dash.nextQuote} aria-label={t.dash.nextQuote}
    onpointerenter={() => hov(1)} onpointerleave={() => hov(0)} onclick={next}>
    <svg viewBox="0 0 {m} {m}" aria-hidden="true"><path d={mark} /></svg><Icon name="formatQuote" size={m / 2} />
  </button>
  <div class="tx">
    {#key i}
      <div class="ln" in:fly={{ y: 10, duration: 400, easing: ease }} out:fly={{ y: -6, duration: 200 }}>
        <p class="q {column ? (form === 'large' ? 'hl-s' : 'ti-l') : 'ti-m'}" style:-webkit-line-clamp={column ? 6 : 3}>{all[i][0]}</p>
        <p class="bo-s var ell">{all[i][1]}</p>
      </div>
    {/key}
  </div>
</div>

<style>
  .qt { position: absolute; inset: 0; border-radius: 28px; overflow: hidden; background: var(--c-surface-low); display: flex; align-items: center; gap: 16px; padding: 12px 16px; }
  .qt.column { flex-direction: column; align-items: stretch; gap: 12px; padding: 16px; }
  .bg { position: absolute; right: -48px; bottom: -56px; width: 180px; height: 180px; fill: var(--c-tertiary); opacity: .07; pointer-events: none; }
  .mk { position: relative; display: grid; place-items: center; flex: none; color: var(--c-on-tertiary-container); transition: scale .2s var(--ease-emphasized), color .3s; }
  .column .mk { align-self: flex-start; }
  .mk svg { position: absolute; inset: 0; width: 100%; height: 100%; fill: var(--c-tertiary-container); transition: fill .3s; }
  .mk.on { color: var(--c-on-tertiary); }
  .mk.on svg { fill: var(--c-tertiary); }
  .mk:hover { scale: 1.08; }
  .mk :global(.icon) { position: relative; }
  .tx { position: relative; flex: 1; min-width: 0; display: grid; }
  .column .tx { align-items: end; min-height: 0; }
  .ln { grid-area: 1 / 1; display: flex; flex-direction: column; gap: 4px; min-width: 0; }
  .q { font-weight: 400; display: -webkit-box; -webkit-box-orient: vertical; overflow: hidden; line-height: 1.45; }
  .column .q { line-height: 1.35; }
</style>
