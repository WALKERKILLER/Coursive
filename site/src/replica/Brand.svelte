<script lang="ts">
  // The rail's app mark (_BrandMark in app/lib/shell.dart): a twelve-lobed cookie holding a play glyph.
  import { shapeD } from './shapes';
  import Icon from '../components/Icon.svelte';
  const d = shapeD('cookie12', 0, 0, 36, 36);
</script>

<span class="brand" title="Coursive">
  <svg width="36" height="36" viewBox="0 0 36 36" aria-hidden="true"><path {d} style="fill:var(--c-primary-container)" /><circle cx="32" cy="4" r="3.5" style="fill:var(--c-primary)" /></svg>
  <Icon name="play" size={20} />
</span>

<style>
  .brand { position: relative; width: 36px; height: 36px; display: grid; place-items: center; color: var(--c-on-primary-container); }
  .brand svg { position: absolute; inset: 0; }
  .brand :global(.icon) { position: relative; }
</style>
