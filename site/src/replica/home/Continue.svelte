<script lang="ts">
  // _ContinueTile: the last lecture filling a small square, a row of them on a strip,
  // frames on a large tile, and on a hero the last one large beside the ones before it.
  import Frame from './Frame.svelte';
  import PlayMark from './PlayMark.svelte';
  import CourseArt from '../CourseArt.svelte';
  import { clock, use } from '../state.svelte';
  import { strip, type Form } from '../dash';

  let { form, w, h }: { form: Form; w: number; h: number } = $props();
  const r = use();
  const t = r.text;
  const items = $derived(t.demo.recent.map((l) => ({ ...l, title: l.t ? r.fmt(t.demo.lecture, { n: l.n, t: l.t }) : r.lecture(l.n), course: r.course(l.c)[0], p: l.pos / l.dur })));
  const play = (l: (typeof items)[number]) => (l.c === 'cv' ? r.seek(l.n === 5 ? l.pos : 600) : r.push({ page: 'course', course: l.c }));
  const dense = $derived(strip(form));
  const pad = $derived(dense ? [8, 0, 12, 12] : [12, form === 'hero' ? 16 : 0, 16, 16]);
  const bodyH = $derived(h - pad[0] - pad[2] - (dense ? 32 : 44));
  const rest = $derived(items.slice(1, 1 + Math.floor((bodyH + 8) / 76)));
</script>

{#snippet row(l: (typeof items)[number])}
  <button class="rw st k-{l.c}" onclick={() => play(l)}>
    <span class="rt"><CourseArt id={l.c} w={160} h={100} layout={3} /><span class="c"><PlayMark size={26} /></span></span>
    <span class="mt"><span class="ti-s ell">{l.title}</span><span class="la-s var ell">{l.course}</span><span class="bar"><i style:width="{l.p * 100}%"></i></span></span>
  </button>
{/snippet}
{#snippet card(l: (typeof items)[number], large = false)}
  <button class="cd k-{l.c}" class:large onclick={() => play(l)}>
    <span class="art"><CourseArt id={l.c} w={large ? 420 : 232} h={large ? 240 : 140} layout={3} /><span class="shade"></span>
      <span class="pl"><PlayMark size={large ? 48 : 36} />{#if large}<span class="ti-s">{t.dash.resume}</span>{/if}</span>
      <span class="tm la-s num">{clock(l.pos)} / {clock(l.dur)}</span></span>
    <span class="bar sq"><i style:width="{l.p * 100}%"></i></span>
    <span class="mt pad"><span class="{large ? 'ti-m' : 'ti-s'} ell">{l.title}</span><span class="la-m var ell">{l.course}</span></span>
  </button>
{/snippet}

{#if form === 'small'}
  {@const l = items[0]}
  <button class="gl k-{l.c}" onclick={() => play(l)}>
    <span class="art z"><CourseArt id={l.c} w={Math.max(w, 140)} h={Math.max(h, 128)} layout={3} /></span>
    <span class="dark"></span>
    <span class="pm"><PlayMark size={40} /></span>
    <span class="ft"><span class="ti-s ell">{l.title}</span><span class="bar light"><i style:width="{l.p * 100}%"></i></span></span>
  </button>
{:else}
  <Frame icon="playCircle" title={t.home.continue} {dense} {pad}>
    {#if form === 'hero'}
      <div class="hero">
        <div class="lead">{@render card(items[0], true)}</div>
        {#if rest.length}<div class="side">{#each rest as l}<div class="r68">{@render row(l)}</div>{/each}</div>{/if}
      </div>
    {:else}
      <div class="list" style:gap="{dense ? 8 : 12}px">
        {#each items as l}<div class="it" style:width="{dense ? 272 : 232}px">{#if dense}{@render row(l)}{:else}{@render card(l)}{/if}</div>{/each}
      </div>
    {/if}
  </Frame>
{/if}

<style>
  .gl { position: absolute; inset: 0; border-radius: 28px; overflow: hidden; text-align: left; color: #fff; }
  .art { position: relative; display: block; overflow: hidden; }
  .art :global(svg) { display: block; width: 100%; height: 100%; }
  .z { position: absolute; inset: 0; transition: scale .4s var(--ease-emphasized); }
  .gl:hover .z { scale: 1.06; }
  .dark { position: absolute; inset: 0; background: linear-gradient(rgb(0 0 0 / .07), rgb(0 0 0 / .87)); }
  .pm { position: absolute; left: 12px; top: 12px; transition: scale .2s var(--ease-emphasized); }
  .gl:hover .pm { scale: 1.12; }
  .ft { position: absolute; left: 12px; right: 12px; bottom: 12px; display: flex; flex-direction: column; gap: 4px; }
  .ft .ti-s { font-weight: 600; }
  .bar { position: relative; display: block; height: 3px; border-radius: 2px; background: var(--k-primary-container); overflow: hidden; }
  .bar i { position: absolute; inset: 0 auto 0 0; background: var(--k-primary); border-radius: inherit; }
  .bar.light { height: 4px; background: rgb(255 255 255 / .24); }
  .bar.light i { background: var(--k-primary-container); }
  .bar.sq { border-radius: 0; flex: none; }
  .list { display: flex; height: 100%; overflow-x: auto; scrollbar-width: none; padding-right: 16px; }
  .it { flex: none; height: 100%; }
  .rw { display: flex; align-items: center; gap: 8px; width: 100%; height: 100%; padding: 6px; border-radius: 16px; background: var(--c-surface-high); text-align: left; }
  .rt { position: relative; height: 100%; aspect-ratio: 16 / 10; border-radius: 12px; overflow: hidden; flex: none; }
  .rt :global(svg.art) { width: 100%; height: 100%; }
  .rt .c { position: absolute; inset: 0; display: grid; place-items: center; }
  .mt { display: flex; flex-direction: column; min-width: 0; flex: 1; gap: 1px; }
  .rw .bar { margin-top: 4px; }
  .mt.pad { flex: none; padding: 8px 12px; }
  .cd { display: flex; flex-direction: column; width: 100%; height: 100%; border-radius: 16px; overflow: hidden; background: var(--c-surface-high); text-align: left; }
  .cd.large { border-radius: 28px; }
  .cd .art { flex: 1; min-height: 0; }
  .cd .art :global(svg) { transition: scale .4s var(--ease-emphasized); }
  .cd:hover .art :global(svg) { scale: 1.05; }
  .shade { position: absolute; inset: 0; background: linear-gradient(transparent 50%, rgb(0 0 0 / .54)); }
  .pl { position: absolute; left: 8px; bottom: 8px; display: flex; align-items: center; gap: 8px; color: #fff; transition: scale .2s var(--ease-emphasized); transform-origin: left center; }
  .large .pl { left: 12px; bottom: 12px; }
  .cd:hover .pl { scale: 1.12; }
  .tm { position: absolute; right: 8px; bottom: 8px; color: #fff; }
  .large .tm { bottom: 12px; }
  .hero { display: flex; gap: 12px; height: 100%; }
  .lead { flex: 3; min-width: 0; }
  .side { flex: 2; min-width: 0; display: flex; flex-direction: column; gap: 8px; }
  .r68 { height: 68px; flex: none; }
</style>
