<script lang="ts">
  // _Pill: a short label on a rounded tonal pill.
  import Icon from '../../components/Icon.svelte';
  import type { IconName } from '../../icons';
  let { text, bg, fg, icon }: { text: string; bg: string; fg: string; icon?: IconName } = $props();
</script>

<span class="pl la-m" style:background={bg} style:color={fg}>{#if icon}<Icon name={icon} size={14} />{/if}{text}</span>

<style>
  .pl { display: inline-flex; align-items: center; gap: 3px; padding: 3px 8px; border-radius: 999px; white-space: nowrap; flex: none; }
</style>
