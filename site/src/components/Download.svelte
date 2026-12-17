<script lang="ts">
  // Platform cards plus a route picker. Each route is timed by loading the
  // release's small probe image through it; the fastest wins and is remembered
  // for 30 minutes. Approach after YourTJ-HomePage's mirror probe (reimplemented,
  // no code taken): https://github.com/YourTongji/YourTJ-HomePage
  // Version, date and sizes are read again from the `latest` release when the
  // section comes near, so a page built before a release still shows it.
  import { onMount } from 'svelte';
  import { renderSVG } from 'uqr';
  import Icon from './Icon.svelte';
  import { channels, REPO, type Asset, type Mirror, type Platform, type Release } from '../data/assets';
  import type { Dict } from '../i18n/en';
  import type { IconName } from '../icons';

  let { stable, beta, mirrors, t, releasesUrl, locale }: { stable: Release | null; beta: Release | null; mirrors: Mirror[]; t: Dict['download']; releasesUrl: string; locale: string } = $props();

  type Channel = 'stable' | 'beta';

  const KEY = 'coursive.route';
  const CHANNEL_KEY = 'coursive.channel';
  const TTL = 30 * 60 * 1000;
  const order: Platform[] = ['windows', 'macos', 'linux', 'android'];
  const icon: Record<Platform, IconName> = { windows: 'window', macos: 'laptopMac', linux: 'terminal', android: 'android' };
  // The first asset of each platform in this order is its main button.
  const primaryKind: Record<Platform, string[]> = { windows: ['setup'], macos: ['dmg'], linux: ['appimage'], android: ['apk'] };

  let os = $state<Platform | null>(null);
  let route = $state<string>('direct');
  let auto = $state(true);
  let times = $state<Record<string, number | null>>({});
  let testing = $state(false);
  let picking = $state(false);
  let liveStable = $state<Release | null>(null);
  let liveBeta = $state<Release | null>(null);
  let channel = $state<Channel>(stable || !beta ? 'stable' : 'beta');
  let root: HTMLElement;
  const stableRel = $derived(liveStable ?? stable);
  const betaRel = $derived(liveBeta ?? beta);
  // A channel with nothing behind it falls back to the other one rather than
  // showing an empty download section.
  const rel = $derived(channel === 'beta' ? (betaRel ?? stableRel) : (stableRel ?? betaRel));
  const choices = $derived(
    [
      { id: 'stable' as Channel, label: t.channel.stable, release: stableRel },
      { id: 'beta' as Channel, label: t.channel.beta, release: betaRel },
    ].filter((c) => c.release),
  );

  // A phone can scan the Android package from a desktop, so the Android card
  // carries a QR hover card. It is a fixed element moved to <body> so no
  // ancestor's overflow or transform can clip it, and it closes on scroll
  // rather than floating over content it no longer belongs to.
  let fine = $state(false);
  let qrOpen = $state(false);
  let qrBtn: HTMLButtonElement | undefined = $state();
  let qrCard: HTMLElement | undefined;
  let qrSvg = $state('');
  let qrTimer: ReturnType<typeof setTimeout> | undefined;
  const androidMain = $derived(primary('android'));
  const canQr = $derived(fine && !!androidMain);

  function portal(node: HTMLElement) {
    qrCard = node;
    document.body.appendChild(node);
    return {
      destroy() {
        node.remove();
        qrCard = undefined;
      },
    };
  }

  // The card hangs below the button at the width of the card it belongs to, so
  // it covers that card's body evenly instead of cutting a button in half.
  // Wherever that would run off the viewport it moves above, then beside, and
  // it never lands on the button that opened it.
  function place() {
    if (!qrBtn || !qrCard) return;
    const pad = 12, gap = 10;
    const btn = qrBtn.getBoundingClientRect();
    const host = qrBtn.closest('.card')?.getBoundingClientRect() ?? btn;
    qrCard.style.width = `${Math.round(Math.min(host.width, innerWidth - 2 * pad))}px`;
    const c = qrCard.getBoundingClientRect();
    const fits = (left: number, top: number) =>
      left >= pad && top >= pad && left + c.width <= innerWidth - pad && top + c.height <= innerHeight - pad;
    const clear = (left: number, top: number) =>
      top + c.height <= btn.top || top >= btn.bottom || left + c.width <= btn.left || left >= btn.right;
    const clampY = (y: number) => Math.min(Math.max(pad, y), Math.max(pad, innerHeight - c.height - pad));
    const options: [number, number][] = [
      [host.left, btn.bottom + gap],
      [host.left, host.top - c.height - gap],
      [host.left - c.width - gap, clampY(btn.top - 8)],
      [host.right + gap, clampY(btn.top - 8)],
      [btn.left - c.width - gap, clampY(btn.top - 8)],
      [btn.right + gap, clampY(btn.top - 8)],
    ];
    const best = options.find(([x, y]) => fits(x, y) && clear(x, y)) ?? [
      Math.min(Math.max(pad, host.left), Math.max(pad, innerWidth - c.width - pad)),
      Math.min(Math.max(pad, btn.bottom + gap), Math.max(pad, innerHeight - c.height - pad)),
    ];
    qrCard.style.left = `${Math.round(best[0])}px`;
    qrCard.style.top = `${Math.round(best[1])}px`;
  }

  function openQr() {
    clearTimeout(qrTimer);
    if (!canQr) return;
    place();
    qrOpen = true;
  }

  function closeQr(delay = 140) {
    clearTimeout(qrTimer);
    qrTimer = setTimeout(() => (qrOpen = false), delay);
  }

  const byPlatform = (p: Platform) => (rel?.assets ?? []).filter((a) => a.platform === p);
  const primary = (p: Platform) => {
    const all = byPlatform(p);
    const pref = all.filter((a) => primaryKind[p].includes(a.kind));
    return pref.find((a) => a.arch === 'x64' || a.arch === 'arm64-v8a' || a.arch === 'universal') ?? pref[0] ?? all[0];
  };
  const mirror = $derived(mirrors.find((m) => m.id === route) ?? mirrors[0]);
  const via = (url: string) => mirror.template.replace('{url}', url);
  const mb = (n: number) => `${Math.round(n / 1048576)} MB`;
  // A universal build needs no architecture on its button.
  const label = (a: Asset) => (a.arch === 'universal' ? t.kinds[a.kind] : `${t.kinds[a.kind]} · ${t.arch[a.arch as keyof typeof t.arch] ?? a.arch}`);
  const cards = $derived(os ? [os, ...order.filter((p) => p !== os)] : order);
  const date = $derived(rel ? new Date(rel.date).toLocaleDateString(locale === 'en' ? 'en' : locale === 'zh-tw' ? 'zh-TW' : 'zh-CN', { year: 'numeric', month: 'long', day: 'numeric' }) : '');

  function detect(): Platform | null {
    const ua = navigator.userAgent;
    if (/Android/i.test(ua)) return 'android';
    if (/iPhone|iPad|iPod/i.test(ua)) return null;
    if (/Mac/i.test(ua)) return 'macos';
    if (/Win/i.test(ua)) return 'windows';
    if (/Linux|X11/i.test(ua)) return 'linux';
    return null;
  }

  function time(m: Mirror, url: string): Promise<number | null> {
    return new Promise((done) => {
      const img = new Image();
      const start = performance.now();
      const stop = setTimeout(() => finish(null), 6000);
      function finish(v: number | null) {
        clearTimeout(stop);
        img.onload = img.onerror = null;
        img.src = '';
        done(v);
      }
      img.onload = () => finish(Math.round(performance.now() - start));
      img.onerror = () => finish(null);
      img.referrerPolicy = 'no-referrer';
      // A fresh query per window of a minute keeps caches from answering for the route.
      img.src = m.template.replace('{url}', `${url}?probe=${Math.floor(Date.now() / 60000)}`);
    });
  }

  async function test() {
    if (!rel?.probe || testing) return;
    testing = true;
    times = {};
    await Promise.all(mirrors.map(async (m) => (times[m.id] = await time(m, rel!.probe!))));
    testing = false;
    const best = mirrors.filter((m) => times[m.id] != null).sort((a, b) => times[a.id]! - times[b.id]!)[0];
    if (best && auto) {
      route = best.id;
      try { localStorage.setItem(KEY, JSON.stringify({ id: best.id, ms: times[best.id], at: Date.now(), tag: rel.tag })); } catch {}
    }
  }

  // A release older than the one this page was built with would point back in
  // time, so only a newer one for either channel replaces it.
  function apply(s: Release | null, b: Release | null) {
    if (s && (!stable || Date.parse(s.date) >= Date.parse(stable.date))) liveStable = s;
    if (b && (!beta || Date.parse(b.date) >= Date.parse(beta.date))) liveBeta = b;
  }

  async function refresh() {
    const key = 'coursive.release';
    try {
      const hit = JSON.parse(sessionStorage.getItem(key) ?? 'null');
      if (hit && Date.now() - hit.at < 10 * 60 * 1000) return void apply(hit.stable, hit.beta);
    } catch {}
    try {
      const res = await fetch(`https://api.github.com/repos/${REPO}/releases?per_page=30`, { headers: { Accept: 'application/vnd.github+json' } });
      if (!res.ok) return;
      const { stable: s, beta: b } = channels(await res.json());
      apply(s, b);
      sessionStorage.setItem(key, JSON.stringify({ at: Date.now(), stable: liveStable, beta: liveBeta }));
    } catch {}
  }

  function setChannel(id: Channel) {
    channel = id;
    picking = false;
    try { localStorage.setItem(CHANNEL_KEY, id); } catch {}
  }

  // The segmented control is a radiogroup: arrows move the choice and the focus.
  function onChannelKey(e: KeyboardEvent, i: number) {
    const step = e.key === 'ArrowRight' || e.key === 'ArrowDown' ? 1 : e.key === 'ArrowLeft' || e.key === 'ArrowUp' ? -1 : 0;
    if (!step) return;
    e.preventDefault();
    const next = choices[(i + step + choices.length) % choices.length];
    setChannel(next.id);
    const group = (e.currentTarget as HTMLElement).closest('[role="radiogroup"]');
    group?.querySelectorAll<HTMLButtonElement>('[role="radio"]')[choices.indexOf(next)]?.focus();
  }

  function choose(id: string) {
    route = id;
    auto = false;
    picking = false;
    try { localStorage.setItem(KEY, JSON.stringify({ id, manual: true, at: Date.now(), tag: rel?.tag })); } catch {}
  }

  // Shrinking the window to a phone width removes the trigger; the card must
  // not reappear on its own when the window grows again.
  $effect(() => {
    if (!canQr) qrOpen = false;
  });

  // The code follows the release and the chosen mirror, so a scan lands on the
  // same file the button would have downloaded.
  $effect(() => {
    const url = androidMain ? via(androidMain.url) : '';
    qrSvg = url ? renderSVG(url, { border: 2, ecc: 'M' }) : '';
  });

  $effect(() => {
    if (!qrOpen) return;
    const close = () => (qrOpen = false);
    const move = () => place();
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
    const away = (e: PointerEvent) => {
      const node = e.target as Node;
      if (!qrCard?.contains(node) && !qrBtn?.contains(node)) close();
    };
    addEventListener('scroll', close, { capture: true, passive: true });
    addEventListener('resize', move);
    addEventListener('keydown', key);
    addEventListener('pointerdown', away, true);
    return () => {
      removeEventListener('scroll', close, true);
      removeEventListener('resize', move);
      removeEventListener('keydown', key);
      removeEventListener('pointerdown', away, true);
    };
  });

  onMount(() => {
    os = detect();
    const mq = matchMedia('(hover: hover) and (pointer: fine) and (min-width: 640px)');
    const sync = () => (fine = mq.matches);
    sync();
    mq.addEventListener('change', sync);
    let restored = false;
    try {
      const savedChannel = localStorage.getItem(CHANNEL_KEY);
      if ((savedChannel === 'beta' && betaRel) || (savedChannel === 'stable' && stableRel)) channel = savedChannel;
    } catch {}
    try {
      const saved = JSON.parse(localStorage.getItem(KEY) ?? 'null');
      if (saved && mirrors.some((m) => m.id === saved.id) && (saved.manual || (Date.now() - saved.at < TTL && saved.tag === rel?.tag))) {
        route = saved.id;
        auto = !saved.manual;
        if (saved.ms) times = { [saved.id]: saved.ms };
        restored = true;
      }
    } catch {}
    // Ask GitHub and time the routes only once the section is near, so visitors who never scroll here pay nothing.
    const io = new IntersectionObserver((es) => {
      if (es.some((e) => e.isIntersecting)) { io.disconnect(); refresh(); if (!restored) test(); }
    }, { rootMargin: '600px' });
    io.observe(root);
    return () => {
      io.disconnect();
      mq.removeEventListener('change', sync);
    };
  });
