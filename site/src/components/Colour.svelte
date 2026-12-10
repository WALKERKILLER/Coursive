<script lang="ts">
  // Accent and appearance pickers that restyle the whole page, beside a phone-sized replica.
  import { onMount } from 'svelte';
  import Icon from './Icon.svelte';
  import Device from './Device.svelte';
  import Replica from '../replica/Replica.svelte';
  import type { ReplicaText } from '../replica/content';
  import type { Plugin } from '../data/plugins';
  import { SEEDS, type SeedId } from '../theme/seeds';
  import { getMode, getSeed, onTheme, originOf, setMode, setSeed, type Mode } from '../scripts/theme';
  import type { IconName } from '../icons';

  let { names, modes, text, locale, label, plugins }: { names: string[]; modes: Record<Mode, string>; text: ReplicaText; locale: string; label: string; plugins: Plugin[] } = $props();
  let seed = $state<SeedId>('azure');
  let mode = $state<Mode>('system');
  const modeIcon: Record<Mode, IconName> = { system: 'brightnessAuto', light: 'lightMode', dark: 'darkMode' };
  let near = $state(false);
  let phone: HTMLElement;
  onMount(() => {
    // The phone replica mounts as it approaches, keeping the page's HTML light.
    const io = new IntersectionObserver(([e]) => e.isIntersecting && ((near = true), io.disconnect()), { rootMargin: '800px' });
    io.observe(phone);
    seed = getSeed();
    mode = getMode();
    const off = onTheme((s) => { seed = s.seed; mode = s.mode; });
    return () => { off(); io.disconnect(); };
  });
</script>

<div class="colour">
  <div class="controls">
    <div class="swatches" role="radiogroup" aria-label={label}>
      {#each SEEDS as s, i}
        <button role="radio" aria-checked={seed === s.id} class:on={seed === s.id} onclick={(e) => setSeed(s.id, originOf(e.currentTarget))}>
          <span class="sw" style:--seed={s.hex}>{#if seed === s.id}<Icon name="check" size={20} />{/if}</span>
          <span class="nm">{names[i]}</span>
        </button>
      {/each}
    </div>
    <div class="modes" role="radiogroup" aria-label={modes.system}>
      {#each Object.keys(modes) as m}
        <button role="radio" aria-checked={mode === m} class:on={mode === m} onclick={(e) => setMode(m as Mode, originOf(e.currentTarget))}><Icon name={modeIcon[m as Mode]} size={20} />{modes[m as Mode]}</button>
      {/each}
    </div>
  </div>
  <div class="phone" bind:this={phone}><Device width="360px">{#if near}<Replica {text} {locale} {label} {plugins} />{/if}</Device></div>
</div>

<style>
  .colour { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: clamp(32px, 6vw, 96px); align-items: center; }
  .swatches { display: grid; grid-template-columns: repeat(4, minmax(0, 88px)); gap: 12px 8px; }
  .swatches button { background: none; border: 0; padding: 8px 0; border-radius: 20px; display: grid; justify-items: center; gap: 8px; color: var(--c-on-surface-variant); font: inherit; font-size: 14px; cursor: pointer; }
  .swatches button:hover { color: var(--c-on-surface); }
  .swatches button.on { color: var(--c-on-surface); font-weight: 600; }
  .sw { width: 56px; height: 56px; border-radius: 50%; background: var(--seed); display: grid; place-items: center; color: #fff; transition: border-radius .4s var(--ease-emphasized), scale .2s var(--ease-emphasized); box-shadow: inset 0 0 0 1px rgb(0 0 0 / .08); }
  button:hover .sw { scale: 1.06; }
  button:active .sw { scale: .94; }
  .on .sw { border-radius: 18px; }
  .modes { display: inline-flex; margin-top: 28px; padding: 4px; border-radius: 999px; background: var(--c-surface-high); }
  .modes button { display: inline-flex; align-items: center; gap: 8px; height: 44px; padding: 0 18px; border: 0; border-radius: 999px; background: none; color: var(--c-on-surface-variant); font: inherit; font-size: 15px; font-weight: 500; cursor: pointer; transition: background-color .3s var(--ease-emphasized), color .3s; }
  .modes button.on { background: var(--c-surface-lowest); color: var(--c-on-surface); box-shadow: 0 1px 3px rgb(0 0 0 / .12); }
  .phone { width: 360px; }
  @media (max-width: 900px) {
    .colour { grid-template-columns: 1fr; justify-items: center; }
    .controls { justify-self: stretch; }
    .swatches { grid-template-columns: repeat(4, minmax(0, 1fr)); }
    .phone { width: min(100%, 340px); }
  }
  @media (max-width: 420px) { .modes button { padding: 0 12px; } }
</style>
