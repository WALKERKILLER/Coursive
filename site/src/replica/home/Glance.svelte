<script lang="ts">
  // _Glance: a small square with one figure — the module's mark in an organic shape
  // (it turns under the pointer), then the figure and its label at the foot.
  import type { Snippet } from 'svelte';
  import Icon from '../../components/Icon.svelte';
  import type { IconName } from '../../icons';
  import { shapeD, type Shape } from '../shapes';

  let { icon, value, label, shape = 'cookie9', mark = 'var(--c-secondary-container)', on = 'var(--c-on-secondary-container)', corner, onclick }: {
    icon: IconName; value: string; label: string; shape?: Shape; mark?: string; on?: string; corner?: Snippet; onclick?: () => void;
  } = $props();
  const d = $derived(shapeD(shape, 0, 0, 40, 40));
</script>

<button class="gl st" {onclick}>
  <span class="top">
    <span class="mk"><svg viewBox="0 0 40 40" aria-hidden="true"><path {d} style:fill={mark} /></svg><span class="ic" style:color={on}><Icon name={icon} size={20} /></span></span>
    <span class="sp"></span>{@render corner?.()}
  </span>
  <span class="sp"></span>
  <span class="v num">{value}</span>
  <span class="la-m l ell">{label}</span>
</button>

<style>
  .gl { position: absolute; inset: 0; border-radius: 28px; background: var(--c-surface-low); padding: 12px; display: flex; flex-direction: column; align-items: stretch; text-align: left; }
  .top { display: flex; align-items: flex-start; }
  .sp { flex: 1; }
  .mk { position: relative; width: 40px; height: 40px; display: grid; place-items: center; transition: rotate .4s var(--ease-emphasized); }
  .mk svg { position: absolute; inset: 0; }
  .ic { position: relative; display: grid; transition: rotate .4s var(--ease-emphasized); }
  .gl:hover .mk { rotate: 29deg; }
  .gl:hover .ic { rotate: -29deg; }
  .v { font-size: 28px; line-height: 36px; font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .l { opacity: .72; }
</style>
