<script lang="ts">
  // _UpNextTile: the next item on a small square, a row of them on a strip, a list on
  // taller tiles. Each date is a leaf in its kind's colours.
  import Frame from './Frame.svelte';
  import Link from './Link.svelte';
  import Pill from './Pill.svelte';
  import { use } from '../state.svelte';
  import { daysBetween, plan, type Item } from '../schedule';
  import { strip, type Form } from '../dash';

  let { form, w, h }: { form: Form; w: number; h: number } = $props();
  const r = use();
  const t = r.text;
  const items = $derived(plan(r));
  const dense = $derived(strip(form));
  const left = (it: Item) => r.fmt(t.home.daysLeft, { n: daysBetween(r.now, it.due) });
  const detail = (it: Item) => `${left(it)} · ${r.course(it.course)[0]}`;
  const open = (it: Item) => (it.at ? r.seek(it.at) : r.go('schedule'));
  const n = $derived(dense ? Math.max(1, Math.floor((w - 24 + 8) / (176 + 8))) : Math.max(1, Math.floor((h - 28 - 44) / 56)));
</script>

{#snippet leaf(it: Item, size: number)}
  <span class="leaf {it.kind}" style:width="{size}px"><span class="m">{r.date(it.due, t.monthShort)}</span><span class="d num" style:font-size="{size * 0.46}px">{it.due.getDate()}</span><span class="w">{t.weekdays[it.due.getDay()]}</span></span>
{/snippet}
{#snippet sched()}<Link label={t.dash.schedule} onclick={() => r.go('schedule')} />{/snippet}

{#if form === 'small'}
  {@const it = items[0]}
  <button class="sm {it.kind}" onclick={() => open(it)}>
    <span class="top">{@render leaf(it, 44)}<span class="sp"></span>{#if items.length > 1}<Pill text="+{items.length - 1}" bg="var(--kc)" fg="var(--kon)" />{/if}</span>
    <span class="sp"></span>
    <span class="ti-s ell">{it.title}</span><span class="la-m ell acc">{left(it)}</span>
  </button>
{:else}
  <Frame icon="eventNote" title={t.home.upNext} {dense} action={sched}>
    {#if dense}
      <div class="strip">
        {#each items.slice(0, n) as it}
          <button class="chip st" onclick={() => open(it)}>{@render leaf(it, 40)}<span class="mt"><span class="ti-s ell">{it.title}</span><span class="bo-s var ell">{detail(it)}</span></span></button>
        {/each}
        {#each Array(Math.max(0, n - items.length)) as _}<span class="chip ghost"></span>{/each}
      </div>
    {:else}
      <ul>
        {#each items.slice(0, n) as it}
          <li><button class="it st" onclick={() => open(it)}>{@render leaf(it, 40)}<span class="mt"><span class="ti-s ell">{it.title}</span><span class="bo-s var ell">{detail(it)}</span></span></button></li>
        {/each}
      </ul>
    {/if}
  </Frame>
{/if}

<style>
  .review { --kc: var(--c-secondary-container); --kon: var(--c-on-secondary-container); --acc: var(--c-secondary); }
  .deadline { --kc: var(--c-error-container); --kon: var(--c-on-error-container); --acc: var(--c-error); }
  .exam { --kc: var(--c-tertiary-container); --kon: var(--c-on-tertiary-container); --acc: var(--c-tertiary); }
  .sm { position: absolute; inset: 0; border-radius: 28px; padding: 12px; text-align: left; display: flex; flex-direction: column; background: color-mix(in srgb, var(--kc) 40%, var(--c-surface-low)); }
  .top { display: flex; align-items: flex-start; }
  .sp { flex: 1; }
  .acc { color: var(--acc); }
  .leaf { flex: none; border-radius: 8px; overflow: hidden; background: var(--c-surface-highest); display: flex; flex-direction: column; align-items: center; line-height: 1; padding-bottom: 3px; }
  .leaf .m { width: 100%; text-align: center; font-size: 10px; padding: 2px 0; background: var(--kc); color: var(--kon); }
  .leaf.deadline .m { background: var(--c-error); color: var(--c-on-error, #fff); }
  .leaf .d { font-weight: 500; padding-top: 3px; }
  .leaf .w { font-size: 10px; color: var(--c-on-surface-variant); padding-top: 2px; }
  .mt { display: flex; flex-direction: column; min-width: 0; flex: 1; text-align: left; }
  .strip { display: flex; gap: 8px; height: 100%; }
  .chip { flex: 1; min-width: 0; display: flex; align-items: center; gap: 8px; padding: 0 8px; border-radius: 16px; background: var(--c-surface-high); }
  .chip.ghost { background: none; }
  ul { display: flex; flex-direction: column; }
  .it { display: flex; align-items: center; gap: 12px; width: 100%; height: 56px; border-radius: 12px; }
</style>
