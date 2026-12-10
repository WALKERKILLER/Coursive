<script lang="ts">
  // A guided tour above a live replica, after Meiro's screen list (design reference only):
  // steps advance on their own while in view, and stop for good once you take over.
  // The replica is the full desktop app, scaled to the page; phones get the phone layout.
  import { onMount } from 'svelte';
  import { fade } from 'svelte/transition';
  import Device from './Device.svelte';
  import Replica from '../replica/Replica.svelte';
  import type { ReplicaText } from '../replica/content';
  import type { Plugin } from '../data/plugins';

  interface Step { page: string; title: string; body: string }
  let { steps, text, locale, label, plugins }: { steps: Step[]; text: ReplicaText; locale: string; label: string; plugins: Plugin[] } = $props();
  const STEP = 9000;
  let i = $state(0);
  let playing = $state(false);
  let held = $state(false);
  let near = $state(false);
  let root: HTMLElement;
  let list: HTMLElement;
  let timer: ReturnType<typeof setTimeout>;

  const schedule = () => {
    clearTimeout(timer);
    if (playing && !held) timer = setTimeout(() => { i = (i + 1) % steps.length; schedule(); }, STEP);
  };
  function pick(n: number) { i = n; held = true; clearTimeout(timer); }
  // When the tabs scroll sideways, keep the current one in view.
  $effect(() => {
    const el = list?.children[i] as HTMLElement | undefined;
    if (el && list.scrollWidth > list.clientWidth) list.scrollTo({ left: el.offsetLeft - list.offsetLeft - 16, behavior: 'smooth' });
  });
  onMount(() => {
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) held = true;
    const io = new IntersectionObserver(([e]) => { playing = e.isIntersecting; schedule(); }, { threshold: 0.3 });
    // The replica mounts as the tour approaches, keeping the page's HTML light.
    const pre = new IntersectionObserver(([e]) => e.isIntersecting && ((near = true), pre.disconnect()), { rootMargin: '800px' });
    io.observe(root);
    pre.observe(root);
    return () => { io.disconnect(); pre.disconnect(); clearTimeout(timer); };
  });
</script>

<div class="tour" bind:this={root}>
  <div class="bar">
    <ol class="steps" bind:this={list}>
      {#each steps as s, n}
        <li>
          <button class:on={n === i} aria-pressed={n === i} onclick={() => pick(n)}>
            {#if n === i}{#key i}<i class="fill" class:run={playing && !held} aria-hidden="true"></i>{/key}{/if}
            <span>{s.title}</span>
          </button>
        </li>
      {/each}
    </ol>
    <div class="now" aria-live="polite">
      {#key i}<p in:fade={{ duration: 260, delay: 80 }} out:fade={{ duration: 120 }}>{steps[i].body}</p>{/key}
    </div>
  </div>
  <div class="frame" onpointerdown={() => { held = true; clearTimeout(timer); }}>
    <Device>{#if near}<Replica {text} {locale} {label} {plugins} show={steps[i].page} start="lecture" />{/if}</Device>
  </div>
</div>

<style>
  .bar { display: grid; gap: 20px; margin-bottom: clamp(24px, 3vw, 36px); }
  .steps { list-style: none; margin: 0; padding: 4px; display: flex; gap: 4px; border-radius: 999px; background: var(--c-surface-container); width: fit-content; max-width: 100%; overflow-x: auto; scrollbar-width: none; }
  .steps button { position: relative; overflow: hidden; height: 44px; padding: 0 18px; border: 0; border-radius: 999px; background: none; color: var(--c-on-surface-variant); font: inherit; font-size: 15px; font-weight: 500; white-space: nowrap; cursor: pointer; transition: background-color .3s var(--ease-emphasized), color .3s var(--ease-emphasized); }
  .steps button:hover { color: var(--c-on-surface); }
  .steps button.on { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .steps span { position: relative; }
  /* The current tab fills from the left while the tour plays. */
  .fill { position: absolute; inset: 0; background: rgba(var(--mdui-color-primary), .14); transform-origin: left; scale: 0 1; }
  .fill.run { animation: fill 9s linear forwards; }
  @keyframes fill { to { scale: 1 1; } }
  .now { display: grid; min-height: 3.2em; }
  .now p { grid-area: 1 / 1; font-size: 17px; line-height: 1.6; color: var(--c-on-surface-variant); max-width: 68ch; padding-inline: 4px; }
  @media (max-width: 600px) {
    .steps { border-radius: 16px; margin-inline: calc(-1 * var(--gutter)); max-width: none; width: auto; border-radius: 0; padding-inline: var(--gutter); background: none; gap: 8px; }
    .steps button { height: 40px; padding: 0 16px; border-radius: 12px; background: var(--c-surface-low); box-shadow: inset 0 0 0 1px var(--c-outline-variant); }
    .steps button.on { box-shadow: none; }
    .now p { font-size: 16px; }
  }
  @media (prefers-reduced-motion: reduce) { .fill { display: none; } }
</style>
