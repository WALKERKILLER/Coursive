<script lang="ts">
  // HomeTileFrame (app/lib/features/home/home_modules.dart): a tonal surface with the
  // module's mark, title and one action over a body that fills the rest. [dense] is for
  // strips one row high; [pad] is [top, right, bottom, left].
  import type { Snippet } from 'svelte';
  import Icon from '../../components/Icon.svelte';
  import type { IconName } from '../../icons';

  let { icon, title, dense = false, pad, bg, action, children }: {
    icon: IconName; title: string; dense?: boolean; pad?: number[]; bg?: string; action?: Snippet; children: Snippet;
  } = $props();
  const p = $derived(pad ?? (dense ? [8, 12, 12, 12] : [12, 16, 16, 16]));
  const m = $derived(dense ? 24 : 28);
</script>

<div class="fr" style:padding="{p[0]}px {p[1]}px {p[2]}px {p[3]}px" style:background={bg}>
  <header style:height="{dense ? 28 : 36}px" style:padding-right="{p[1] === 0 ? 8 : 0}px">
    <span class="mk" style:width="{m}px" style:height="{m}px"><Icon name={icon} size={Math.round(m * 0.58)} /></span>
    <h3 class="{dense ? 'ti-s' : 'ti-m'} ell">{title}</h3>
    {@render action?.()}
  </header>
  <div class="bd" style:margin-top="{dense ? 4 : 8}px">{@render children()}</div>
</div>

<style>
  .fr { position: absolute; inset: 0; border-radius: 28px; background: var(--c-surface-low); display: flex; flex-direction: column; overflow: hidden; }
  header { display: flex; align-items: center; gap: 8px; flex: none; }
  .mk { display: grid; place-items: center; border-radius: 8px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); flex: none; }
  h3 { flex: 1; font-weight: 600; }
  .bd { position: relative; flex: 1; min-height: 0; }
</style>
