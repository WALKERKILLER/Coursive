<script lang="ts">
  import { icons, type IconName } from '../icons';
  let { name, size = 24, class: cls = '' }: { name: IconName; size?: number; class?: string } = $props();
</script>

<svg class="icon {cls}" width={size} height={size} viewBox="0 0 24 24" aria-hidden="true" fill="currentColor">{@html icons[name]}</svg>

<style>
  .icon { flex: none; display: inline-block; vertical-align: middle; }
</style>
