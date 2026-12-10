<script lang="ts">
  // An interactive copy of the app's shell (app/lib/shell.dart): the glass rail
  // on wide windows, the glass dock on narrow ones, tab fade-through and the
  // docked assistant. Pages are Svelte components fed with demo content.
  import './replica.css';
  import { onMount, type Component } from 'svelte';
  import { cubicBezier } from './motion';
  import Icon from '../components/Icon.svelte';
  import Brand from './Brand.svelte';
  import Bot from './Bot.svelte';
  import Avatar from './Avatar.svelte';
  import Home from './pages/Home.svelte';
  import Library from './pages/Library.svelte';
  import Course from './pages/Course.svelte';
  import Lecture from './pages/Lecture.svelte';
  import Schedule from './pages/Schedule.svelte';
  import Tasks from './pages/Tasks.svelte';
  import Downloads from './pages/Downloads.svelte';
  import Plugins from './pages/Plugins.svelte';
  import Settings from './pages/Settings.svelte';
  import Canvas from './pages/Canvas.svelte';
  import Assistant from './Assistant.svelte';
  import { provide, Replica, TABS, type Page } from './state.svelte';
  import type { ReplicaText } from './content';
  import type { Plugin } from '../data/plugins';
  import type { IconName } from '../icons';

  let { text, locale, start = 'home', label, show, plugins = [] }: { text: ReplicaText; locale: string; start?: Page; label: string; show?: string; plugins?: Plugin[] } = $props();

  const r = new Replica(text, locale, plugins);
  r.stack = [{ page: start, course: start === 'lecture' || start === 'course' ? 'cv' : undefined }];
  provide(r);

  // The tour drives the replica: a page name, or "assistant" for a lecture with the assistant open.
  $effect(() => {
    if (!show) return;
    const page = (show === 'assistant' ? 'lecture' : show) as Page;
    r.assistant = show === 'assistant';
    r.stack = page === 'lecture' || page === 'course' ? [{ page: 'library' }, { page, course: 'cv' }] : page === 'canvas' ? [{ page: 'home' }, { page }] : [{ page }];
  });

  const pages: Record<Page, Component> = { home: Home, library: Library, course: Course, lecture: Lecture, schedule: Schedule, tasks: Tasks, downloads: Downloads, plugins: Plugins, settings: Settings, canvas: Canvas };
  const icons: Record<string, [IconName, IconName]> = {
    home: ['home', 'homeOn'], library: ['folder', 'folderOn'], schedule: ['eventNote', 'eventNoteOn'], tasks: ['schedule', 'scheduleOn'], settings: ['settingsOutlined', 'settings'],
  };
  const PageView = $derived(pages[r.route.page]);
  // The canvas opens on the app's root navigator, over the shell: no rail, dock or
  // assistant launcher; its own toolbar carries the assistant.
  const full = $derived(r.route.page === 'canvas');
  const selected = $derived(TABS.indexOf(r.tab));
  // The phone dock carries the four tabs and settings, as the app's bar layout.
  const dockTabs: Page[] = [...TABS, 'settings'];
  const dockSel = $derived(dockTabs.indexOf(r.tab));
  let look = $state(0);
  let root: HTMLDivElement;

  // _TabSlot: the incoming page fades in over the last 70 % and settles from 97 %.
  const decel = cubicBezier(0.05, 0.7, 0.1, 1);
  function fadeThrough(_: Element) {
    return {
      duration: 300,
      css: (t: number) => {
        const f = decel(Math.max(0, (t - 0.3) / 0.7));
        return `opacity:${f};scale:${0.97 + 0.03 * decel(t)}`;
      },
    };
  }

  onMount(() => {
    r.now = new Date();
    const tick = setInterval(() => (r.now = new Date()), 60_000);
    const dl = setInterval(() => (r.dl = r.dl >= 1 ? 0.05 : Math.min(1, r.dl + 0.012 + Math.random() * 0.02)), 400);
    return () => { clearInterval(tick); clearInterval(dl); };
  });

  function pointer(e: PointerEvent) {
    const b = root.getBoundingClientRect();
    look = Math.max(-1, Math.min(1, ((e.clientX - b.right + 60) / 300)));
  }
</script>