</script>

<div class="dl" bind:this={root}>
  {#if rel}
    {#if choices.length > 1}
      <div class="channels" role="radiogroup" aria-label={t.channel.label}>
        {#each choices as c, i (c.id)}
          <button
            role="radio"
            aria-checked={channel === c.id}
            class:sel={channel === c.id}
            tabindex={channel === c.id ? 0 : -1}
            onclick={() => setChannel(c.id)}
            onkeydown={(e) => onChannelKey(e, i)}
          >
            {#if channel === c.id}<Icon name="check" size={18} />{/if}
            <span>{c.label}</span>
            <span class="tag">{c.release!.version}</span>
          </button>
        {/each}
      </div>
    {/if}
    <p class="ver">{t.version.replace('{v}', rel.version).replace('{date}', date)}{#if rel.prerelease}<span class="pre">{t.preview}</span>{/if}</p>
    {#if channel === 'beta' && rel.prerelease}<p class="channel-note">{t.channel.note}</p>{/if}
    <div class="route">
      <span class="chip" aria-live="polite">
        <Icon name="speed" size={18} />
        {#if testing}{t.testing}{:else}{(auto ? t.routeAuto : t.routeManual).replace('{name}', mirror.name)}{#if times[route] != null}<span class="ms">{t.ms.replace('{n}', String(times[route]))}</span>{/if}{/if}
      </span>
      <button class="link" onclick={() => (picking = !picking)} aria-expanded={picking}>{t.change}</button>
    </div>
    {#if picking}
      <div class="picker">
        <p class="help">{t.routeHelp}</p>
        <ul>
          {#each mirrors as m}
            <li><button class:sel={m.id === route} onclick={() => choose(m.id)} disabled={times[m.id] === null}>
              <span class="nm">{m.name}</span>
              <span class="tm">{times[m.id] === null ? t.unavailable : times[m.id] != null ? t.ms.replace('{n}', String(times[m.id])) : ''}</span>
              {#if m.id === route}<Icon name="check" size={18} />{/if}
            </button></li>
          {/each}
        </ul>
        {#if rel.probe}<button class="link" onclick={() => { auto = true; test(); }} disabled={testing}>{t.retest}</button>{/if}
      </div>
    {/if}

    <div class="cards">
      {#each cards as p (p)}
        {@const main = primary(p)}
        {#if main}
          <article class="card" class:mine={p === os}>
            <header>
              <span class="pi"><Icon name={icon[p]} size={26} /></span><h3>{t.platforms[p].name}</h3>
              {#if p === 'android' && canQr}
                <button
                  class="qr"
                  type="button"
                  bind:this={qrBtn}
                  aria-label={t.qrLabel}
                  aria-expanded={qrOpen}
                  onmouseenter={openQr}
                  onmouseleave={() => closeQr()}
                  onfocus={openQr}
                  onblur={() => closeQr()}
                  onclick={() => (qrOpen ? (qrOpen = false) : openQr())}
                ><Icon name="qrCode2" size={20} /></button>
              {/if}
              {#if p === os}<span class="rec">{t.recommended}</span>{/if}
            </header>
            <a class="main" href={via(main.url)} rel="noopener"><Icon name="download" size={20} /><span>{label(main)}</span><span class="sz">{mb(main.size)}</span></a>
            {#if byPlatform(p).length > 1}<details>
              <summary>{t.more.replace('{n}', String(byPlatform(p).length - 1))}<Icon name="expandMore" size={18} /></summary>
              <ul>{#each byPlatform(p).filter((a) => a !== main) as a}<li><a href={via(a.url)} rel="noopener"><span>{label(a)}</span><span class="sz">{mb(a.size)}</span></a></li>{/each}</ul>
            </details>{/if}
            {#if t.platforms[p].note}<p class="note">{t.platforms[p].note}</p>{/if}
          </article>
        {/if}
      {/each}
    </div>
  {:else}
    <p class="note">{t.unavailableRelease}</p>
  {/if}
  <a class="all" href={releasesUrl} rel="noopener">{t.all}<Icon name="northEast" size={18} /></a>

  {#if canQr && qrSvg}
    <div
      class="qr-card"
      class:on={qrOpen}
      use:portal
      role="group"
      aria-label={t.qrTitle}
      onmouseenter={openQr}
      onmouseleave={() => closeQr(220)}
    >
      <div class="qr-plate">{@html qrSvg}</div>
      <p class="qr-title">{t.qrTitle}</p>
      <p class="qr-hint">{t.qrHint}</p>
      {#if androidMain}<p class="qr-file">{androidMain.name}</p>{/if}
    </div>
  {/if}
</div>

<style>
  .dl { display: flex; flex-direction: column; gap: 20px; }
  /* MD3 segmented button: one outlined pill, the chosen segment filled. */
  .channels { align-self: flex-start; display: inline-flex; border: 1px solid var(--c-outline); border-radius: 999px; overflow: hidden; max-width: 100%; }
  .channels button { display: inline-flex; align-items: center; gap: 8px; min-height: 40px; padding: 0 18px; border: 0; background: none; color: var(--c-on-surface); font: inherit; font-size: 14px; font-weight: 500; cursor: pointer; transition: background-color .15s; }
  .channels button + button { border-left: 1px solid var(--c-outline); }
  .channels button:hover:not(.sel) { background: color-mix(in srgb, var(--c-on-surface) 8%, transparent); }
  .channels button.sel { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .channels button:focus-visible { outline: 2px solid var(--c-primary); outline-offset: -2px; }
  .channels .tag { color: var(--c-on-surface-variant); font-variant-numeric: tabular-nums; font-weight: 400; }
  .channels button.sel .tag { color: inherit; opacity: .8; }
  .channel-note { color: var(--c-on-surface-variant); font-size: 14px; line-height: 1.55; margin-top: -8px; }
  .ver { color: var(--c-on-surface-variant); display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
  .pre { font-size: 13px; padding: 2px 10px; border-radius: 999px; background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .route { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
  .chip { display: inline-flex; align-items: center; gap: 8px; height: 36px; padding: 0 14px; border-radius: 10px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); font-size: 14px; font-weight: 500; }
  .ms { font-variant-numeric: tabular-nums; opacity: .75; margin-left: 4px; }
  .link { background: none; border: 0; padding: 4px 2px; color: var(--c-primary); font: inherit; font-size: 14px; font-weight: 500; cursor: pointer; text-decoration: underline; text-underline-offset: 4px; text-decoration-thickness: 1px; }
  .link:disabled { opacity: .5; cursor: default; }
  .picker { border-radius: 24px; background: var(--c-surface-low); padding: 16px; max-width: 520px; }
  .help { color: var(--c-on-surface-variant); font-size: 14px; margin-bottom: 8px; }
  .picker ul { list-style: none; margin: 0 0 8px; padding: 0; }
  .picker li button { width: 100%; display: flex; align-items: center; gap: 12px; padding: 10px 12px; border: 0; border-radius: 12px; background: none; color: var(--c-on-surface); font: inherit; cursor: pointer; text-align: left; transition: background-color .15s; }
  .picker li button:hover:not(:disabled) { background: color-mix(in srgb, var(--c-on-surface) 8%, transparent); }
  .picker li button.sel { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .picker li button:disabled { opacity: .45; cursor: default; }
  .nm { flex: 1; }
  .tm { color: var(--c-on-surface-variant); font-variant-numeric: tabular-nums; font-size: 14px; }
  .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 12px; }
  .card { border-radius: 28px; background: var(--c-surface-low); padding: 20px; display: flex; flex-direction: column; gap: 14px; }
  .card.mine { background: var(--c-primary-container); color: var(--c-on-primary-container); }
  .card header { display: flex; align-items: center; gap: 12px; }
  .card h3 { font-size: 20px; font-weight: 600; flex: 1; }
  .pi { width: 48px; height: 48px; border-radius: 16px; display: grid; place-items: center; background: var(--c-surface-lowest); color: var(--c-primary); }
  .rec { font-size: 12px; font-weight: 600; padding: 3px 10px; border-radius: 999px; background: var(--c-primary); color: var(--c-on-primary); }
  .main { display: flex; align-items: center; gap: 10px; min-height: 48px; padding: 0 18px; border-radius: 999px; background: var(--c-primary); color: var(--c-on-primary); text-decoration: none; font-weight: 500; transition: scale .15s var(--ease-emphasized), box-shadow .2s; }
  .main:hover { box-shadow: 0 2px 8px rgb(0 0 0 / .18); }
  .main:active { scale: .97; }
  .main span:first-of-type { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sz { font-size: 13px; opacity: .8; font-variant-numeric: tabular-nums; white-space: nowrap; }
  details summary { cursor: pointer; font-size: 14px; color: inherit; opacity: .85; list-style: none; display: inline-flex; align-items: center; gap: 2px; padding: 2px 0; }
  details summary::-webkit-details-marker { display: none; }
  details[open] summary :global(.icon) { rotate: 180deg; }
  details ul { list-style: none; margin: 6px 0 0; padding: 0; display: flex; flex-direction: column; gap: 2px; }
  details a { display: flex; justify-content: space-between; gap: 12px; padding: 8px 12px; border-radius: 12px; color: inherit; text-decoration: none; font-size: 14px; }
  details a:hover { background: color-mix(in srgb, currentColor 8%, transparent); }
  .note { font-size: 13px; line-height: 1.55; opacity: .8; }
  .all { align-self: flex-start; display: inline-flex; align-items: center; gap: 6px; color: var(--c-primary); font-weight: 500; text-decoration: none; }
  .all:hover { text-decoration: underline; text-underline-offset: 4px; }

  /* A quiet icon button: the Android card is the only place a scan helps. */
  .qr { width: 36px; height: 36px; display: grid; place-items: center; border: 0; border-radius: 999px; background: none; color: var(--c-on-surface-variant); cursor: pointer; transition: background-color .15s, color .15s; }
  .qr:hover, .qr[aria-expanded="true"] { background: color-mix(in srgb, currentColor 14%, transparent); color: var(--c-on-surface); }
  .qr:focus-visible { outline: 2px solid var(--c-primary); outline-offset: 2px; }
  .card.mine .qr { color: var(--c-on-primary-container); }

  /* Moved to <body> and fixed, so neither an ancestor's overflow nor its
     transform can clip the card, and it never changes the page's layout. */
  .qr-card { position: fixed; inset: auto; z-index: 60; width: 236px; padding: 14px; border-radius: 24px; background: var(--c-surface-high); color: var(--c-on-surface); box-shadow: 0 10px 30px rgb(0 0 0 / .22); visibility: hidden; opacity: 0; transform: translateY(-4px); pointer-events: none; transition: opacity .16s, transform .16s, visibility .16s; }
  .qr-card.on { visibility: visible; opacity: 1; transform: none; pointer-events: auto; }
  .qr-plate { border-radius: 12px; overflow: hidden; background: #fff; line-height: 0; max-width: 240px; margin-inline: auto; box-shadow: 0 0 0 1px var(--c-outline-variant); }
  .qr-plate :global(svg) { display: block; width: 100%; height: auto; }
  .qr-title { margin: 10px 0 2px; font-size: 14px; font-weight: 600; }
  .qr-hint { margin: 0; color: var(--c-on-surface-variant); font-size: 12.5px; line-height: 1.5; }
  .qr-file { margin: 6px 0 0; color: var(--c-on-surface-variant); font-size: 11.5px; word-break: break-all; }

  /* Two segments with versions need the width of the section on a phone. */
  @media (max-width: 520px) {
    .channels { align-self: stretch; display: flex; }
    .channels button { flex: 1; justify-content: center; padding: 0 10px; min-width: 0; }
    .channels button .tag { display: none; }
  }
  @media (pointer: coarse) {
    .channels button { min-height: 48px; }
  }
</style>
