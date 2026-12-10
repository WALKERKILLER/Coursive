<script lang="ts">
  // The 插件 tab's 发现 view (app/lib/features/plugins/plugins_page.dart and
  // features/sources/source_market.dart), listing the real catalog: course
  // sources first, then each group of plugins, with a detail pane on wide windows.
  import Icon from '../../components/Icon.svelte';
  import { use } from '../state.svelte';
  import type { Plugin } from '../../data/plugins';
  import type { IconName } from '../../icons';

  const r = use();
  const t = r.text.plugins;
  const base = import.meta.env.BASE_URL.replace(/\/?$/, '/');
  let view = $state(0);
  let query = $state('');
  let cat = $state('');
  let picked = $state<Plugin | null>(null);
  let inst = $state<Record<string, 'busy' | 'done'>>({});

  const glyphs: Record<string, IconName> = { school: 'schoolOutlined', extension: 'extension', quiz: 'quiz', checklist: 'checklist', palette: 'palette', translate: 'translate', sync: 'sync' };
  const tone = (id: string) => ['p', 's', 't'][[...id].reduce((a, c) => a + c.charCodeAt(0), 0) % 3];
  const matches = (p: Plugin) => {
    const q = query.trim().toLowerCase();
    return !q || [p.title, p.summary, p.id, p.author].some((v) => v.toLowerCase().includes(q));
  };
  const sources = $derived(r.plugins.filter((p) => p.source && (!cat || cat === 'source') && matches(p)));
  const listed = $derived(r.plugins.filter((p) => !p.source && (!cat || p.categories.includes(cat)) && matches(p)));
  const groups = $derived([
    { name: t.official, icon: 'verifiedRound' as IconName, items: listed.filter((p) => p.official) },
    { name: t.community, icon: 'public' as IconName, items: listed.filter((p) => !p.official) },
  ].filter((g) => g.items.length));
  const cats = $derived([...new Set(r.plugins.flatMap((p) => p.categories))].filter((c) => c in t.categories));
  const installed = $derived(r.plugins.filter((p) => inst[p.id] === 'done'));

  function install(p: Plugin) {
    if (inst[p.id]) return;
    inst[p.id] = 'busy';
    setTimeout(() => (inst[p.id] = 'done'), 1400);
  }
</script>

