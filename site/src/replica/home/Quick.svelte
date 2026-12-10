<script lang="ts">
  // _QuickTile: a new canvas, files to start one from, the assistant and the schedule —
  // icons in a square on a small tile, labelled in a row on a strip, labels beside the
  // icons on a banner. Pressed, a button rounds into a circle.
  import Icon from '../../components/Icon.svelte';
  import { use } from '../state.svelte';
  import type { Form } from '../dash';
  import type { IconName } from '../../icons';

  let { form }: { form: Form } = $props();
  const r = use();
  const t = r.text;
  const actions: [IconName, string, string, () => void][] = $derived([
    ['add', t.home.newCanvas, 'p', () => r.push({ page: 'canvas' })],
    ['uploadFile', t.dash.import, 's', () => {}],
    ['autoAwesome', t.dash.assistant, 't', () => (r.assistant = true)],
    ['eventNote', t.dash.schedule, 'n', () => r.go('schedule')],
  ]);
  const labelled = $derived(form !== 'small');
  const beside = $derived(form === 'banner');
  const inRow = $derived(form === 'wide' || form === 'banner');
</script>

<div class="qk" class:row={inRow}>
  {#each actions as [icon, label, tone, go]}
    <button class="b {tone}" class:beside title={labelled ? undefined : label} aria-label={label} onclick={go}>
      <Icon name={icon} />{#if labelled}<span class="ell {beside ? 'la-l' : 'la-m'}">{label}</span>{/if}
    </button>
  {/each}
</div>

<style>
  .qk { position: absolute; inset: 0; border-radius: 28px; background: var(--c-surface-low); padding: 12px; display: grid; grid-template-columns: 1fr 1fr; grid-template-rows: 1fr 1fr; }
  .qk.row { grid-template-columns: repeat(4, 1fr); grid-template-rows: 1fr; }
  .b { margin: 2px; border-radius: 14px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; min-width: 0; padding: 0 4px; transition: border-radius .25s var(--ease-emphasized); }
  .b.beside { flex-direction: row; gap: 8px; }
  .b:hover { border-radius: 20px; }
  .b:active { border-radius: 40px; }
  .p { background: var(--c-primary-container); color: var(--c-on-primary-container); }
  .s { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .t { background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .n { background: var(--c-surface-highest); color: var(--c-on-surface-variant); }
</style>