<div class="rp" bind:this={root} role="region" aria-label={label} onpointermove={pointer} class:docked={r.assistant && !full} class:full lang={locale}>
  <nav class="rail glass" aria-label={label}>
    <Brand />
    <div class="dests">
      {#if selected >= 0}<span class="ind" style:translate="0 {selected * 64}px"></span>{/if}
      {#each TABS as tab, i}
        <button class="dest" class:sel={i === selected} aria-current={i === selected ? 'page' : undefined} onclick={() => r.go(tab)}>
          <span class="pill st"><Icon name={icons[tab][i === selected ? 1 : 0]} /></span>
          <span class="la-m">{text.nav[tab]}</span>
        </button>
      {/each}
    </div>
    <div class="trail">
      <button class="ib st" class:on={r.tab === 'downloads'} title={text.nav.downloads} aria-label={text.nav.downloads} onclick={() => r.go('downloads')}><Icon name="download" /></button>
      <button class="ib st" class:on={r.tab === 'plugins'} title={text.nav.plugins} aria-label={text.nav.plugins} onclick={() => r.go('plugins')}><Icon name="extension" /></button>
      <button class="ib st" class:on={r.tab === 'settings'} title={text.nav.settings} aria-label={text.nav.settings} onclick={() => r.go('settings')}><Icon name={r.tab === 'settings' ? 'settings' : 'settingsOutlined'} /></button>
      <button class="ib st" title={text.nav.notifications} aria-label={text.nav.notifications}><Icon name="bell" /></button>
      <span class="avatar"><Avatar size={40} /></span>
    </div>
  </nav>

  <div class="stage">
    <main class="content">
      {#key r.stack}
        <div class="page" in:fadeThrough><PageView /></div>
      {/key}
    </main>
    {#if !r.assistant && !full}
      <button class="launcher glass" aria-label={text.assistant.name} onclick={() => (r.assistant = true)}>
        <span class="aurora" aria-hidden="true"></span><Bot size={38} {look} />
      </button>
    {/if}
  </div>

  {#if r.assistant && !full}
    <aside class="panel"><Assistant /></aside>
  {/if}

  <nav class="dock" aria-label={label}>
    <div class="bar glass">
      {#if dockSel >= 0}<span class="lens" style:translate="{dockSel * 100}% 0"></span>{/if}
      {#each dockTabs as tab, i}
        <button class:sel={i === dockSel} aria-current={i === dockSel ? 'page' : undefined} onclick={() => r.go(tab)}>
          <Icon name={icons[tab][i === dockSel ? 1 : 0]} />
          <span class="la-s">{text.nav[tab]}</span>
        </button>
      {/each}
    </div>
    <button class="botbtn glass" aria-label={text.assistant.name} onclick={() => (r.assistant = !r.assistant)}><Bot size={40} {look} /></button>
  </nav>
</div>

<style>
  .rp { display: flex; }
  /* Rail: padding LTRB 12 8 4 16 around an 80-wide glass column, radius 28. */
  .rail { flex: none; width: 80px; margin: 8px 4px 16px 12px; border-radius: 28px; display: flex; flex-direction: column; align-items: center; padding: 16px 0; gap: 16px; z-index: 2; }
  .dests { position: relative; width: 100%; flex: 1; min-height: 0; }
  .ind { position: absolute; top: 4px; left: 12px; width: 56px; height: 32px; border-radius: 999px; background: var(--c-secondary-container); transition: translate .4s var(--ease-emphasized); }
  .dest { position: relative; display: flex; flex-direction: column; align-items: center; gap: 4px; width: 100%; height: 64px; padding-top: 4px; color: var(--c-on-surface-variant); }
  .dest .pill { width: 56px; height: 32px; border-radius: 999px; display: grid; place-items: center; }
  .dest.sel { color: var(--c-on-secondary-container); }
  .dest .la-m { color: var(--c-on-surface-variant); }
  .dest.sel .la-m { color: var(--c-on-surface); font-weight: 600; }
  .trail { display: flex; flex-direction: column; align-items: center; gap: 4px; }
  .avatar { margin-top: 8px; }

  .stage { position: relative; flex: 1; min-width: 0; margin: 8px 16px 16px 0; border-radius: 28px; overflow: hidden; background: var(--c-surface-lowest); }
  .docked .stage { margin-right: 0; }
  .content { position: absolute; inset: 0; container: page / inline-size; }
  .page { position: absolute; inset: 0; transform-origin: 50% 40%; }

  .launcher { position: absolute; right: 16px; bottom: 16px; width: 52px; height: 52px; border-radius: 50%; display: grid; place-items: center; z-index: 3; transition: scale .2s var(--ease-emphasized); }
  .launcher:hover { scale: 1.05; }
  .launcher:active { scale: .96; }
  .aurora { position: absolute; inset: 0; border-radius: inherit; padding: 1.5px; background: conic-gradient(from 200deg, var(--c-tertiary), var(--c-primary), var(--c-tertiary-container), var(--c-tertiary)); mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0); opacity: .7; }

  .panel { flex: none; width: 380px; margin: 8px 16px 16px 8px; animation: slide .4s var(--ease-emphasized); }
  @keyframes slide { from { opacity: 0; translate: 24px 0; } }

  .dock { display: none; }
  .full .rail { display: none; }
  .full .stage { margin: 0; border-radius: 0; }

  /* The app's compact size class: content edge to edge, the dock floating at the bottom. */
  @container rp (width < 600px) {
    .rail { display: none; }
    .stage { margin: 0; border-radius: 0; }
    .launcher { display: none; }
    .panel { position: absolute; inset: auto 0 0 0; width: auto; height: 82%; margin: 0; z-index: 5; animation-name: rise; }
    @keyframes rise { from { translate: 0 40px; opacity: 0; } }
    .dock { display: flex; position: absolute; left: 16px; right: 16px; bottom: 12px; gap: 10px; z-index: 4; align-items: center; }
    .bar { position: relative; flex: 1; display: flex; height: 64px; border-radius: 999px; padding: 4px; }
    .bar button { position: relative; flex: 1; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 2px; color: var(--c-on-surface-variant); border-radius: 999px; }
    .bar button.sel { color: var(--c-on-secondary-container); }
    .lens { position: absolute; top: 4px; left: 4px; bottom: 4px; width: calc((100% - 8px) / 5); border-radius: 999px; background: var(--c-secondary-container); transition: translate .4s var(--ease-emphasized); }
    .botbtn { flex: none; width: 64px; height: 64px; border-radius: 50%; display: grid; place-items: center; }
  }
  @container rp (width < 600px) {
    .full .dock { display: none; }
  }
  @container rp (width >= 600px) and (width < 840px) {
    .docked .stage { display: none; }
    .panel { flex: 1; width: auto; margin-left: 0; }
  }
</style>
