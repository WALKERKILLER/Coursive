<script lang="ts">
  // The settings page; Appearance really drives the site's theme and accent.
  import { onMount } from 'svelte';
  import Icon from '../../components/Icon.svelte';
  import { SEEDS, type SeedId } from '../../theme/seeds';
  import { getMode, getSeed, onTheme, originOf, setMode, setSeed, type Mode } from '../../scripts/theme';
  import { use } from '../state.svelte';
  import Avatar from '../Avatar.svelte';
  import { PROFILE } from '../profile';

  const r = use();
  const t = r.text.settings;
  let sel = $state(1);
  let narrowOpen = $state(false);
  let mode = $state<Mode>('system');
  let seed = $state<SeedId>('azure');
  let glass = $state(true);
  const icons = ['person', 'palette', 'autoAwesome', 'download', 'localLibrary', 'cloudSync', 'bell', 'monitorHeart'] as const;
  const modes: Mode[] = ['system', 'light', 'dark'];
  onMount(() => {
    mode = getMode();
    seed = getSeed();
    return onTheme((s) => { mode = s.mode; seed = s.seed; });
  });
  const pick = (i: number) => { sel = i; narrowOpen = true; };
</script>

<div class="set" class:open={narrowOpen}>
  <div class="list scroll">
    <h2 class="hl-m">{t.title}</h2>
    <label class="search"><Icon name="search" /><input placeholder={t.search} aria-label={t.search} /></label>
    <ul>
      {#each t.sections as [name, sub], i}
        <li><button class="sec st" class:sel={sel === i} onclick={() => pick(i)}>
          <span class="si"><Icon name={icons[i]} size={20} /></span>
          <span class="meta"><span class="bo-l">{name}</span><span class="bo-s var ell">{sub}</span></span>
        </button></li>
      {/each}
    </ul>
  </div>
  <div class="detail scroll">
    <button class="ib st back" aria-label="back" onclick={() => (narrowOpen = false)}><Icon name="arrowBack" /></button>
    <h2 class="ti-l">{t.sections[sel][0]}</h2>
    <p class="bo-s var">{t.sections[sel][1]}</p>
    {#if sel === 1}
      <h3 class="la-l cap"><Icon name="palette" size={16} />{t.theme}</h3>
      <div class="seg wide">
        {#each modes as m, i}
          <button class:sel={mode === m} aria-pressed={mode === m} onclick={(e) => setMode(m, originOf(e.currentTarget))}>
            {#if mode === m}<Icon name="check" size={18} />{/if}{t.themeModes[i]}
          </button>
        {/each}
      </div>
      <h3 class="la-l cap">{t.seed}</h3>
      <div class="seeds">
        {#each SEEDS as s, i}
          <button class="sw" class:sel={seed === s.id} aria-pressed={seed === s.id} title={t.seeds[i]} onclick={(e) => setSeed(s.id, originOf(e.currentTarget))}>
            <span class="dot" style:background={s.hex}>{#if seed === s.id}<Icon name="check" size={18} />{/if}</span>
            <span class="la-s">{t.seeds[i]}</span>
          </button>
        {/each}
      </div>
      <div class="row">
        <div class="meta"><span class="bo-l">{t.glass}</span><span class="bo-s var">{t.glassHint}</span></div>
        <button class="tog" role="switch" aria-checked={glass} aria-label={t.glass} onclick={() => (glass = !glass)}><i></i></button>
      </div>
    {:else if sel === 0}
      <div class="profile"><Avatar size={56} /><span class="who"><span class="ti-l ell">{PROFILE.nickname}</span><span class="bo-m">{t.profileHint}</span></span><button class="btn text st"><Icon name="edit" size={18} />{t.editProfile}</button></div>
      <button class="row st"><Icon name="school" /><span class="bo-l">{t.onboarding}</span></button>
      <h3 class="la-l cap"><Icon name="extension" size={16} />{t.sources}</h3>
      <button class="row card st"><Icon name="extension" /><span class="meta"><span class="bo-l">{t.sources}</span><span class="bo-s var">{t.noSources}</span></span><Icon name="chevronRight" /></button>
    {:else}
      <div class="ph">{#each [0, 1, 2] as k}<div class="row card"><span class="meta"><span class="skel" style:width="{46 - k * 8}%"></span><span class="skel s" style:width="{64 - k * 6}%"></span></span></div>{/each}</div>
    {/if}
  </div>
</div>

<style>
  .set { position: absolute; inset: 0; display: flex; }
  .list { width: 320px; flex: none; padding: 28px 12px 96px 16px; }
  .list h2 { margin: 0 0 16px 8px; }
  .search { height: 56px; border-radius: 999px; background: var(--c-surface-highest); display: flex; align-items: center; gap: 16px; padding: 0 20px; color: var(--c-on-surface-variant); margin-bottom: 16px; }
  .search input { flex: 1; font-size: 16px; }
  ul { display: flex; flex-direction: column; gap: 2px; }
  .sec { display: flex; gap: 14px; align-items: center; width: 100%; padding: 12px; border-radius: 999px; text-align: left; }
  .sec.sel { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .si { width: 40px; height: 40px; border-radius: 12px; background: var(--c-surface-highest); display: grid; place-items: center; flex: none; color: var(--c-on-surface-variant); }
  .sec.sel .si { background: color-mix(in srgb, var(--c-primary) 14%, transparent); color: var(--c-primary); }
  .meta { display: flex; flex-direction: column; min-width: 0; flex: 1; text-align: left; }
  .detail { flex: 1; min-width: 0; padding: 36px 40px 96px 24px; }
  .back { display: none; margin: 0 0 8px -8px; }
  .cap { display: flex; align-items: center; gap: 6px; color: var(--c-primary); margin: 28px 0 12px; }
  .seg.wide { display: flex; width: 100%; max-width: 420px; }
  .seg.wide button { flex: 1; justify-content: center; }
  .seeds { display: grid; grid-template-columns: repeat(auto-fill, minmax(64px, 1fr)); gap: 8px; max-width: 560px; }
  .sw { display: flex; flex-direction: column; align-items: center; gap: 6px; padding: 8px 0; border-radius: 16px; }
  .sw:hover { background: color-mix(in srgb, var(--c-on-surface) 6%, transparent); }
  .dot { width: 44px; height: 44px; border-radius: 50%; display: grid; place-items: center; color: #fff; transition: border-radius .3s var(--ease-emphasized), scale .2s var(--ease-emphasized); }
  .sw.sel .dot { border-radius: 14px; }
  .sw:active .dot { scale: .94; }
  .row { display: flex; align-items: center; gap: 16px; width: 100%; padding: 14px 16px; border-radius: 20px; margin-top: 16px; max-width: 760px; color: var(--c-on-surface); }
  .row.card { background: var(--c-surface-container); padding: 20px; border-radius: 24px; }
  .row :global(.icon) { color: var(--c-on-surface-variant); }
  .tog { width: 52px; height: 32px; border-radius: 999px; border: 2px solid var(--c-outline); background: var(--c-surface-highest); position: relative; flex: none; transition: background-color .2s, border-color .2s; }
  .tog i { position: absolute; top: 50%; left: 6px; width: 16px; height: 16px; margin-top: -8px; border-radius: 50%; background: var(--c-outline); transition: translate .3s var(--ease-emphasized), scale .3s var(--ease-emphasized); }
  .tog[aria-checked='true'] { background: var(--c-primary); border-color: var(--c-primary); }
  .tog[aria-checked='true'] i { translate: 18px 0; scale: 1.5; background: var(--c-on-primary); }
  .profile { display: flex; align-items: center; gap: 16px; padding: 24px; border-radius: 48px; background: var(--c-primary-container); color: var(--c-on-primary-container); margin-top: 24px; max-width: 760px; flex-wrap: wrap; }
  .who { flex: 1; min-width: 160px; display: flex; flex-direction: column; }
  .who .bo-m { opacity: .8; }
  .skel { display: block; height: 12px; border-radius: 6px; background: var(--c-surface-highest); }
  .skel.s { height: 9px; margin-top: 8px; opacity: .7; }
  @container page (width < 720px) {
    .list { width: 100%; padding-bottom: 104px; }
    .detail { display: none; padding: 20px 16px 104px; }
    .open .list { display: none; }
    .open .detail { display: block; }
    .back { display: inline-grid; }
  }
</style>
