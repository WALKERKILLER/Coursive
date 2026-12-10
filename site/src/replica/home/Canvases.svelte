<script lang="ts">
  // The 最近画布 tile (CanvasGrid in app/lib/features/home/canvas_start.dart): a new-canvas
  // card, then each recent canvas as its miniature in its own palette — paper-like cards
  // on taller tiles, compact rows on a strip.
  import Icon from '../../components/Icon.svelte';
  import Frame from './Frame.svelte';
  import DeskThumb from './DeskThumb.svelte';
  import { shapeD } from '../shapes';
  import { use } from '../state.svelte';
  import { strip, type Form } from '../dash';

  let { form, h }: { form: Form; h: number } = $props();
  const r = use();
  const t = r.text;
  const dense = $derived(strip(form));
  const pad = $derived(dense ? [8, 0, 12, 12] : [12, 0, 12, 16]);
  // The row's height: the tile less its padding and header.
  const rowH = $derived(h - pad[0] - pad[2] - (dense ? 32 : 44));
  const cw = $derived(dense ? 228 : Math.min(232, Math.max(176, rowH * 1.08)));
  const first = $derived(dense ? 176 : cw);
  const blob = shapeD('softBurst', 0, 0, 220, 220, 0.4);
  const cookie = shapeD('cookie9', 0, 0, 52, 52);

  function ago(hours: number) {
    if (hours <= 0) return t.home.justNow;
    return hours < 24 ? r.fmt(t.dash.ago.h, { n: hours }) : r.fmt(t.dash.ago.d, { n: Math.floor(hours / 24) });
  }
  const open = (lecture?: boolean) => (lecture ? r.seek(627) : r.push({ page: 'canvas' }));
</script>

