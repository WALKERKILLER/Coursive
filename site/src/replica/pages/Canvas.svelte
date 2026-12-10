<script lang="ts">
  // The study canvas (app/lib/features/study_canvas; docs/study-canvas.md,
  // docs/drawing-controls.md, docs/multimodal-canvas.md): lined paper, glass tool
  // groups, the pen box and the zoom bar around a lecture's cards. The handout's
  // timestamps follow the video card; a selection can be asked about, and the aside
  // card's citations light up the cards they came from.
  import { onDestroy, onMount } from 'svelte';
  import Icon from '../../components/Icon.svelte';
  import Slide from '../Slide.svelte';
  import Bot from '../Bot.svelte';
  import { clock, use } from '../state.svelte';
  import { emphasized } from '../motion';
  import type { IconName } from '../../icons';

  const r = use();
  const t = r.text;
  const c = t.canvas;
  const D = t.demo;
  const END = 5400;

  type Kind = 'video' | 'handout' | 'pdf' | 'excerpt' | 'quiz' | 'aside' | 'note';
  interface Card { id: string; kind: Kind; x: number; y: number; w: number; h: number; title: string; text?: string; at?: number }
  interface Stroke { pts: number[][]; color: string; width: number; alpha: number; under?: boolean }
  interface Link { a: string; b: string; dashed?: boolean }
  type Tool = 'select' | 'hand' | 'pen' | 'eraser' | 'lasso';

  // A slide inside a 440-wide card is drawn at 424 / 640 of its own size.
  const S = 424 / 640;
  const ring = (cx: number, cy: number, rx: number, ry: number) =>
    Array.from({ length: 34 }, (_, i) => { const a = -0.4 + (i / 30) * Math.PI * 2; return [cx + Math.cos(a) * rx * (1 + 0.04 * Math.sin(i)), cy + Math.sin(a) * ry]; });
  let cards = $state<Card[]>([
    { id: 'video', kind: 'video', x: 40, y: 40, w: 440, h: 338, title: c.video },
    { id: 'handout', kind: 'handout', x: 520, y: 40, w: 380, h: 338, title: c.handout.title },
    { id: 'pdf', kind: 'pdf', x: 40, y: 420, w: 440, h: 300, title: c.pdf.title },
    { id: 'excerpt', kind: 'excerpt', x: 940, y: 40, w: 280, h: 178, title: c.excerpt.title, text: D.transcript[3].text, at: c.excerpt.at },
    { id: 'quiz', kind: 'quiz', x: 940, y: 258, w: 280, h: 262, title: c.quiz.title },
  ]);
  let strokes = $state<Stroke[]>([
    { pts: [[72, 512], [130, 511], [190, 513], [236, 512]], color: '#f6c945', width: 16, alpha: 0.45, under: true },
    { pts: ring(48 + 452 * S, 468 + 184 * S, 44, 20), color: '#e0475a', width: 2.6, alpha: 1 },
    { pts: [[372, 668], [356, 650], [352, 632], [356, 616]], color: '#e0475a', width: 2.4, alpha: 1 },
    { pts: [[346, 626], [356, 614], [366, 624]], color: '#e0475a', width: 2.4, alpha: 1 },
  ]);
  let links = $state<Link[]>([{ a: 'video', b: 'handout' }, { a: 'handout', b: 'excerpt' }, { a: 'pdf', b: 'quiz' }]);
  let ink = $state({ x: 376, y: 690, text: c.pdf.ink });

  let tool = $state<Tool>('select');
  let pen = $state(0);
  const COLORS = ['#233046', '#5b4fd6', '#e0475a', '#7a5a44', '#9a5bd0', '#1e7fd8', '#1e8f83', '#f6c945', '#f08a3c', '#ffffff'];
  const WIDTHS = [1, 3, 6];
  let color = $state(COLORS[0]);
  let width = $state(1);
  let cam = $state({ x: 0, y: 0, z: 1 });
  let W = $state(0), H = $state(0);
  let view: HTMLElement;
  let sel = $state<string[]>([]);
  let live = $state<number[][] | null>(null);
  let lasso = $state<number[][] | null>(null);
  let shelf = $state(false);
  let engaged = false;
  let flash = $state('');

  // Undo and redo cover cards, ink and links, like the canvas's own history.
  type Snap = { cards: Card[]; strokes: Stroke[]; links: Link[] };
  let past = $state<Snap[]>([]), future = $state<Snap[]>([]);
  const snap = (): Snap => ({ cards: $state.snapshot(cards), strokes: $state.snapshot(strokes), links: $state.snapshot(links) });
  function commit() { past = [...past.slice(-30), snap()]; future = []; }
  function restore(from: Snap[], to: Snap[]) {
    const s = from.at(-1);
    if (!s) return [from, to];
    const now = snap();
    cards = s.cards;
    strokes = s.strokes;
    links = s.links;
    sel = [];
    return [from.slice(0, -1), [...to, now]];
  }
  const undo = () => ([past, future] = restore(past, future));
  const redo = () => ([future, past] = restore(future, past));

  // Playback: the video card and the handout's timestamps share the lecture clock.
  let tick: ReturnType<typeof setInterval> | undefined;
  function play(on = !r.playing) {
    r.playing = on;
    clearInterval(tick);
    if (on) tick = setInterval(() => (r.time = Math.min(END, r.time + 0.25)), 250);
  }
  const jump = (s: number) => { r.time = s; play(true); };
  onDestroy(() => { clearInterval(tick); r.playing = false; });
  const chapter = $derived(D.chapters.reduce((n, ch, i) => (r.time >= ch.t ? i : n), 0));
  const line = $derived(D.transcript.reduce((l, x) => (r.time >= x.t ? x : l), D.transcript[0]));
  let captions = $state(true);

  // Geometry: the page may be scaled by a device frame, so client distances divide by k.
  function local(e: { clientX: number; clientY: number }) {
    const b = view.getBoundingClientRect();
    const k = b.width / view.clientWidth || 1;
    return { sx: (e.clientX - b.left) / k, sy: (e.clientY - b.top) / k, k };
  }
  function world(e: { clientX: number; clientY: number }) {
    const { sx, sy } = local(e);
    return [(sx - cam.x) / cam.z, (sy - cam.y) / cam.z];
  }
  const byId = (id: string) => cards.find((x) => x.id === id);
  function bounds(list: Card[]) {
    const x = Math.min(...list.map((q) => q.x)), y = Math.min(...list.map((q) => q.y));
    return { x, y, w: Math.max(...list.map((q) => q.x + q.w)) - x, h: Math.max(...list.map((q) => q.y + q.h)) - y };
  }
  const compact = $derived(W > 0 && W < 760);
  const top = $derived(compact ? 116 : 76);
  const bottom = $derived(compact ? 172 : 84);

  let flight = 0;
  function fly(to: { x: number; y: number; z: number }, instant = false) {
    cancelAnimationFrame(flight);
    if (instant || matchMedia('(prefers-reduced-motion: reduce)').matches) return void (cam = to);
    const from = { ...cam }, start = performance.now();
    const step = (now: number) => {
      const p = emphasized(Math.min(1, (now - start) / 480));
      cam = { x: from.x + (to.x - from.x) * p, y: from.y + (to.y - from.y) * p, z: from.z + (to.z - from.z) * p };
      if (p < 1) flight = requestAnimationFrame(step);
    };
    flight = requestAnimationFrame(step);
  }
  function frame(list: Card[], max = 1) {
    const b = bounds(list), pad = compact ? 16 : 48;
    const z = Math.max(0.2, Math.min(max, (W - pad * 2) / b.w, (H - top - bottom) / b.h));
    return { z, x: (W - b.w * z) / 2 - b.x * z, y: top + (H - top - bottom - b.h * z) / 2 - b.y * z };
  }
  const fit = () => fly(frame(cards));
  const focus = (id: string) => { const q = byId(id); if (q) fly(frame([q], compact ? 0.9 : 1)); };
  function zoomAt(f: number, sx = W / 2, sy = H / 2) {
    const z = Math.max(0.2, Math.min(4, cam.z * f));
    cam = { z, x: sx - ((sx - cam.x) * z) / cam.z, y: sy - ((sy - cam.y) * z) / cam.z };
  }
  onMount(() => {
    cam = compact ? frame([cards[0]], 0.82) : frame(cards);
    // The page scrolls past the canvas until you work on it; after that the wheel pans, and ⌘/Ctrl zooms.
    const wheel = (e: WheelEvent) => {
      if (!(engaged || e.ctrlKey || e.metaKey)) return;
      e.preventDefault();
      if (e.ctrlKey || e.metaKey) { const { sx, sy } = local(e); zoomAt(Math.exp(-e.deltaY / 300), sx, sy); }
      else cam = { ...cam, x: cam.x - e.deltaX, y: cam.y - e.deltaY };
    };
    view.addEventListener('wheel', wheel, { passive: false });
    return () => { view.removeEventListener('wheel', wheel); cancelAnimationFrame(flight); };
  });

  // Pointer input on the paper: pan, ink, erase or lasso, by tool.
  let drag: { sx: number; sy: number; cx: number; cy: number; moved: boolean } | null = null;
  function down(e: PointerEvent) {
    engaged = true;
    if (e.button !== 0) return;
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const p = world(e);
    if (tool === 'pen') live = [p];
    else if (tool === 'lasso') lasso = [p];
    else if (tool === 'eraser') { commit(); erase(p); }
    else drag = { sx: e.clientX, sy: e.clientY, cx: cam.x, cy: cam.y, moved: false };
  }
  function move(e: PointerEvent) {
    if (live) live = [...live, world(e)];
    else if (lasso) lasso = [...lasso, world(e)];
    else if (tool === 'eraser' && e.buttons) erase(world(e));
    else if (drag) {
      const { k } = local(e);
      const dx = (e.clientX - drag.sx) / k, dy = (e.clientY - drag.sy) / k;
      if (Math.abs(dx) + Math.abs(dy) > 3) drag.moved = true;
      cam = { ...cam, x: drag.cx + dx, y: drag.cy + dy };
    }
  }
  function up() {
    if (live && live.length > 1) {
      commit();
      const hl = pen === 4;
      strokes = [...strokes, { pts: live, color: hl && color === COLORS[0] ? '#f6c945' : color, width: hl ? 16 : pen === 3 ? width * 2 + 2 : width + 1.2, alpha: hl ? 0.45 : pen === 2 ? 0.8 : 1, under: hl }];
    }
    if (lasso && lasso.length > 2) {
      const poly = lasso;
      sel = cards.filter((q) => inside([q.x + q.w / 2, q.y + q.h / 2], poly)).map((q) => q.id);
    }
    if (drag && !drag.moved && tool === 'select') { sel = []; asking = false; }
    live = lasso = drag = null;
  }
  function inside([x, y]: number[], poly: number[][]) {
    let hit = false;
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const [xi, yi] = poly[i], [xj, yj] = poly[j];
      if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) hit = !hit;
    }
    return hit;
  }
  function erase([x, y]: number[]) {
    const reach = 12 / cam.z;
    strokes = strokes.filter((s) => !s.pts.some(([px, py]) => Math.hypot(px - x, py - y) < reach + s.width / 2));
    if (Math.hypot(ink.x + 50 - x, ink.y - 8 - y) < 50 && ink.text) ink = { ...ink, text: '' };
  }
  const path = (pts: number[][]) => pts.reduce((d, [x, y], i) => {
    if (!i) return `M${x} ${y}`;
    const [px, py] = pts[i - 1];
    return `${d} Q${px} ${py} ${(px + x) / 2} ${(py + y) / 2}`;
  }, '');

  // Cards: a title drag moves a card; with the select tool a tap selects it.
  function grab(q: Card, e: PointerEvent) {
    engaged = true;
    if (tool !== 'select' && tool !== 'hand') return;
    e.stopPropagation();
    const el = e.currentTarget as HTMLElement;
    el.setPointerCapture(e.pointerId);
    if (tool === 'select') sel = [q.id];
    const { k } = local(e);
    const sx = e.clientX, sy = e.clientY, ox = q.x, oy = q.y;
    let first = true;
    el.onpointermove = (ev) => {
      if (first) { commit(); first = false; }
      q.x = ox + (ev.clientX - sx) / k / cam.z;
      q.y = oy + (ev.clientY - sy) / k / cam.z;
    };
    el.onpointerup = () => (el.onpointermove = el.onpointerup = null);
  }
  function edge(a: Card, b: Card) {
    const ac = [a.x + a.w / 2, a.y + a.h / 2], bc = [b.x + b.w / 2, b.y + b.h / 2];
    const side = (q: Card, [x, y]: number[]) => {
      const dx = x - (q.x + q.w / 2), dy = y - (q.y + q.h / 2);
      const s = Math.min(Math.abs(q.w / 2 / (dx || 1e-6)), Math.abs(q.h / 2 / (dy || 1e-6)));
      return [q.x + q.w / 2 + dx * s, q.y + q.h / 2 + dy * s];
    };
    const [x1, y1] = side(a, bc), [x2, y2] = side(b, ac);
    const mx = (x1 + x2) / 2;
    return Math.abs(x2 - x1) > Math.abs(y2 - y1) ? `M${x1} ${y1} C${mx} ${y1} ${mx} ${y2} ${x2} ${y2}` : `M${x1} ${y1} C${x1} ${(y1 + y2) / 2} ${x2} ${(y1 + y2) / 2} ${x2} ${y2}`;
  }

  // The selection's action bar, and the question asked from it.
  const selCards = $derived(sel.map(byId).filter((q): q is Card => !!q));
  const box = $derived(selCards.length ? bounds(selCards) : null);
  const screenBox = $derived(box ? { x: box.x * cam.z + cam.x, y: box.y * cam.z + cam.y, w: box.w * cam.z, h: box.h * cam.z } : null);
  const barAt = $derived.by(() => {
    if (!screenBox) return null;
    const w = Math.min(asking ? 440 : 360, W - 24);
    const above = screenBox.y - 60 > top - 8;
    return { x: Math.max(12, Math.min(W - w - 12, screenBox.x + screenBox.w - w)), y: above ? screenBox.y - 56 : Math.min(H - bottom - 8, screenBox.y + screenBox.h + 8), w };
  });
  let asking = $state(false);
  let question = $state('');
  let withImage = $state(true);
  let reading = $state<string[]>([]);
  let cite = $state<string | null>(null);
  interface Aside { id: string; q: string; shown: number; done: boolean; kept: boolean; from: string[] }
  let asides = $state<Record<string, Aside>>({});
  const parts = c.ask.answer.split(/(\[\d\])/).filter(Boolean);
  const total = parts.reduce((n, p) => n + (/^\[\d\]$/.test(p) ? 1 : p.length), 0);
  function visible(shown: number) {
    const out: { text?: string; n?: number }[] = [];
    let left = shown;
    for (const p of parts) {
      if (left <= 0) break;
      const m = /^\[(\d)\]$/.exec(p);
      if (m) { out.push({ n: +m[1] }); left--; } else { out.push({ text: p.slice(0, left) }); left -= p.length; }
    }
    return out;
  }
  function sourceOf(n: number, from: string[]) {
    const id = ['excerpt', 'handout', 'pdf'][n - 1];
    return byId(id) ? id : from[0];
  }
  // A new card goes beside its source where nothing overlaps: right, below, left, then past everything.
  const free = (x: number, y: number, w: number, h: number) => !cards.some((q) => x < q.x + q.w + 24 && x + w + 24 > q.x && y < q.y + q.h + 24 && y + h + 24 > q.y);
  function place(b: { x: number; y: number; w: number; h: number }, w: number, h: number) {
    for (const [x, y] of [[b.x + b.w + 64, b.y], [b.x, b.y + b.h + 48], [b.x - w - 64, b.y], [b.x + b.w + 64, b.y + b.h + 48]]) if (free(x, y, w, h)) return [x, y];
    const all = bounds(cards);
    return [all.x + all.w + 64, b.y];
  }
  function ask() {
    if (!box) return;
    commit();
    const id = `aside${Object.keys(asides).length + 1}`;
    const from = [...sel];
    const [x, y] = place(box, 340, 340);
    cards = [...cards, { id, kind: 'aside', x, y, w: 340, h: 340, title: question || c.ask.prompt }];
    links = [...links, ...from.map((a) => ({ a, b: id, dashed: true }))];
    asides[id] = { id, q: question || c.ask.prompt, shown: 0, done: false, kept: false, from };
    asking = false;
    sel = [];
    reading = [...from, 'excerpt', 'pdf'].filter((x, i, a) => byId(x) && a.indexOf(x) === i);
    fly(frame([...from.map(byId).filter((q): q is Card => !!q), byId(id)!]));
    setTimeout(() => {
      reading = [];
      const timer = setInterval(() => {
        const a = asides[id];
        if (!a) return clearInterval(timer);
        a.shown = Math.min(total, a.shown + 2);
        if (a.shown >= total) { a.done = true; clearInterval(timer); }
      }, 28);
    }, 1600);
  }
  function keep(a: Aside) {
    const q = byId(a.id);
    if (!q || a.kept) return focus(`${a.id}-kept`);
    commit();
    const [x, y] = place(q, q.w, 168);
    cards = [...cards, { id: `${a.id}-kept`, kind: 'note', x, y, w: q.w, h: 168, title: a.q, text: c.ask.answer.replace(/\[\d\]/g, '') }];
    links = [...links, { a: a.id, b: `${a.id}-kept` }];
    a.kept = true;
  }
  function excerpt() {
    if (!box) return;
    commit();
    const id = `ex${cards.length}`;
    const [x, y] = place(box, 280, 178);
    cards = [...cards, { id, kind: 'excerpt', x, y, w: 280, h: 178, title: c.excerpt.title, text: line.text, at: line.t }];
    links = [...links, { a: sel[0], b: id }];
    sel = [id];
  }
  function link() {
    if (sel.length > 1) { commit(); links = [...links, ...sel.slice(1).map((b) => ({ a: sel[0], b }))]; return; }
    const q = selCards[0];
    if (!q) return;
    const near = cards.filter((o) => o !== q && !links.some((l) => (l.a === q.id && l.b === o.id) || (l.b === q.id && l.a === o.id)))
      .sort((m, n) => Math.hypot(m.x - q.x, m.y - q.y) - Math.hypot(n.x - q.x, n.y - q.y))[0];
    if (near) { commit(); links = [...links, { a: q.id, b: near.id }]; }
  }
  function shoot() { flash = sel.join(); setTimeout(() => (flash = ''), 500); r.assistant = true; }
  function addLine(l: { t: number; text: string }) {
    commit();
    const z = cam.z, id = `ex${cards.length}`;
    cards = [...cards, { id, kind: 'excerpt', x: (W / 2 - cam.x) / z - 140, y: (H / 2 - cam.y) / z - 90, w: 280, h: 178, title: c.excerpt.title, text: l.text, at: l.t }];
    sel = [id];
  }

  let answer = $state<number | null>(null);
  const icons: Record<Kind, IconName> = { video: 'playCircle', handout: 'notes', pdf: 'description', excerpt: 'formatQuote', quiz: 'quiz', aside: 'openInFull', note: 'notes' };
  const groups: { id: Tool | string; icon: IconName; label: string }[][] = [
    [{ id: 'hand', icon: 'pan', label: c.tools.hand }, { id: 'select', icon: 'nearMe', label: c.tools.select }, { id: 'lasso', icon: 'gesture', label: c.tools.pens[6] }],
    [{ id: 'text', icon: 'textFields', label: c.tools.text }, { id: 'image', icon: 'image', label: c.tools.image }],
    [{ id: 'layers', icon: 'layers', label: c.tools.layers }, { id: 'shot', icon: 'screenshot', label: c.tools.shot }],
  ];
  function pick(i: number) {
    pen = i;
    tool = i === 5 ? 'eraser' : i === 6 ? 'lasso' : 'pen';
    sel = [];
  }
  const pct = $derived(Math.round(cam.z * 100));