{#snippet glyph(p: Plugin, size = 48)}
  {#if p.image}<span class="logo" style:width="{size}px" style:height="{size}px"><img src="{base}plugin-icons/{p.icon}" alt="" loading="lazy" /></span>
  {:else}<span class="gl {tone(p.id)}" style:width="{size}px" style:height="{size}px"><Icon name={glyphs[p.icon] ?? 'extension'} size={size / 2} /></span>{/if}
{/snippet}

{#snippet who(p: Plugin)}
  <span class="who la-m var">{#if p.official}<Icon name="verifiedRound" size={14} />{t.official}{:else}{p.author}{/if}</span>
{/snippet}

{#snippet action(p: Plugin)}
  {#if inst[p.id] === 'done'}<span class="ok la-l"><Icon name="checkCircle" size={16} />{t.installed}</span>
  {:else}<button class="btn tonal sm st" onclick={(e) => { e.stopPropagation(); install(p); }} disabled={inst[p.id] === 'busy'}>
    {#if inst[p.id] === 'busy'}<span class="spin" aria-hidden="true"></span>{t.verifying}{:else}<Icon name="download" size={18} />{t.install}{/if}
  </button>{/if}
{/snippet}

<div class="pg" class:open={picked}>
  <div class="main scroll">
    <header>
      <h2 class="title">{t.title}</h2>
      <p class="bo-l var">{installed.length ? r.fmt(t.count, { n: installed.length }) : t.subtitle}</p>
      <div class="row">
        <div class="seg" role="tablist">
          <button class="st" class:on={view === 0} role="tab" aria-selected={view === 0} onclick={() => (view = 0)}><Icon name="explore" size={18} />{t.discover}</button>
          <button class="st" class:on={view === 1} role="tab" aria-selected={view === 1} onclick={() => (view = 1)}><Icon name="extension" size={18} />{t.installedTab}{installed.length ? ` ${installed.length}` : ''}</button>
        </div>
        <span class="sp"></span>
        <button class="btn tonal st"><Icon name="tune" size={18} />{t.sources}</button>
      </div>
    </header>

    {#if view === 0}
      <label class="search"><Icon name="search" /><input bind:value={query} placeholder={t.search} /></label>
      <div class="chips">
        <button class="chip st" class:on={!cat} onclick={() => (cat = '')}>{#if !cat}<Icon name="check" size={18} />{/if}{t.all}</button>
        {#each cats as c}<button class="chip st" class:on={cat === c} onclick={() => (cat = cat === c ? '' : c)}>{#if cat === c}<Icon name="check" size={18} />{/if}{t.categories[c]}</button>{/each}
      </div>

      {#if !r.plugins.length}
        <p class="note bo-m var"><Icon name="cloudOff" size={20} />{t.empty}</p>
      {/if}
      {#if sources.length}
        <h3 class="gh ti-m"><Icon name="schoolOutlined" size={20} /><span>{t.market}</span><span class="var">{sources.length}</span></h3>
        <div class="grid">
          {#each sources as p (p.id)}
            <div class="card">
              <div class="top">{@render glyph(p)}<div class="nm"><p class="ti-m ell">{p.title}</p>{@render who(p)}</div></div>
              <p class="sum bo-m var">{p.summary}</p>
              <div class="foot"><span class="la-m var">{r.fmt(t.version, { v: p.version })}</span><span class="sp"></span>{@render action(p)}</div>
            </div>
          {/each}
        </div>
      {/if}
      {#each groups as g}
        <h3 class="gh ti-m"><Icon name={g.icon} size={20} /><span>{g.name}</span><span class="var">{g.items.length}</span></h3>
        <div class="grid">
          {#each g.items as p (p.id)}
            <div class="card st" class:sel={picked?.id === p.id} role="button" tabindex="0" onclick={() => (picked = p)} onkeydown={(e) => e.key === 'Enter' && (picked = p)}>
              <div class="top">{@render glyph(p)}<div class="nm"><p class="ti-m ell">{p.title}</p>{@render who(p)}</div></div>
              <p class="sum bo-m var">{p.summary}</p>
              <div class="foot">{#each p.categories.filter((c) => c in t.categories).slice(0, 2) as c}<span class="tag la-s">{t.categories[c]}</span>{/each}<span class="sp"></span>{@render action(p)}</div>
            </div>
          {/each}
        </div>
      {/each}
      {#if r.plugins.length && !sources.length && !groups.length}<p class="note bo-m var"><Icon name="search" size={20} />{t.noMatch}</p>{/if}
      <div class="banner"><Icon name="addLink" /><p class="bo-m">{t.more}</p><button class="btn text st">{t.allow}</button></div>
    {:else if installed.length}
      <div class="grid">
        {#each installed as p (p.id)}
          <div class="card"><div class="top">{@render glyph(p)}<div class="nm"><p class="ti-m ell">{p.title}</p>{@render who(p)}</div></div><p class="sum bo-m var">{p.summary}</p></div>
        {/each}
      </div>
    {:else}
      <div class="empty">
        <span class="gl p big"><Icon name="extension" size={32} /></span>
        <p class="ti-l">{t.none}</p><p class="bo-m var">{t.noneBody}</p>
        <button class="btn filled st" onclick={() => (view = 0)}><Icon name="explore" size={18} />{t.goDiscover}</button>
      </div>
    {/if}
  </div>

  {#if picked}
    {@const p = picked}
    <aside class="pane">
      <button class="ib st x" aria-label={t.close} onclick={() => (picked = null)}><Icon name="close" /></button>
      {@render glyph(p, 72)}
      <h3 class="hl-s">{p.title}</h3>
      {@render who(p)}
      <p class="bo-l">{p.summary}</p>
      <p class="la-l var">{r.fmt(t.version, { v: p.version })}{#if p.published} · {r.fmt(t.published, { d: p.published })}{/if}</p>
      <div class="pa">{@render action(p)}{#if p.homepage}<a class="btn text st" href={p.homepage} target="_blank" rel="noopener"><Icon name="northEast" size={18} />{t.homepage}</a>{/if}</div>
    </aside>
  {/if}
</div>

<style>
  .pg { position: absolute; inset: 0; display: flex; }
  .main { flex: 1; min-width: 0; padding: 0 32px 96px; }
  header { padding: 48px 0 16px; max-width: 1040px; }
  .title { font-size: 36px; line-height: 44px; font-weight: 400; }
  header .bo-l { margin-top: 4px; }
  .row { display: flex; align-items: center; margin-top: 16px; }
  .sp { flex: 1; }
  .seg { display: inline-flex; height: 40px; border-radius: 999px; box-shadow: inset 0 0 0 1px var(--c-outline); overflow: hidden; }
  .seg button { display: inline-flex; align-items: center; gap: 8px; padding: 0 16px; font-weight: 500; color: var(--c-on-surface); }
  .seg button + button { box-shadow: inset 1px 0 0 var(--c-outline); }
  .seg button.on { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .search { display: flex; align-items: center; gap: 12px; height: 52px; max-width: 640px; padding: 0 20px 0 16px; border-radius: 999px; background: var(--c-surface-high); color: var(--c-on-surface-variant); }
  .search input { flex: 1; color: var(--c-on-surface); font-size: 16px; }
  .chips { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
  .chip { display: inline-flex; align-items: center; gap: 8px; height: 32px; padding: 0 16px; border-radius: 8px; box-shadow: inset 0 0 0 1px var(--c-outline-variant); font-weight: 500; color: var(--c-on-surface-variant); }
  .chip.on { background: var(--c-secondary-container); color: var(--c-on-secondary-container); box-shadow: none; padding-left: 8px; }
  .gh { display: flex; align-items: center; gap: 8px; margin: 32px 0 16px 4px; }
  .gh :global(.icon) { color: var(--c-primary); }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(280px, 1fr)); gap: 16px; max-width: 1240px; }
  .card { min-height: 196px; padding: 24px; border-radius: 28px; background: var(--c-surface-low); display: flex; flex-direction: column; text-align: left; }
  .card[role='button'] { cursor: pointer; }
  .card.sel { background: var(--c-surface-container); box-shadow: inset 0 0 0 2px var(--c-primary); }
  .top { display: flex; align-items: center; gap: 16px; }
  .nm { min-width: 0; flex: 1; }
  .who { display: flex; align-items: center; gap: 2px; margin-top: 2px; }
  .who :global(.icon) { color: var(--c-primary); }
  .sum { flex: 1 0 auto; margin: 16px 0 12px; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .foot { display: flex; align-items: center; gap: 4px; }
  .tag { padding: 2px 8px; border-radius: 999px; background: var(--c-surface-highest); color: var(--c-on-surface-variant); }
  .btn.sm { height: 32px; padding: 0 12px 0 10px; font-size: 14px; }
  .btn:disabled { opacity: .7; cursor: default; }
  .ok { display: inline-flex; align-items: center; gap: 4px; color: var(--c-primary); }
  .spin { width: 14px; height: 14px; border-radius: 50%; border: 2px solid currentColor; border-right-color: transparent; animation: spin .8s linear infinite; }
  @keyframes spin { to { rotate: 1turn; } }
  .logo { display: flex; align-items: center; justify-content: center; flex: none; border-radius: 32%; background: #fff; box-shadow: inset 0 0 0 1px rgb(0 0 0 / .06); }
  .logo img { width: 76%; height: 76%; object-fit: contain; }
  .gl { display: grid; place-items: center; flex: none; border-radius: 32%; }
  .gl.p { background: var(--c-primary-container); color: var(--c-on-primary-container); }
  .gl.s { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .gl.t { background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .gl.big { width: 72px; height: 72px; }
  .note { display: flex; align-items: center; gap: 8px; margin-top: 32px; }
  .banner { display: flex; align-items: center; gap: 16px; margin-top: 40px; max-width: 1240px; padding: 16px 16px 16px 20px; border-radius: 20px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .banner p { flex: 1; }
  .empty { display: flex; flex-direction: column; align-items: center; gap: 8px; text-align: center; padding: 64px 24px; max-width: 520px; margin: 0 auto; }
  .empty .btn { margin-top: 16px; }
  .pane { flex: none; width: 380px; margin: 0 24px 24px 0; padding: 32px 24px; border-radius: 28px; background: var(--c-surface-low); display: flex; flex-direction: column; align-items: flex-start; gap: 8px; position: relative; overflow-y: auto; animation: pane .4s var(--ease-emphasized); }
  @keyframes pane { from { opacity: 0; translate: 16px 0; } }
  .pane .x { position: absolute; right: 12px; top: 12px; }
  .pane h3 { margin-top: 12px; }
  .pane .bo-l { margin: 12px 0 4px; }
  .pa { display: flex; align-items: center; gap: 8px; margin-top: 16px; }
  @container page (width < 880px) { .pane { display: none; } }
  @container page (width < 600px) {
    .main { padding: 0 16px 112px; }
    header { padding-top: 24px; }
    .title { font-size: 28px; line-height: 36px; }
    .row .btn.tonal { padding: 0 12px; }
    .card { padding: 20px; }
  }
</style>