{#snippet upload()}
  <button class="ib st" class:sm={dense} title={t.dash.import} aria-label={t.dash.import}><Icon name="uploadFile" size={dense ? 20 : 24} /></button>
{/snippet}

<Frame icon="gridView" title={t.home.canvases} {dense} {pad} action={upload}>
  <div class="row" style:height="{rowH}px">
    <button class="new st" class:dense style:width="{first}px" onclick={() => open()}>
      <svg class="nb" viewBox="0 0 220 220" aria-hidden="true"><path d={blob} /></svg>
      <span class="plus"><svg viewBox="0 0 52 52" aria-hidden="true"><path d={cookie} /></svg><Icon name="add" size={dense ? 22 : 26} /></span>
      <span class="nt"><span class="ti-s">{t.home.newCanvas}</span>{#if !dense}<span class="bo-s">{t.home.newCanvasHint}</span>{/if}</span>
    </button>
    {#each t.demo.desk as c, i}
      {@const meta = `${c.course ? r.course(c.course)[0] : r.fmt(t.home.cards, { n: c.cards })} · ${ago(c.ago)}`}
      <button class="cv lift k-{c.course ?? 'free'}" class:dense style:width="{cw}px" onclick={() => open(c.lecture)}>
        {#if dense}
          <span class="sq"><DeskThumb w={rowH - 16} h={rowH - 16} cards={c.cards} seed={c.title} lecture={c.lecture} /></span>
          <span class="mt"><span class="ti-s nm ell">{#if c.pinned}<Icon name="pushPin" size={14} />{/if}{c.title}</span><span class="bo-s ell" class:dr={c.drafts} class:var={!c.drafts}>{c.drafts ? r.fmt(t.dash.drafts, { n: c.drafts }) : meta}</span></span>
        {:else}
          <span class="pv">
            <DeskThumb w={cw} h={Math.max(40, rowH - 58)} cards={c.cards} seed={c.title} lecture={c.lecture} />
            {#if c.pinned}<span class="pill tl pin"><Icon name="pushPin" size={13} /></span>{/if}
            {#if c.lecture}<span class="pill bl lec la-s"><Icon name="play" size={14} />{t.dash.lectureBadge}</span>{/if}
            {#if c.drafts}<span class="pill br drf la-s">{r.fmt(t.dash.drafts, { n: c.drafts })}</span>{/if}
            <span class="more"><Icon name="moreHoriz" size={18} /></span>
          </span>
          <span class="mt pad"><span class="ti-s nm ell">{c.title}</span><span class="bo-s var ell"><i class="dot"></i>{meta}</span></span>
        {/if}
      </button>
    {/each}
  </div>
</Frame>

<style>
  .ib.sm { width: 32px; height: 32px; }
  .row { display: flex; gap: 12px; overflow-x: auto; scrollbar-width: none; padding: 2px 16px 2px 0; margin-top: -2px; }
  .new, .cv { flex: none; height: 100%; text-align: left; }
  .new { position: relative; overflow: hidden; border-radius: 20px; background: var(--c-primary); color: var(--c-on-primary); display: flex; flex-direction: column; justify-content: flex-end; padding: 16px; transition: scale .15s var(--ease-emphasized); }
  .new:active { scale: .97; }
  .new.dense { border-radius: 16px; flex-direction: row; align-items: center; justify-content: flex-start; gap: 12px; padding: 8px 12px; }
  .nb { position: absolute; right: -60px; top: -60px; width: 170px; height: 170px; fill: var(--c-on-primary); opacity: .12; transition: rotate .6s var(--ease-emphasized); }
  .new:hover .nb { rotate: 30deg; }
  .plus { position: absolute; left: 16px; top: 16px; width: 52px; height: 52px; display: grid; place-items: center; color: var(--c-primary); }
  .dense .plus { position: relative; left: 0; top: 0; width: 40px; height: 40px; }
  .plus svg { position: absolute; inset: 0; width: 100%; height: 100%; fill: var(--c-on-primary); transition: rotate .6s var(--ease-emphasized); }
  .new:hover .plus svg { rotate: 40deg; }
  .plus :global(.icon) { position: relative; }
  .nt { position: relative; display: flex; flex-direction: column; }
  .nt .bo-s { opacity: .8; }
  .cv { position: relative; border-radius: 20px; overflow: hidden; display: flex; flex-direction: column; background: color-mix(in srgb, var(--c-surface-lowest) 50%, var(--k-surface-container-low)); transition: translate .4s var(--ease-emphasized), box-shadow .4s var(--ease-emphasized); }
  .cv:hover { translate: 0 -3px; box-shadow: 0 4px 10px rgb(0 0 0 / .14); }
  .cv.dense { border-radius: 16px; flex-direction: row; align-items: center; gap: 12px; padding: 8px; }
  .sq { flex: none; aspect-ratio: 1; height: 100%; border-radius: 12px; overflow: hidden; }
  .pv { position: relative; flex: 1; min-height: 0; overflow: hidden; }
  .mt { display: flex; flex-direction: column; min-width: 0; flex: 1; }
  .mt.pad { flex: none; padding: 8px 12px 12px; gap: 3px; }
  .nm { font-weight: 600; transition: color .4s; display: flex; align-items: center; gap: 3px; }
  .nm :global(.icon) { color: var(--k-primary); }
  .cv:hover .nm { color: var(--k-primary); }
  .dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; background: var(--k-primary); margin-right: 6px; vertical-align: 0; }
  .dr { color: var(--k-tertiary); }
  .pill { position: absolute; display: inline-flex; align-items: center; gap: 2px; padding: 3px 8px; border-radius: 999px; }
  .tl { top: 8px; left: 8px; } .bl { left: 8px; bottom: 8px; } .br { right: 8px; bottom: 8px; }
  .pin { background: var(--k-primary); color: var(--k-on-primary); padding: 4px 6px; }
  .lec { background: var(--k-tertiary-container); color: var(--k-on-tertiary-container); }
  .drf { background: var(--k-tertiary); color: var(--c-on-tertiary, #fff); font-weight: 600; }
  .more { position: absolute; top: 4px; right: 4px; width: 28px; height: 28px; border-radius: 50%; display: grid; place-items: center; background: color-mix(in srgb, var(--c-surface-lowest) 92%, transparent); color: var(--c-on-surface-variant); opacity: 0; transition: opacity .3s; }
  .cv:hover .more { opacity: 1; }
</style>
