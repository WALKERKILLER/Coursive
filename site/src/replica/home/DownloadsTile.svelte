<script lang="ts">
  // _DownloadsTile: a count inside a progress ring on the smallest tile, the jobs
  // themselves on larger ones; tinted while something is downloading.
  import Icon from '../../components/Icon.svelte';
  import Frame from './Frame.svelte';
  import Link from './Link.svelte';
  import { use } from '../state.svelte';
  import { strip, type Form } from '../dash';

  let { form }: { form: Form } = $props();
  const r = use();
  const t = r.text;
  const ring = 2 * Math.PI * 23.5;
</script>

{#snippet all()}<Link label={t.dash.all} onclick={() => r.go('downloads')} />{/snippet}

{#if form === 'small'}
  <button class="sm" onclick={() => r.go('downloads')}>
    <span class="rg">
      <svg viewBox="0 0 52 52" aria-hidden="true"><circle cx="26" cy="26" r="23.5" class="tr" /><circle cx="26" cy="26" r="23.5" class="pr" style:stroke-dasharray="{ring * r.dl} {ring}" /></svg>
      <Icon name="downloading" />
    </span>
    <span class="tx"><span class="v num">1</span><span class="la-m ell">{t.dash.dlActive}</span></span>
  </button>
{:else}
  <Frame icon="download" title={t.dash.modules.downloads[0]} dense={strip(form)} bg="var(--c-secondary-container)" action={all}>
    <div class="job">
      <Icon name="movie" size={20} />
      <span class="mt"><span class="ti-s ell">{t.downloads.items[0]}</span><span class="bar"><i style:width="{r.dl * 100}%"></i></span></span>
      <span class="la-s num">{Math.round(r.dl * 100)}%</span>
    </div>
  </Frame>
{/if}

<style>
  .sm { position: absolute; inset: 0; border-radius: 28px; padding: 16px; display: flex; align-items: center; gap: 12px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); text-align: left; }
  .rg { position: relative; width: 52px; height: 52px; display: grid; place-items: center; flex: none; }
  .rg svg { position: absolute; inset: 0; rotate: -90deg; }
  .rg circle { fill: none; stroke-width: 5; stroke-linecap: round; }
  .tr { stroke: color-mix(in srgb, var(--c-surface) 50%, transparent); }
  .pr { stroke: var(--c-primary); transition: stroke-dasharray .6s var(--ease-emphasized); }
  .tx { display: flex; flex-direction: column; min-width: 0; }
  .v { font-size: 28px; line-height: 36px; }
  .job { display: flex; align-items: center; gap: 12px; height: 52px; color: var(--c-on-secondary-container); }
  .mt { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 4px; }
  .bar { position: relative; height: 4px; border-radius: 4px; background: color-mix(in srgb, var(--c-surface) 50%, transparent); overflow: hidden; }
  .bar i { position: absolute; inset: 0 auto 0 0; background: var(--c-primary); border-radius: inherit; transition: width .3s linear; }
</style>
