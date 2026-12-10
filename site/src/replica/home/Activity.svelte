<script lang="ts">
  // _ActivityTile: this week's time on a small square; on a strip the week beside a
  // heatmap as high as the row; on a large tile the figures over the heatmap; on a hero
  // the figures in a column beside a year of it.
  import Frame from './Frame.svelte';
  import Glance from './Glance.svelte';
  import Link from './Link.svelte';
  import Pill from './Pill.svelte';
  import Heatmap from './Heatmap.svelte';
  import Icon from '../../components/Icon.svelte';
  import { use } from '../state.svelte';
  import type { Form } from '../dash';

  let { form, w }: { form: Form; w: number } = $props();
  const r = use();
  const t = r.text;
  const week = $derived(r.fmt(t.dash.hm, { h: 6, m: 40 }));
  const streak = $derived(r.fmt(t.dash.days, { n: 5 }));
  const longest = $derived(r.fmt(t.dash.days, { n: 12 }));
  const title = $derived(t.dash.modules.activity[0]);
</script>

{#snippet stat(value: string, label: string, large = false)}
  <span class="stat"><span class="num {large ? 'hl-m' : 'ti-l'} ell">{value}</span><span class="la-m var ell">{label}</span></span>
{/snippet}
{#snippet legend()}
  <span class="lg la-s var">{t.dash.less}{#each [0, 1, 2, 3, 4] as l}<i class="l{l}"></i>{/each}{t.dash.more}</span>
{/snippet}
{#snippet stats()}<Link label={t.dash.stats} />{/snippet}
{#snippet fire()}<Pill icon="bolt" text={streak} bg="var(--c-tertiary-container)" fg="var(--c-on-tertiary-container)" />{/snippet}

{#if form === 'small'}
  <Glance icon="fire" shape="sunny" mark="var(--c-tertiary-container)" on="var(--c-on-tertiary-container)" value={week} label={t.dash.thisWeek} corner={fire} />
{:else if form === 'wide' || form === 'banner'}
  <div class="st-row">
    <div class="lc" style:width="{form === 'banner' ? 196 : 124}px">
      <span class="hd"><span class="mk"><Icon name="insights" size={14} /></span><span class="ti-s ell b">{title}</span></span>
      <span class="sp"></span>
      <span class="two">{@render stat(week, t.dash.thisWeek)}{#if form === 'banner'}{@render stat(streak, t.dash.streak)}{/if}</span>
    </div>
    <div class="hmw"><Heatmap /></div>
  </div>
{:else if form === 'hero'}
  <Frame icon="insights" {title} action={stats}>
    <div class="hero">
      <div class="col">
        {@render stat(week, t.dash.thisWeek, true)}
        <span class="two">{@render stat(streak, t.dash.streak)}{@render stat(longest, t.dash.longest)}</span>
        <span class="sp"></span>
        {@render legend()}
      </div>
      <div class="hmw"><Heatmap max={16} /></div>
    </div>
  </Frame>
{:else}
  <Frame icon="insights" {title} action={stats}>
    <div class="lg-col">
      <span class="two end">{@render stat(week, t.dash.thisWeek)}{@render stat(streak, t.dash.streak)}{#if w >= 472}{@render legend()}{/if}</span>
      <div class="hmw"><Heatmap /></div>
    </div>
  </Frame>
{/if}

<style>
  .stat { display: flex; flex-direction: column; min-width: 0; flex: 1; }
  .two { display: flex; gap: 8px; align-items: flex-end; }
  .two.end { align-items: flex-end; }
  .sp { flex: 1; }
  .lg { display: inline-flex; align-items: center; gap: 3px; white-space: nowrap; flex: none; }
  .lg i { width: 12px; height: 12px; border-radius: 3px; }
  .lg i:first-of-type { margin-left: 2px; } .lg i:last-of-type { margin-right: 2px; }
  .l0 { background: var(--c-surface-highest); }
  .l1 { background: color-mix(in srgb, var(--c-primary) 30%, var(--c-surface-highest)); }
  .l2 { background: color-mix(in srgb, var(--c-primary) 52%, var(--c-surface-highest)); }
  .l3 { background: color-mix(in srgb, var(--c-primary) 76%, var(--c-surface-highest)); }
  .l4 { background: var(--c-primary); }
  .hmw { position: relative; flex: 1; min-width: 0; min-height: 0; }
  .st-row { position: absolute; inset: 0; border-radius: 28px; background: var(--c-surface-low); padding: 4px 16px 12px 4px; display: flex; gap: 12px; }
  .st-row .hmw { margin-top: 8px; }
  .lc { flex: none; display: flex; flex-direction: column; padding: 8px 8px 0; border-radius: 16px; }
  .hd { display: flex; align-items: center; gap: 6px; }
  .mk { width: 24px; height: 24px; border-radius: 8px; display: grid; place-items: center; background: var(--c-secondary-container); color: var(--c-on-secondary-container); flex: none; }
  .b { font-weight: 600; }
  .hero { display: flex; gap: 24px; height: 100%; }
  .col { width: 188px; flex: none; display: flex; flex-direction: column; gap: 12px; }
  .lg-col { display: flex; flex-direction: column; gap: 8px; height: 100%; }
</style>
