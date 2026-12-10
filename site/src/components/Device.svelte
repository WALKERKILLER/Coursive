<script lang="ts">
  // The frame around a replica. The app lays out at a real screen size and the
  // frame scales it to fit: a 1280 × 800 desktop window where the frame's
  // container is 600 px or wider, otherwise a 390 × 844 phone. Every width then
  // shows the app's full layout instead of a squeezed one.
  import { onMount, type Snippet } from 'svelte';
  import Icon from './Icon.svelte';

  let { children, title = '', width = '340px' }: { children: Snippet; title?: string; width?: string } = $props();
  let root: HTMLElement;
  let screen: HTMLElement;
  let k = $state<number>();
  let time = $state('');

  onMount(() => {
    const ro = new ResizeObserver(() => (k = screen.clientWidth / (root.clientWidth < 600 ? 390 : 1280)));
    ro.observe(root);
    ro.observe(screen);
    const tick = () => {
      const d = new Date();
      time = `${d.getHours()}:${String(d.getMinutes()).padStart(2, '0')}`;
    };
    tick();
    const timer = setInterval(tick, 15_000);
    return () => { ro.disconnect(); clearInterval(timer); };
  });
</script>

<div class="dev" bind:this={root} style:--pw={width}>
  <div class="body" class:win={title}>
    {#if title}<div class="bar" aria-hidden="true"><i></i><i></i><i></i><span>{title}</span></div>{/if}
    <div class="screen" bind:this={screen} style:--k={k}>
      <div class="scale">
        <div class="status num" aria-hidden="true">
          <span>{time}</span><span class="cam"></span>
          <span class="ic"><Icon name="signal" size={15} /><Icon name="wifi" size={16} /><Icon name="battery" size={16} /></span>
        </div>
        <div class="app">{@render children()}</div>
        <div class="gesture" aria-hidden="true"><i></i></div>
      </div>
    </div>
  </div>
</div>

<style>
  .dev { container: dev / inline-size; }
  .screen { position: relative; overflow: hidden; aspect-ratio: 1280 / 800; border-radius: 28px; background: var(--c-surface); }
  .scale { position: absolute; left: 0; top: 0; width: 1280px; height: 800px; display: flex; flex-direction: column; transform: scale(var(--k, .95)); transform-origin: 0 0; }
  .app { position: relative; flex: 1; min-height: 0; }
  .status, .gesture { display: none; }

  .body { border-radius: 28px; box-shadow: 0 1px 2px rgb(0 0 0 / .06), 0 12px 40px rgb(0 0 0 / .08), 0 0 0 1px rgba(var(--mdui-color-outline-variant), .6); }
  .win { border-radius: 30px; background: var(--c-surface-container); padding: 0 6px 6px; box-shadow: 0 1px 2px rgb(0 0 0 / .06), 0 30px 80px -30px rgb(0 0 0 / .28), 0 0 0 1px rgba(var(--mdui-color-outline-variant), .55); }
  .win .screen { border-radius: 24px; }
  .bar { height: 36px; display: flex; align-items: center; gap: 8px; padding: 0 14px; position: relative; }
  .bar i { width: 12px; height: 12px; border-radius: 50%; background: var(--c-outline-variant); }
  .bar span { position: absolute; left: 50%; translate: -50% 0; font-size: 13px; font-weight: 500; color: var(--c-on-surface-variant); }

  /* A phone: an even bezel, a punch-hole camera, the status bar and the gesture handle. */
  @container dev (width < 600px) {
    .body {
      width: min(100%, var(--pw)); margin-inline: auto; padding: 8px; border-radius: calc(44px * var(--k, .82) + 8px);
      background: #18181b; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / .08), 0 0 0 1px rgba(var(--mdui-color-outline-variant), .7), 0 28px 56px -24px rgb(0 0 0 / .4);
    }
    .bar { display: none; }
    .screen, .win .screen { aspect-ratio: 390 / 844; border-radius: calc(44px * var(--k, .82)); }
    .scale { width: 390px; height: 844px; transform: scale(var(--k, .82)); background: var(--c-surface); }
    .status { position: relative; display: flex; align-items: center; justify-content: space-between; flex: none; height: 40px; padding: 4px 28px 0 32px; font-size: 14px; font-weight: 500; color: var(--c-on-surface); }
    .cam { position: absolute; left: 50%; top: 14px; width: 14px; height: 14px; margin-left: -7px; border-radius: 50%; background: #0c0c0e; }
    .ic { display: flex; align-items: center; gap: 4px; }
    .gesture { display: grid; place-items: center; flex: none; height: 22px; }
    .gesture i { width: 108px; height: 4px; border-radius: 2px; background: var(--c-on-surface); opacity: .35; }
  }
</style>
