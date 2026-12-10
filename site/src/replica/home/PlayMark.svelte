<script lang="ts">
  // _PlayMark: a soft eight-pointed star in the course's colours around a play glyph.
  import Icon from '../../components/Icon.svelte';
  import { shapeD } from '../shapes';
  let { size = 36 }: { size?: number } = $props();
  const d = $derived(shapeD('sunny', 0, 0, size, size));
</script>

<span class="pm" style:width="{size}px" style:height="{size}px">
  <svg viewBox="0 0 {size} {size}" aria-hidden="true"><path {d} /></svg>
  <Icon name="play" size={Math.round(size * 0.6)} />
</span>

<style>
  .pm { position: relative; display: grid; place-items: center; flex: none; color: var(--k-on-primary-container); }
  .pm svg { position: absolute; inset: 0; width: 100%; height: 100%; fill: var(--k-primary-container); }
  .pm :global(.icon) { position: relative; }
</style>
