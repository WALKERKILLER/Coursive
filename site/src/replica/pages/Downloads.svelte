<script lang="ts">
  import Icon from '../../components/Icon.svelte';
  import { use } from '../state.svelte';
  const r = use();
  const t = r.text.downloads;
  const p = $derived(r.dl);
</script>

<div class="dl scroll">
  <h2 class="hl-m">{t.title}</h2>
  <h3 class="la-l sec">{t.active}</h3>
  <div class="job k-cv">
    <span class="ic"><Icon name="download" /></span>
    <div class="tx"><p class="bo-l ell">{t.items[0]}</p><div class="bar"><i style:width="{p * 100}%"></i></div><p class="bo-s var num">{Math.round(p * 100)}% · {r.fmt(t.speed, { s: '8.4 MB' })}</p></div>
  </div>
  <h3 class="la-l sec">{t.done}</h3>
  <div class="job k-cv"><span class="ic"><Icon name="checkCircle" /></span><div class="tx"><p class="bo-l ell">{t.items[1]}</p><p class="bo-s var">{r.course('cv')[0]}</p></div></div>
</div>

<style>
  .dl { position: absolute; inset: 0; padding: 28px 24px 96px; }
  .sec { color: var(--c-primary); margin: 20px 0 8px 4px; }
  .job { display: flex; gap: 16px; align-items: center; padding: 14px 16px; border-radius: 20px; background: var(--c-surface-low); max-width: 760px; }
  .ic { width: 44px; height: 44px; border-radius: 12px; display: grid; place-items: center; background: var(--k-primary-container); color: var(--k-on-primary-container); flex: none; }
  .tx { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 4px; }
  .bar { height: 4px; border-radius: 4px; background: var(--c-primary-container); overflow: hidden; }
  .bar i { display: block; height: 100%; background: var(--c-primary); border-radius: 4px; transition: width .2s linear; }
</style>
