<script lang="ts">
  // The hero's replica: a desktop window, or a phone on narrow screens.
  import Device from './Device.svelte';
  import Replica from '../replica/Replica.svelte';
  import type { ReplicaText } from '../replica/content';
  import type { Plugin } from '../data/plugins';

  let { text, locale, label, plugins }: { text: ReplicaText; locale: string; label: string; plugins: Plugin[] } = $props();
</script>

<Device title="Coursive" width="320px"><Replica {text} {locale} {label} {plugins} /></Device>