</script>

<div class="cv" bind:this={view} bind:clientWidth={W} bind:clientHeight={H} style:--lh="{36 * cam.z}px" style:--ly="{cam.y}px" class:compact>
  <div class="paper" role="presentation" class:top={tool === 'pen' || tool === 'eraser' || tool === 'lasso'} class:pen={tool === 'pen'} class:hand={tool === 'hand'} class:erase={tool === 'eraser'} class:lasso={tool === 'lasso'} onpointerdown={down} onpointermove={move} onpointerup={up} onpointercancel={up}></div>

  <div class="world" style:transform="translate({cam.x}px, {cam.y}px) scale({cam.z})">
    <svg class="under" aria-hidden="true"><g transform="translate(4000 4000)">
      {#each links as l}{@const a = byId(l.a)}{@const b = byId(l.b)}{#if a && b}<path d={edge(a, b)} class="link" class:dashed={l.dashed} />{/if}{/each}
      {#each strokes.filter((s) => s.under) as s}<path d={path(s.pts)} stroke={s.color} stroke-width={s.width} stroke-opacity={s.alpha} class="ink hl" />{/each}
    </g></svg>

    {#each cards as q (q.id)}
      <article class="card k-{q.kind}" class:sel={sel.includes(q.id)} class:reading={reading.includes(q.id)} class:cite={cite === q.id} class:flash={flash.includes(q.id)}
        style:left="{q.x}px" style:top="{q.y}px" style:width="{q.w}px" style:height="{q.h}px">
        <header onpointerdown={(e) => grab(q, e)}>
          <Icon name={icons[q.kind]} size={16} />
          <span class="ell la-l">{q.kind === 'aside' ? `${c.ask.aside} · ${q.title}` : q.title}</span>
          {#if q.kind === 'handout'}<span class="mastery la-s">{c.handout.mastery}</span>{/if}
          {#if q.kind === 'pdf'}<span class="la-s var num">{c.pdf.page}</span>{/if}
          <span class="sp"></span>
          <button class="hb" aria-label={c.tools.fit} onpointerdown={(e) => e.stopPropagation()} onclick={() => focus(q.id)}><Icon name="centerFocus" size={16} /></button>
          <button class="hb" aria-label={c.tools.more} onpointerdown={(e) => e.stopPropagation()}><Icon name="moreHoriz" size={16} /></button>
          <Icon name="dragIndicator" size={16} class="grip" />
        </header>
        <div class="body">
          {#if q.kind === 'video'}
            <div class="vid">
              <button class="frame" onclick={() => play()} aria-label={r.playing ? 'pause' : 'play'}>
                <Slide index={chapter} title={D.slides[chapter]} note={D.slideNotes[chapter]} />
                {#if captions}<span class="cc">{line.text}</span>{/if}
              </button>
              <button class="track" aria-label="seek" onclick={(e) => { const b = e.currentTarget.getBoundingClientRect(); r.time = 600 + ((e.clientX - b.left) / b.width) * 120; }}><i style:width="{Math.min(100, ((r.time - 600) / 120) * 100)}%"></i></button>
              <div class="transport">
                <button class="pp" onclick={() => play()} aria-label={r.playing ? 'pause' : 'play'}><Icon name={r.playing ? 'pause' : 'play'} size={20} /></button>
                <span class="num la-l">{clock(r.time)} / 1:30:00</span><span class="sp"></span>
                <span class="speed la-m">1.0×</span>
                <button class="tb" class:off={!captions} onclick={() => (captions = !captions)} aria-label="captions"><Icon name="closedCaption" size={18} /></button>
                <button class="tb" aria-label="bookmark"><Icon name="bookmarkAdd" size={18} /></button>
                <button class="tb" aria-label="fullscreen" onclick={() => r.seek(r.time)}><Icon name="fullscreen" size={18} /></button>
              </div>
            </div>
          {:else if q.kind === 'handout'}
            <div class="md">
              <h4>{c.handout.heading}</h4>
              {#each c.handout.items as it, i}
                {@const next = c.handout.items[i + 1]?.t ?? Infinity}
                <p class="ts-row"><button class="ts num" class:now={r.time >= it.t && r.time < next} onclick={() => jump(it.t)}><Icon name="play" size={12} />{clock(it.t)}</button>{it.text}</p>
              {/each}
              <p class="para">{c.handout.note}<mark>{c.handout.mark}</mark></p>
            </div>
          {:else if q.kind === 'pdf'}
            <div class="pdf"><Slide index={1} title={D.slides[1]} note={D.slideNotes[1]} /></div>
          {:else if q.kind === 'excerpt' || q.kind === 'note'}
            <div class="ex">
              <p class="bo-m">{q.text}</p>
              {#if q.at != null}<span class="src"><button class="ts num" onclick={() => jump(q.at!)}><Icon name="play" size={12} />{clock(q.at)}</button><span class="la-m var ell">{r.lecture(5)}</span></span>{/if}
            </div>
          {:else if q.kind === 'quiz'}
            <div class="qz">
              <p class="ti-s">{c.quiz.q}</p>
              {#each c.quiz.options as o, i}
                <button class="opt" class:right={answer != null && i === c.quiz.answer} class:wrong={answer === i && i !== c.quiz.answer} onclick={() => (answer = i)}><span class="ab">{'ABC'[i]}</span>{o}</button>
              {/each}
              {#if answer != null}<p class="res bo-s" class:good={answer === c.quiz.answer}>{answer === c.quiz.answer ? c.quiz.right : c.quiz.wrong}</p>{/if}
            </div>
          {:else if q.kind === 'aside' && asides[q.id]}
            {@const a = asides[q.id]}
            <div class="as">
              <p class="me bo-m">{a.q}</p>
              {#if !a.shown}<p class="rd la-l">{c.ask.reading}</p>
              {:else}
                <p class="ans bo-m">{#each visible(a.shown) as seg}{#if seg.n}<button class="sup" onpointerenter={() => (cite = sourceOf(seg.n!, a.from))} onpointerleave={() => (cite = null)} onclick={() => focus(sourceOf(seg.n!, a.from))}>{seg.n}</button>{:else}{seg.text}{/if}{/each}</p>
                {#if a.done}<button class="keep la-l" onclick={() => keep(a)}><Icon name="pin" size={16} />{a.kept ? c.ask.kept : c.ask.keep}</button>{/if}
              {/if}
            </div>
          {/if}
        </div>
      </article>
    {/each}

    <svg class="over" aria-hidden="true"><g transform="translate(4000 4000)">
      {#each strokes.filter((s) => !s.under) as s}<path d={path(s.pts)} stroke={s.color} stroke-width={s.width} stroke-opacity={s.alpha} class="ink" />{/each}
      {#if ink.text}<text x={ink.x} y={ink.y} class="hand" transform="rotate(-5 {ink.x} {ink.y})">{ink.text}</text>{/if}
      {#if live}<path d={path(live)} stroke={pen === 4 && color === COLORS[0] ? '#f6c945' : color} stroke-width={pen === 4 ? 16 : pen === 3 ? width * 2 + 2 : width + 1.2} stroke-opacity={pen === 4 ? 0.45 : 1} class="ink" />{/if}
      {#if lasso}<path d="{path(lasso)} Z" class="lasso-path" style:stroke-width="{1.5 / cam.z}px" />{/if}
      {#if box}<rect x={box.x - 6} y={box.y - 6} width={box.w + 12} height={box.h + 12} rx="14" class="selbox" style:stroke-width="{1.5 / cam.z}px" />{/if}
    </g></svg>
  </div>

  {#if barAt}
    <div class="bar glass" role="toolbar" tabindex="-1" style:left="{barAt.x}px" style:top="{barAt.y}px" style:width={asking ? `${barAt.w}px` : 'auto'} onpointerdown={(e) => e.stopPropagation()}>
      {#if asking}
        <Icon name="autoAwesome" size={20} />
        <input bind:value={question} placeholder={c.ask.input} onkeydown={(e) => e.key === 'Enter' && ask()} />
        <button class="img la-m" class:on={withImage} onclick={() => (withImage = !withImage)}>{#if withImage}<Icon name="check" size={16} />{/if}{c.ask.image}</button>
        <button class="hb2" aria-label="send" onclick={ask}><Icon name="arrowUpward" size={20} /></button>
        <button class="hb2" aria-label={t.plugins.close} onclick={() => (asking = false)}><Icon name="close" size={20} /></button>
      {:else}
        <button class="act ask" onclick={() => { asking = true; question = c.ask.prompt; }}><Icon name="autoAwesome" size={18} />{c.actions.ask}</button>
        <button class="act" onclick={excerpt}><Icon name="formatQuote" size={18} /><span>{c.actions.excerpt}</span></button>
        <button class="act" onclick={link}><Icon name="addLink" size={18} /><span>{c.actions.link}</span></button>
        <button class="act" onclick={shoot} aria-label={c.actions.shot}><Icon name="screenshot" size={18} /></button>
      {/if}
    </div>
  {/if}

  {#if shelf}
    <aside class="shelf glass">
      <p class="ti-s">{c.shelf.title} · {r.lecture(5)}</p>
      <div class="sl scroll">
        {#each D.chapters as ch, i}
          <p class="la-l ch">{ch.title}</p>
          {#each D.transcript.filter((l) => l.t >= ch.t && l.t < (D.chapters[i + 1]?.t ?? Infinity)) as l}
            <div class="ln"><button class="tx bo-s" onclick={() => jump(l.t)}><span class="num">{clock(l.t)}</span>{l.text}</button><button class="hb" aria-label={c.shelf.add} onclick={() => addLine(l)}><Icon name="add" size={18} /></button></div>
          {/each}
        {/each}
      </div>
    </aside>
  {/if}

  <div class="tb-left">
    <button class="cap glass one" aria-label={c.tools.back} onclick={() => r.back()}><Icon name="arrowBack" size={20} /></button>
    <div class="cap glass">
      <button aria-label={c.tools.index}><Icon name="viewSidebar" size={20} /></button>
      <button class:on={shelf} aria-label={c.tools.shelf} onclick={() => (shelf = !shelf)}><Icon name="folder" size={20} /></button>
      <button aria-label={c.tools.chat} onclick={() => (r.assistant = true)}><Icon name="forum" size={20} /></button>
      <button aria-label={c.tools.files}><Icon name="archive" size={20} /></button>
    </div>
  </div>
  <div class="tb-mid cap glass">
    <button aria-label={c.tools.undo} disabled={!past.length} onclick={undo}><Icon name="undo" size={20} /></button>
    <button aria-label={c.tools.redo} disabled={!future.length} onclick={redo}><Icon name="redo" size={20} /></button>
    {#each groups as g}
      <span class="dv"></span>
      {#each g as b}<button class:on={tool === b.id} aria-label={b.label} title={b.label} onclick={() => { if (b.id === 'hand' || b.id === 'select' || b.id === 'lasso') { tool = b.id; if (b.id === 'lasso') pen = 6; } }}><Icon name={b.icon} size={20} /></button>{/each}
    {/each}
  </div>
  <div class="tb-right">
    <span class="saved la-m var">{c.saved}</span>
    <button class="cap glass xc la-l" onclick={() => (r.assistant = true)}><Bot size={22} />{t.assistant.name}</button>
    <button class="cap glass one" aria-label={c.tools.more}><Icon name="moreHoriz" size={20} /></button>
  </div>

  <div class="penbox glass" role="toolbar" tabindex="-1" onpointerdown={(e) => e.stopPropagation()}>
    <button class="pal" aria-label={c.tools.palette}><Icon name="palette" size={22} /></button>
    {#each c.tools.pens as name, i}
      <button class="pn" class:up={(tool === 'pen' || tool === 'eraser' || tool === 'lasso') && pen === i} aria-label={name} title={name} onclick={() => pick(i)}>
        <svg viewBox="0 0 16 40" aria-hidden="true">
          {#if i === 5}<rect x="3" y="6" width="10" height="30" rx="3" fill="#f3b4c0" /><rect x="3" y="24" width="10" height="12" rx="2" fill="#e9e3e6" />
          {:else if i === 6}<path d="M8 4 L11 14 L11 36 L5 36 L5 14 Z" fill="#cfd5df" /><circle cx="8" cy="26" r="3" fill="none" stroke="#5f6b7d" stroke-width="1.4" />
          {:else}
            <path d={i === 4 ? 'M4 10 L12 10 L12 6 L4 8 Z' : 'M8 2 L11 12 L5 12 Z'} fill={i === 2 ? '#3b3b3b' : i === 0 ? '#c9a24b' : (i === 4 ? '#f6d86a' : '#30363f')} />
            <rect x="4" y="12" width="8" height="26" rx="1.5" fill={['#2a2f3a', '#6a5ce0', '#f2c335', '#e0475a', '#f6d86a'][i]} />
            <rect x="4" y="16" width="8" height="3" fill={i === pen ? color : 'rgba(255,255,255,.55)'} />
          {/if}
        </svg>
      </button>
    {/each}
    <span class="dv"></span>
    <div class="colors">
      {#each COLORS as col}<button class="sw" class:on={color === col} style:background={col} aria-label={col} onclick={() => { color = col; if (tool !== 'pen') pick(pen > 4 ? 0 : pen); }}>{#if color === col}<Icon name="check" size={12} />{/if}</button>{/each}
    </div>
    {#each WIDTHS as w}
      <button class="wd" class:on={width === w} aria-label="{w}" onclick={() => { width = w; if (tool !== 'pen') pick(pen > 4 ? 0 : pen); }}><i style:width="{3 + w * 1.6}px" style:height="{3 + w * 1.6}px"></i><span class="la-s">{w}</span></button>
    {/each}
  </div>

  <div class="zoom glass">
    <button aria-label={c.tools.zoomOut} onclick={() => zoomAt(1 / 1.2)}><Icon name="remove" size={18} /></button>
    <span class="la-l num">{pct}%</span>
    <button aria-label={c.tools.zoomIn} onclick={() => zoomAt(1.2)}><Icon name="add" size={18} /></button>
    <button aria-label={c.tools.fit} onclick={fit}><Icon name="fitScreen" size={18} /></button>
  </div>
</div>

<style>
  .cv { position: absolute; inset: 0; overflow: hidden; background-color: var(--c-surface-lowest); }
  :global(.mdui-theme-dark) .cv { background-color: var(--c-surface-low); }
  .paper { position: absolute; inset: 0; touch-action: none; cursor: default;
    background-image: linear-gradient(to bottom, transparent calc(100% - 1px), color-mix(in srgb, var(--c-outline-variant) 55%, transparent) 0);
    background-size: 100% var(--lh); background-position: 0 var(--ly); }
  .paper.top { z-index: 2; }
  .paper.pen { cursor: crosshair; }
  .paper.hand { cursor: grab; }
  .paper.erase { cursor: cell; }
  .paper.lasso { cursor: crosshair; }
  .world { position: absolute; left: 0; top: 0; z-index: 1; transform-origin: 0 0; pointer-events: none; }
  /* Ink and links share the cards' coordinates; the layer reaches 4000 px past the origin each way. */
  .world svg { position: absolute; left: -4000px; top: -4000px; width: 12000px; height: 12000px; max-width: none; }
  .link { fill: none; stroke: var(--c-primary); stroke-width: 1.6; opacity: .45; }
  .link.dashed { stroke-dasharray: 6 6; opacity: .6; }
  .ink { fill: none; stroke-linecap: round; stroke-linejoin: round; }
  .hand { font: 600 26px var(--font-hand); fill: #e0475a; }
  :lang(zh) .hand { font-family: var(--font-hand-han); font-size: 22px; }
  .lasso-path { fill: rgba(var(--mdui-color-primary), .06); stroke: var(--c-primary); stroke-dasharray: 6 5; }
  .selbox { fill: none; stroke: var(--c-primary); stroke-dasharray: 6 5; }

  .card { position: absolute; display: flex; flex-direction: column; border-radius: 14px; background: var(--c-surface-lowest); box-shadow: 0 0 0 1px var(--c-outline-variant), 0 2px 0 color-mix(in srgb, var(--c-outline-variant) 70%, transparent); pointer-events: auto; transition: box-shadow .2s; }
  :global(.mdui-theme-dark) .card { background: var(--c-surface-container); }
  .card.sel { box-shadow: 0 0 0 1.5px var(--c-primary), 0 6px 18px rgb(0 0 0 / .12); }
  .card.cite { box-shadow: 0 0 0 3px var(--c-primary), 0 0 0 8px rgba(var(--mdui-color-primary), .18); }
  .card.flash { animation: flash .5s ease-out; }
  @keyframes flash { 0% { filter: brightness(1.6); } }
  /* Read by the assistant: a colour light running round the edge. */
  .card.reading::before { content: ''; position: absolute; inset: -3px; border-radius: 17px; padding: 3px; background: conic-gradient(from var(--a, 0deg), #7aa7ff, #c48bff, #ff8fb1, #ffc46b, #7aa7ff); mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0); animation: spinA 1.6s linear infinite; }
  @property --a { syntax: '<angle>'; inherits: false; initial-value: 0deg; }
  @keyframes spinA { to { --a: 360deg; } }
  header { flex: none; display: flex; align-items: center; gap: 8px; height: 40px; padding: 0 6px 0 14px; border-bottom: 1px solid var(--c-outline-variant); color: var(--c-on-surface-variant); cursor: grab; touch-action: none; }
  header .ell { color: var(--c-on-surface); }
  .sp { flex: 1; }
  .hb { width: 28px; height: 28px; border-radius: 8px; display: grid; place-items: center; color: var(--c-on-surface-variant); }
  .hb:hover { background: color-mix(in srgb, currentColor 10%, transparent); }
  header :global(.grip) { opacity: .6; }
  .mastery { padding: 1px 8px; border-radius: 999px; background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .body { flex: 1; min-height: 0; overflow: hidden; position: relative; }

  .vid { display: flex; flex-direction: column; height: 100%; background: #111318; border-radius: 0 0 14px 14px; overflow: hidden; }
  .frame { position: relative; display: block; padding: 0 !important; }
  .cc { position: absolute; left: 50%; bottom: 8px; translate: -50% 0; max-width: 88%; padding: 3px 8px; border-radius: 4px; background: rgb(0 0 0 / .72); color: #fff; font-size: 12px; line-height: 16px; text-align: center; }
  .track { display: block; height: 4px; margin: 10px 12px 0; border-radius: 2px; background: rgb(255 255 255 / .28); position: relative; }
  .track i { position: absolute; left: 0; top: 0; bottom: 0; border-radius: 2px; background: #8e7bf0; }
  .transport { display: flex; align-items: center; gap: 8px; padding: 6px 8px 8px; color: #fff; }
  .pp { width: 36px; height: 36px; border-radius: 50%; background: #fff; color: #111; display: grid; place-items: center; }
  .speed { padding: 4px 10px; border-radius: 999px; background: rgb(255 255 255 / .14); }
  .tb { width: 30px; height: 30px; display: grid; place-items: center; border-radius: 8px; }
  .tb.off { opacity: .5; }

  .md { padding: 14px 18px; }
  .md h4 { font-size: 24px; line-height: 32px; font-weight: 500; padding-bottom: 10px; margin-bottom: 10px; border-bottom: 1px solid var(--c-outline); }
  .ts-row { display: flex; align-items: center; gap: 8px; margin: 9px 0; font-size: 14px; }
  .ts { display: inline-flex; align-items: center; gap: 3px; height: 22px; padding: 0 8px 0 5px; border-radius: 999px; background: rgba(var(--mdui-color-primary), .1); color: var(--c-primary); font-size: 12px; flex: none; box-shadow: inset 0 0 0 1px rgba(var(--mdui-color-primary), .35); transition: background-color .2s, color .2s; }
  .ts.now { background: var(--c-primary); color: var(--c-on-primary); box-shadow: none; }
  .para { margin-top: 12px; font-size: 14px; line-height: 22px; color: var(--c-on-surface-variant); }
  mark { background: rgba(246, 201, 69, .45); color: inherit; border-radius: 2px; }
  .pdf { padding: 8px; height: 100%; background: var(--c-surface-high); }
  .pdf :global(.slide) { box-shadow: 0 1px 3px rgb(0 0 0 / .18); }
  .ex { padding: 14px 16px; display: flex; flex-direction: column; gap: 12px; height: 100%; }
  .ex p { border-left: 3px solid var(--c-tertiary); padding-left: 10px; }
  .src { display: flex; align-items: center; gap: 8px; min-width: 0; margin-top: auto; }
  .qz { padding: 12px 14px; display: flex; flex-direction: column; gap: 6px; }
  .qz .ti-s { margin-bottom: 4px; }
  .opt { display: flex; align-items: center; gap: 10px; height: 36px; padding: 0 10px; border-radius: 10px; box-shadow: inset 0 0 0 1px var(--c-outline-variant); font-size: 14px; }
  .opt:hover { background: color-mix(in srgb, var(--c-on-surface) 6%, transparent); }
  .ab { width: 22px; height: 22px; border-radius: 50%; display: grid; place-items: center; font-size: 12px; background: var(--c-surface-high); }
  .opt.right { box-shadow: inset 0 0 0 2px #3f8a5a; background: rgba(63, 138, 90, .1); }
  .opt.wrong { box-shadow: inset 0 0 0 2px var(--c-error); background: color-mix(in srgb, var(--c-error) 8%, transparent); }
  .res { color: var(--c-error); }
  .res.good { color: #3f8a5a; }
  .as { padding: 14px; display: flex; flex-direction: column; gap: 12px; height: 100%; overflow-y: auto; }
  .me { align-self: flex-end; max-width: 90%; padding: 8px 14px; border-radius: 18px; background: var(--c-primary-container); color: var(--c-on-primary-container); }
  .rd { align-self: flex-start; background: linear-gradient(90deg, var(--c-on-surface-variant) 30%, var(--c-primary) 50%, var(--c-on-surface-variant) 70%) 0 0 / 300% 100%; -webkit-background-clip: text; background-clip: text; color: transparent; animation: sweep 1.4s linear infinite; }
  @keyframes sweep { from { background-position: 100% 0; } to { background-position: 0 0; } }
  .ans { line-height: 22px; user-select: text; }
  .sup { display: inline-grid; place-items: center; min-width: 16px; height: 16px; margin: 0 1px; padding: 0 3px; border-radius: 5px; vertical-align: 5px; font-size: 10px; font-weight: 600; background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .sup:hover { background: var(--c-primary); color: var(--c-on-primary); }
  .keep { align-self: flex-end; display: inline-flex; align-items: center; gap: 4px; color: var(--c-primary); padding: 4px 8px; border-radius: 8px; }

  .cap { display: flex; align-items: center; height: 44px; padding: 0 4px; border-radius: 999px; }
  .cap button { width: 36px; height: 36px; border-radius: 999px; display: grid; place-items: center; color: var(--c-on-surface-variant); }
  .cap button:hover:not(:disabled) { background: color-mix(in srgb, currentColor 10%, transparent); }
  .cap button:disabled { opacity: .38; cursor: default; }
  .cap button.on { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .cap.one { width: 44px; justify-content: center; }
  .dv { width: 1px; height: 22px; margin: 0 4px; background: var(--c-outline-variant); flex: none; }
  .tb-left { position: absolute; left: 12px; top: 12px; display: flex; gap: 8px; z-index: 3; }
  .tb-mid { position: absolute; left: 50%; top: 12px; translate: -50% 0; z-index: 3; }
  .tb-right { position: absolute; right: 12px; top: 12px; display: flex; align-items: center; gap: 8px; z-index: 3; }
  .xc { gap: 6px; padding: 0 14px 0 8px; color: var(--c-primary); }
  .saved { margin-right: 4px; }

  .bar { position: absolute; z-index: 4; display: flex; align-items: center; gap: 2px; height: 48px; padding: 0 6px; border-radius: 16px; }
  .act { display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 10px; border-radius: 10px; font-weight: 500; color: var(--c-on-surface); white-space: nowrap; }
  .act:hover { background: color-mix(in srgb, currentColor 8%, transparent); }
  .act.ask { color: var(--c-primary); }
  .bar input { flex: 1; min-width: 0; height: 36px; font-size: 15px; padding: 0 6px; }
  .img { display: inline-flex; align-items: center; gap: 4px; height: 30px; padding: 0 10px; border-radius: 8px; box-shadow: inset 0 0 0 1px var(--c-outline-variant); white-space: nowrap; color: var(--c-on-surface-variant); }
  .img.on { background: var(--c-secondary-container); color: var(--c-on-secondary-container); box-shadow: none; }
  .hb2 { width: 36px; height: 36px; border-radius: 50%; display: grid; place-items: center; flex: none; }
  .hb2:hover { background: color-mix(in srgb, currentColor 10%, transparent); }

  .shelf { position: absolute; left: 12px; top: 68px; bottom: 96px; width: 300px; z-index: 3; border-radius: 24px; padding: 14px 6px 8px 14px; display: flex; flex-direction: column; gap: 8px; animation: shelf .35s var(--ease-emphasized); }
  @keyframes shelf { from { opacity: 0; translate: -12px 0; } }
  .sl { flex: 1; min-height: 0; padding-right: 6px; }
  .ch { color: var(--c-primary); margin: 10px 0 4px; }
  .ln { display: flex; align-items: flex-start; gap: 2px; }
  .ln .tx { flex: 1; text-align: left; padding: 6px 8px; border-radius: 10px; }
  .ln .tx:hover { background: color-mix(in srgb, var(--c-on-surface) 6%, transparent); }
  .ln .num { color: var(--c-primary); margin-right: 6px; }

  .penbox { position: absolute; left: 50%; bottom: 12px; translate: -50% 0; z-index: 3; display: flex; align-items: flex-end; gap: 2px; height: 52px; padding: 0 10px 0 8px; border-radius: 18px; max-width: calc(100% - 200px); overflow-x: auto; scrollbar-width: none; }
  .pal { align-self: center; width: 36px; height: 36px; display: grid; place-items: center; color: var(--c-on-surface-variant); flex: none; }
  .pn { width: 22px; height: 44px; flex: none; display: flex; align-items: flex-end; transition: translate .2s var(--ease-emphasized); }
  .pn svg { width: 16px; height: 40px; margin: 0 auto; }
  .pn.up { translate: 0 -8px; }
  .colors { display: grid; grid-template-columns: repeat(5, 18px); gap: 3px; align-self: center; flex: none; }
  .sw { width: 18px; height: 18px; border-radius: 5px; display: grid; place-items: center; color: #fff; box-shadow: inset 0 0 0 1px rgb(0 0 0 / .12); }
  .sw.on { outline: 2px solid var(--c-primary); outline-offset: 1px; }
  .wd { align-self: center; display: flex; align-items: center; gap: 2px; height: 30px; padding: 0 4px; border-radius: 8px; color: var(--c-on-surface-variant); flex: none; }
  .wd i { display: block; border-radius: 50%; background: var(--c-on-surface); }
  .wd.on { background: var(--c-secondary-container); }
  .zoom { position: absolute; right: 12px; bottom: 12px; z-index: 3; display: flex; align-items: center; gap: 2px; height: 44px; padding: 0 4px; border-radius: 999px; }
  .zoom button { width: 34px; height: 34px; display: grid; place-items: center; border-radius: 50%; color: var(--c-on-surface-variant); }
  .zoom span { min-width: 46px; text-align: center; }

  /* Narrow windows: left and right groups on the first row, the tools on a scrolling second row. */
  .compact .tb-mid { top: 64px; max-width: calc(100% - 24px); overflow-x: auto; scrollbar-width: none; }
  .compact .tb-left .cap:not(.one) button:nth-child(n + 3), .compact .saved, .compact .xc { display: none; }
  .compact .penbox { max-width: calc(100% - 24px); }
  .compact .zoom { display: none; }
  .compact .shelf { top: 116px; bottom: 76px; width: auto; right: 12px; }
</style>
