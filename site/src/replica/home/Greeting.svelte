<script lang="ts">
  // GreetingTile: avatar, date and greeting on a primary-tinted tile with a slow organic
  // shape behind — compact on a small square, a row on a strip (today's line on a wide
  // one), a large headline on a big tile.
  import Icon from '../../components/Icon.svelte';
  import Avatar from '../Avatar.svelte';
  import { PROFILE } from '../profile';
  import { shapeD } from '../shapes';
  import { use } from '../state.svelte';
  import { plan, sameDay } from '../schedule';
  import type { Form } from '../dash';

  let { form, w, h, onCustomize }: { form: Form; w: number; h: number; onCustomize: () => void } = $props();
  const r = use();
  const t = r.text;
  const hr = $derived(r.now.getHours());
  const g = $derived(hr < 5 ? t.greeting.night : hr < 11 ? t.greeting.morning : hr < 13 ? t.dash.noon : hr < 18 ? t.greeting.afternoon : t.greeting.evening);
  const date = $derived(`${r.date(r.now)} · ${t.weekdays[r.now.getDay()]}`);
  const big = $derived(form === 'large' || form === 'hero');
  const today = $derived(plan(r).filter((it) => sameDay(it.due, r.now)).length);
  const size = $derived(big ? w * 0.8 : h * 1.4);
  const drift = $derived(shapeD('cookie12', 0, 0, 100, 100));
</script>

{#snippet greeting(cls: string, named = true)}
  <p class="gr {cls}"><span class:dim={named}>{named ? r.fmt(t.greeting.named, { g }) : g}</span>{#if named}{PROFILE.nickname}{/if}</p>
{/snippet}
{#snippet buttons()}
  <button class="ib st cz" class:sm={form === 'small'} title={t.dash.customize} aria-label={t.dash.customize} onclick={onCustomize}><Icon name="dashboardCustomize" /></button>
{/snippet}
{#snippet todayLine()}
  <button class="tl st la-l" onclick={() => r.go('schedule')}><Icon name={today ? 'eventNote' : 'eventAvailable'} size={16} />{today ? r.fmt(t.dash.todayDue, { n: today }) : t.dash.todayClear}</button>
{/snippet}

<div class="gt">
  <svg class="drift" viewBox="0 0 100 100" aria-hidden="true" style:width="{size}px" style:height="{size}px"
    style:right="{big ? -size * 0.3 : -h * 0.35}px" style:top={big ? null : `${-h * 0.3}px`} style:bottom={big ? `${-size * 0.35}px` : null}><path d={drift} /></svg>
  {#if form === 'small'}
    <div class="body col" style:padding="12px 4px 12px 12px">
      <div class="row top"><Avatar size={40} /><span class="sp"></span>{@render buttons()}</div>
      <span class="sp"></span>
      {@render greeting('ti-m', false)}
      <p class="date la-l ell">{date}</p>
    </div>
  {:else if big}
    <div class="body col" style:padding="16px 8px 16px 24px">
      <div class="row top"><Avatar size={72} /><span class="sp"></span>{@render buttons()}</div>
      <span class="sp"></span>
      <p class="date la-l ell">{date}</p>
      {@render greeting(w > 400 ? 'ds' : 'hl-m')}
      <div class="tlw">{@render todayLine()}</div>
    </div>
  {:else}
    <div class="body row" style:padding="12px 8px 12px 16px" style:gap="{w > 420 ? 16 : 12}px">
      <Avatar size={w > 420 ? 64 : 52} />
      <div class="col txt"><p class="date la-l ell">{date}</p>{@render greeting(w > 420 ? 'hl-m' : 'ti-l')}</div>
      {#if w > 640}{@render todayLine()}{/if}
      {@render buttons()}
    </div>
  {/if}
</div>

<style>
  .gt { position: absolute; inset: 0; border-radius: 28px; overflow: hidden; background: var(--c-primary-container); color: var(--c-on-primary-container); }
  .drift { position: absolute; fill: var(--c-primary); opacity: .1; animation: turn 60s linear infinite; pointer-events: none; }
  @keyframes turn { to { rotate: 1turn; } }
  .body { position: absolute; inset: 0; }
  .row { display: flex; align-items: center; }
  .row.top { align-items: flex-start; }
  .col { display: flex; flex-direction: column; min-width: 0; }
  .txt { flex: 1; justify-content: center; }
  .sp { flex: 1; }
  .date { color: var(--c-primary); letter-spacing: .03em; }
  .gr { overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; margin-top: 2px; }
  .gr .dim { opacity: .72; }
  .ds { font-size: 36px; line-height: 44px; }
  .cz { color: var(--c-on-primary-container); }
  .cz.sm { width: 32px; height: 32px; }
  .tlw { margin-top: 12px; }
  .tl { display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 12px; border-radius: 999px; background: color-mix(in srgb, var(--c-surface) 55%, transparent); color: var(--c-on-primary-container); white-space: nowrap; flex: none; }
  .tl :global(.icon) { color: var(--c-primary); }
  @media (prefers-reduced-motion: reduce) { .drift { animation: none; } }
</style>
