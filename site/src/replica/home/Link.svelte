<script lang="ts">
  // _Link: the compact text action at the end of a tile's header.
  import Icon from '../../components/Icon.svelte';
  let { label, onclick }: { label: string; onclick?: () => void } = $props();
</script>

<button class="lk st la-l" {onclick}>{label}<Icon name="chevronRight" size={18} /></button>

<style>
  .lk { display: inline-flex; align-items: center; height: 32px; padding: 0 4px 0 8px; border-radius: 999px; color: var(--c-primary); flex: none; }
</style>
