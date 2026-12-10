<script lang="ts">
  import Icon from '../../components/Icon.svelte';
  import { shapeD } from '../shapes';
  import { use } from '../state.svelte';
  const r = use();
  const t = r.text.tasks;
  let runs = $state(false);
  let on = $state([true, true, false]);
  const blob = shapeD('cookie9', 0, 0, 44, 44);
</script>

<div class="tasks scroll">
  <h2 class="hl-m">{t.title}</h2>
  <p class="bo-m var">{t.subtitle}</p>
  <div class="bar">
    <div class="seg"><button class:sel={!runs} onclick={() => (runs = false)}><Icon name="schedule" size={18} />{t.tabs[0]}</button><button class:sel={runs} onclick={() => (runs = true)}><Icon name="history" size={18} />{t.tabs[1]}</button></div>
    <button class="btn filled icon st"><Icon name="add" size={18} />{t.new}</button>
  </div>
  <ul>
    {#each t.items as it, i}
      <li class="task" class:off={!on[i]}>
        <span class="ic"><svg viewBox="0 0 44 44" aria-hidden="true"><path d={blob} /></svg><Icon name={['autoAwesome', 'quiz', 'flag'][i] as 'autoAwesome'} size={20} /></span>
        <div class="tx"><p class="ti-m">{it.title}</p><p class="bo-s var">{it.when} · {it.what}</p></div>
        {#if runs}<span class="la-m var">{i === 2 ? '08:00' : '—'}</span>
        {:else}<button class="sw" role="switch" aria-checked={on[i]} aria-label={it.title} onclick={() => (on[i] = !on[i])}><i></i></button>{/if}
      </li>
    {/each}
  </ul>
</div>

<style>
  .tasks { position: absolute; inset: 0; padding: 28px 24px 96px; }
  .bar { display: flex; justify-content: space-between; align-items: center; gap: 12px; margin: 20px 0; flex-wrap: wrap; }
  ul { display: flex; flex-direction: column; gap: 8px; max-width: 760px; }
  .task { display: flex; align-items: center; gap: 16px; padding: 14px 16px; border-radius: 20px; background: var(--c-surface-low); transition: opacity .3s; }
  .task.off { opacity: .62; }
  .ic { position: relative; width: 44px; height: 44px; display: grid; place-items: center; flex: none; color: var(--c-on-primary-container); }
  .ic svg { position: absolute; inset: 0; fill: var(--c-primary-container); }
  .ic :global(.icon) { position: relative; }
  .tx { flex: 1; min-width: 0; }
  .sw { width: 52px; height: 32px; border-radius: 999px; border: 2px solid var(--c-outline); background: var(--c-surface-highest); position: relative; flex: none; transition: background-color .2s, border-color .2s; }
  .sw i { position: absolute; top: 50%; left: 6px; width: 16px; height: 16px; margin-top: -8px; border-radius: 50%; background: var(--c-outline); transition: translate .3s var(--ease-emphasized), scale .3s var(--ease-emphasized), background-color .2s; }
  .sw[aria-checked='true'] { background: var(--c-primary); border-color: var(--c-primary); }
  .sw[aria-checked='true'] i { translate: 18px 0; scale: 1.5; background: var(--c-on-primary); }
  @container page (width < 600px) { .tasks { padding: 20px 16px 104px; } }
</style>
