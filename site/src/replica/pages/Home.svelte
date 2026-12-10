<script lang="ts">
  // The home dashboard (app/lib/features/home/home_page.dart and dashboard_grid.dart):
  // tiles on four columns (two on narrow windows), placed densely and moved on a spring.
  // The greeting's button, holding or right-clicking a tile starts editing: tiles jiggle,
  // drag into a new order while the others make way, lose a badge to be removed, take
  // another size from the corner chip; the floating bar adds tiles, resets and finishes.
  import { tick } from 'svelte';
  import { fade, fly } from 'svelte/transition';
  import Icon from '../../components/Icon.svelte';
  import Greeting from '../home/Greeting.svelte';
  import Quote from '../home/Quote.svelte';
  import Canvases from '../home/Canvases.svelte';
  import Continue from '../home/Continue.svelte';
  import UpNext from '../home/UpNext.svelte';
  import DownloadsTile from '../home/DownloadsTile.svelte';
  import Quick from '../home/Quick.svelte';
  import Activity from '../home/Activity.svelte';
  import Courses from '../home/Courses.svelte';
  import { shapeD, type Shape } from '../shapes';
  import { use } from '../state.svelte';
  import { DEFAULT_TILES, MODULES, ORDER, columnsFor, fit, formOf, place, same, type Module, type Size, type Slot, type Tile } from '../dash';

  const r = use();
  const t = r.text;
  const d = t.dash;
  const GAP = 12;
  let pageW = $state(0);
  let gridW = $state(0);
  let scroller: HTMLDivElement;
  let grid = $state<HTMLDivElement>();
  const compact = $derived(pageW > 0 && pageW < 600);
  const cols = $derived(columnsFor(gridW));
  const cellH = $derived(compact ? 120 : 128);
  const colW = $derived((gridW - GAP * (cols - 1)) / cols);

  // The order shown while a tile is dragged, before it is dropped.
  let preview = $state<Tile[] | null>(null);
  const order = $derived(preview ?? r.tiles);
  const slots = $derived(place(order.map((x) => x.size), cols));
  const rows = $derived(slots.reduce((n, s) => Math.max(n, s.row + s.h), 0));
  const height = $derived(rows ? rows * (cellH + GAP) - GAP : 0);
  const rect = (s: Slot) => ({ x: s.col * (colW + GAP), y: s.row * (cellH + GAP), w: s.w * colW + (s.w - 1) * GAP, h: s.h * cellH + (s.h - 1) * GAP });
  const title = (m: Module) => d.modules[m][0];
  const sizeLabel = (s: Size) => d.sizes[formOf(s)];

  function edit(on: boolean) {
    if (r.editing === on) return;
    r.editing = on;
    menu = null;
  }
  function save(next: Tile[]) { r.tiles = next; }

  // Drag: the tile follows the pointer as a lifted ghost; the tile it is over gives up
  // its place, over a free cell it goes to the end. After a move the one under the
  // pointer must change before the next, so reflowed sizes don't trade places back.
  let drag = $state<{ m: Module; x: number; y: number; w: number; h: number; dx: number; dy: number } | null>(null);
  let press: { m: Module; x: number; y: number; id: number; timer?: number; start?: () => void } | null = null;
  let lastHover: Module | null = null;
  let settling = 0;
  let pending: (() => void) | null = null;

  function local(e: PointerEvent) {
    const b = grid!.getBoundingClientRect();
    const k = b.width / grid!.offsetWidth || 1;
    return { x: (e.clientX - b.left) / k, y: (e.clientY - b.top) / k };
  }
  function down(e: PointerEvent, m: Module, i: number) {
    if (e.button !== 0 || (e.target as HTMLElement).closest('.badge, .chip')) return;
    const p = local(e);
    press = { m, x: p.x, y: p.y, id: e.pointerId };
    if (!r.editing) {
      press.timer = window.setTimeout(() => { if (press) { edit(true); press = null; } }, 500);
      return;
    }
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    const start = () => {
      if (!press || drag) return;
      const rc = rect(slots[i]);
      drag = { m, x: rc.x, y: rc.y, w: rc.w, h: rc.h, dx: press.x - rc.x, dy: press.y - rc.y };
      lastHover = m;
      preview = [...r.tiles];
    };
    // A mouse drags at once; touch holds briefly first, as LongPressDraggable.
    if (e.pointerType === 'mouse') press.start = start;
    else press.timer = window.setTimeout(start, 150);
  }
  function move(e: PointerEvent) {
    if (!press || e.pointerId !== press.id) return;
    const p = local(e);
    if (!r.editing) { if (Math.hypot(p.x - press.x, p.y - press.y) > 8) cancel(); return; }
    if (!drag) {
      if (Math.hypot(p.x - press.x, p.y - press.y) > 6) press.start?.();
      if (!drag) return;
    }
    drag.x = p.x - drag.dx;
    drag.y = p.y - drag.dy;
    hover(drag.x + drag.w / 2, drag.y + drag.h / 2);
  }
  function hover(x: number, y: number) {
    if (!drag || !preview) return;
    const col = Math.min(cols - 1, Math.max(0, Math.floor(x / (colW + GAP))));
    const row = Math.max(0, Math.floor(y / (cellH + GAP)));
    const cur = preview;
    const sl = place(cur.map((c) => c.size), cols);
    let over = sl.findIndex((s) => col >= s.col && col < s.col + s.w && row >= s.row && row < s.row + s.h);
    if (over < 0) over = cur.length - 1;
    const hovered = cur[over].module;
    if (hovered === lastHover) return;
    if (settling > performance.now()) { pending = () => hover(x, y); return; }
    lastHover = hovered;
    if (hovered === drag.m) return;
    const from = cur.findIndex((c) => c.module === drag!.m);
    const next = [...cur];
    next.splice(over, 0, next.splice(from, 1)[0]);
    preview = next;
    lastHover = drag.m;
    settling = performance.now() + 150;
    setTimeout(() => { const f = pending; pending = null; if (drag) f?.(); }, 160);
  }
  function up(e: PointerEvent) {
    if (!press || e.pointerId !== press.id) return;
    if (drag && preview) save(preview);
    cancel();
  }
  function cancel() {
    if (press?.timer) clearTimeout(press.timer);
    press = null;
    drag = null;
    preview = null;
    pending = null;
    lastHover = null;
  }

  // The size chip's menu: the module's sizes, each as the block it takes on the grid.
  let menu = $state<{ i: number; x: number; y: number } | null>(null);
  function openMenu(e: MouseEvent, i: number) {
    const b = (e.currentTarget as HTMLElement).getBoundingClientRect();
    const s = scroller.getBoundingClientRect();
    const k = s.width / scroller.offsetWidth || 1;
    menu = { i, x: (b.right - s.left) / k, y: (b.top - s.top) / k + scroller.scrollTop };
  }
  const sizesFor = (tile: Tile) => MODULES[tile.module].sizes.filter((s) => s.w <= cols || same(s, tile.size));
  function resize(i: number, s: Size) {
    menu = null;
    if (same(r.tiles[i].size, s)) return;
    save(r.tiles.map((x, j) => (j === i ? { module: x.module, size: s } : x)));
  }

  // Adding, resetting and the snackbar that can undo a reset.
  let adding = $state(false);
  let snack = $state<{ text: string; undo?: () => void } | null>(null);
  let snackTimer = 0;
  const missing = $derived(ORDER.filter((m) => !r.tiles.some((x) => x.module === m)));
  async function add(m: Module, size = MODULES[m].sizes[0]) {
    adding = false;
    save([...r.tiles, { module: m, size }]);
    await tick();
    scroller.scrollTo({ top: scroller.scrollHeight, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  }
  function reset() {
    const before = r.tiles;
    save(DEFAULT_TILES);
    clearTimeout(snackTimer);
    snack = { text: d.edit.wasReset, undo: () => save(before) };
    snackTimer = window.setTimeout(() => (snack = null), 4000);
  }
  const shapes: Shape[] = ['cookie6', 'clover4', 'cookie9', 'sunny'];
  const ghostShape = shapeD('cookie9', 0, 0, 48, 48);
</script>

<svelte:window onkeydown={(e) => { if (e.key === 'Escape' && r.editing) { if (menu) menu = null; else if (adding) adding = false; else edit(false); } }} />

{#snippet glyph(s: Size, sel = false)}
  {@const f = fit(s, cols)}
  {@const gw = 9}
  <svg class="glyph" width={cols * 9 + (cols - 1) * 2} height="20" aria-hidden="true">
    {#each [0, 1] as row}{#each Array(cols) as _, c}<rect x={c * (gw + 2)} y={row * 11} width={gw} height="9" rx="2" class="e" />{/each}{/each}
    <rect x="0" y="0" width={f.w * gw + (f.w - 1) * 2} height={f.h * 9 + (f.h - 1) * 2} rx="3" class:sel class="f" />
  </svg>
{/snippet}

<div class="home scroll" class:compact bind:this={scroller} bind:clientWidth={pageW} onpointerdown={(e) => { if (menu && !(e.target as HTMLElement).closest('.menu')) menu = null; }}>
  <div class="in">
    <div class="hint" class:show={r.editing}>
      <div class="hi"><Icon name="dashboardCustomize" /><div><p class="ti-l">{d.edit.title}</p><p class="bo-m var">{compact ? d.edit.hintTouch : d.edit.hint}</p></div></div>
    </div>
    {#if !order.length}
      <div class="none"><p class="ti-m">{d.edit.none}</p><button class="btn tonal icon" onclick={() => (adding = true)}><Icon name="add" />{d.edit.add}</button></div>
    {:else}
      <div class="grid" bind:this={grid} bind:clientWidth={gridW} style:height="{height}px" class:editing={r.editing} class:dragging={!!drag}
        onpointermove={move} onpointerup={up} onpointercancel={cancel}>
        {#if gridW}
          {#each order as tile, i (tile.module)}
            {@const rc = rect(slots[i])}
            {@const f = fit(tile.size, cols)}
            <div class="slot" style:translate="{rc.x}px {rc.y}px" style:width="{rc.w}px" style:height="{rc.h}px" role="group" aria-label={title(tile.module)}
              onpointerdown={(e) => down(e, tile.module, i)} oncontextmenu={(e) => { e.preventDefault(); edit(true); }}>
              {#if drag?.m === tile.module}
                <div class="ph"></div>
              {:else}
                <div class="swing" style:animation-delay="{-((i * 0.37) % 1) * 0.9}s">
                  <div class="clip">
                    <div class="body" style:width="{rc.w}px" style:height="{rc.h}px">
                      {#if tile.module === 'greeting'}<Greeting form={formOf(f)} w={rc.w} h={rc.h} onCustomize={() => edit(!r.editing)} />
                      {:else if tile.module === 'quote'}<Quote form={formOf(f)} />
                      {:else if tile.module === 'canvases'}<Canvases form={formOf(f)} h={rc.h} />
                      {:else if tile.module === 'continueWatching'}<Continue form={formOf(f)} w={rc.w} h={rc.h} />
                      {:else if tile.module === 'upNext'}<UpNext form={formOf(f)} w={rc.w} h={rc.h} />
                      {:else if tile.module === 'downloads'}<DownloadsTile form={formOf(f)} />
                      {:else if tile.module === 'quickActions'}<Quick form={formOf(f)} />
                      {:else if tile.module === 'activity'}<Activity form={formOf(f)} w={rc.w} />
                      {:else}<Courses form={formOf(f)} w={rc.w} h={rc.h} />{/if}
                    </div>
                  </div>
                </div>
                <span class="ring"></span>
                <button class="badge" title={r.fmt(d.edit.remove, { t: title(tile.module) })} aria-label={r.fmt(d.edit.remove, { t: title(tile.module) })} tabindex={r.editing ? 0 : -1}
                  onclick={() => save(r.tiles.filter((x) => x.module !== tile.module))}><Icon name="remove" size={18} /></button>
                {#if MODULES[tile.module].sizes.length > 1}
                  <button class="chip la-m" title={d.edit.resize} tabindex={r.editing ? 0 : -1} onclick={(e) => openMenu(e, r.tiles.findIndex((x) => x.module === tile.module))}>
                    <Icon name="aspectRatio" size={16} />{#key `${tile.size.w}${tile.size.h}`}<span class="num" in:fade={{ duration: 200 }}>{tile.size.w} × {tile.size.h}</span>{/key}
                  </button>
                {/if}
              {/if}
            </div>
          {/each}
          {#if drag}
            <div class="ghost" style:translate="{drag.x}px {drag.y}px" style:width="{drag.w}px" style:height="{drag.h}px">
              <span class="gm"><svg viewBox="0 0 48 48" aria-hidden="true"><path d={ghostShape} /></svg><Icon name={MODULES[drag.m].icon} /></span>
              <span class="ti-s">{title(drag.m)}</span>
              {#each r.tiles.filter((x) => x.module === drag!.m) as x}<span class="la-s">{sizeLabel(x.size)} · {x.size.w} × {x.size.h}</span>{/each}
            </div>
          {/if}
        {/if}
      </div>
    {/if}
    <div class="tail" style:height="{(r.editing ? 128 : 64) + (compact ? 88 : 0)}px"></div>
  </div>

  {#if menu}
    {@const tile = r.tiles[menu.i]}
    <div class="menu" style:left="{menu.x}px" style:top="{menu.y}px" transition:fade={{ duration: 120 }}>
      {#each sizesFor(tile) as s}
        <button class="mi st" class:on={same(s, tile.size)} onclick={() => resize(menu!.i, s)}>{@render glyph(s, same(s, tile.size))}<span class="bo-l">{sizeLabel(s)}</span><span class="la-m var num">{s.w} × {s.h}</span></button>
      {/each}
    </div>
  {/if}
</div>

<div class="bar" class:show={r.editing} class:compact inert={!r.editing}>
  {#if compact}
    <button class="tb" title={d.edit.add} aria-label={d.edit.add} disabled={!missing.length} onclick={() => (adding = true)}><Icon name="add" /></button>
  {:else}
    <button class="btn tonal icon" disabled={!missing.length} onclick={() => (adding = true)}><Icon name="add" />{d.edit.add}</button>
  {/if}
  <button class="ib st" title={compact ? d.edit.dock : d.edit.rail} aria-label={compact ? d.edit.dock : d.edit.rail}><Icon name={compact ? 'callToAction' : 'viewSidebar'} /></button>
  <button class="ib st" title={d.edit.reset} aria-label={d.edit.reset} onclick={reset}><Icon name="restartAlt" /></button>
  <button class="btn filled icon" onclick={() => edit(false)}><Icon name="check" />{d.edit.done}</button>
</div>

{#if snack}
  <div class="snack bo-m" class:compact transition:fly={{ y: 16, duration: 250 }}>{snack.text}{#if snack.undo}<button class="la-l" onclick={() => { snack?.undo?.(); snack = null; }}>{d.edit.undo}</button>{/if}</div>
{/if}

{#if adding}
  <div class="scrim" transition:fade={{ duration: 200 }} onclick={() => (adding = false)} role="presentation"></div>
  <div class="sheet" class:compact role="dialog" aria-modal="true" aria-label={d.edit.add} transition:fly={{ y: compact ? 200 : 24, duration: 300 }}>
    {#if compact}<span class="handle"></span>{/if}
    <h2 class="hl-s">{d.edit.add}</h2>
    {#if !missing.length}
      <p class="bo-m all">{d.edit.allShown}</p>
    {:else}
      <ul>
        {#each missing as m, i}
          <li>
            <div class="am st" role="button" tabindex="0" onclick={() => add(m)} onkeydown={(e) => e.key === 'Enter' && add(m)}>
              <span class="ams"><svg viewBox="0 0 44 44" aria-hidden="true"><path d={shapeD(shapes[i % 4], 0, 0, 44, 44)} /></svg><Icon name={MODULES[m].icon} /></span>
              <span class="amt">
                <span class="ti-s">{title(m)}</span><span class="bo-s var">{d.modules[m][1]}</span>
                <span class="gs">{#each MODULES[m].sizes.filter((s) => s.w <= cols) as s}<button class="gb" title={sizeLabel(s)} aria-label={sizeLabel(s)} onclick={(e) => { e.stopPropagation(); add(m, s); }}>{@render glyph(s)}</button>{/each}</span>
              </span>
              <Icon name="addCircleOutline" class="plus" />
            </div>
          </li>
        {/each}
      </ul>
    {/if}
  </div>
{/if}

<style>
  .home { position: absolute; inset: 0; }
  .in { max-width: 1280px; margin: 0 auto; padding: 60px 24px 0; }
  .compact .in { padding: 16px 16px 0; }

  .hint { display: grid; grid-template-rows: 0fr; transition: grid-template-rows .4s var(--ease-emphasized), margin .4s var(--ease-emphasized); }
  .hint.show { grid-template-rows: 1fr; margin-bottom: 16px; }
  .hint > .hi { overflow: hidden; display: flex; gap: 8px; align-items: flex-start; min-height: 0; }
  .hi > :global(.icon) { color: var(--c-primary); margin-top: 2px; }

  .grid { position: relative; transition: height .4s var(--ease-emphasized); touch-action: pan-y; }
  .grid.editing { touch-action: none; }
  .slot { position: absolute; left: 0; top: 0; transition: translate .5s cubic-bezier(.3, 1.25, .5, 1), width .5s cubic-bezier(.3, 1.25, .5, 1), height .5s cubic-bezier(.3, 1.25, .5, 1); }
  .dragging .slot { transition-duration: .3s; }
  .editing .slot { cursor: grab; }
  .dragging, .dragging .slot { cursor: grabbing; }
  .swing { position: absolute; inset: 0; }
  .editing .swing { animation: jiggle .9s linear infinite; }
  @keyframes jiggle { 0%, 100% { rotate: 0deg; } 25% { rotate: .26deg; } 75% { rotate: -.26deg; } }
  .clip { position: absolute; inset: 0; border-radius: 28px; overflow: hidden; transition: scale .3s var(--ease-emphasized); }
  .editing .clip { scale: .97; pointer-events: none; }
  .body { position: absolute; left: 0; top: 0; }
  .ring { position: absolute; inset: 0; border-radius: 28px; border: 1.5px solid transparent; pointer-events: none; transition: border-color .3s var(--ease-emphasized); }
  .editing .ring { border-color: color-mix(in srgb, var(--c-primary) 35%, transparent); }
  .badge { position: absolute; left: -6px; top: -6px; width: 28px; height: 28px; border-radius: 50%; display: grid; place-items: center; background: var(--c-error-container); color: var(--c-on-error-container); box-shadow: 0 1px 3px rgb(0 0 0 / .25); scale: 0; transition: scale .3s var(--ease-emphasized); z-index: 2; }
  .chip { position: absolute; right: 8px; bottom: 8px; height: 28px; display: inline-flex; align-items: center; gap: 4px; padding: 0 12px 0 8px; border-radius: 999px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); box-shadow: 0 1px 3px rgb(0 0 0 / .25); scale: 0; transform-origin: bottom right; transition: scale .3s var(--ease-emphasized); z-index: 2; }
  .editing .badge, .editing .chip { scale: 1; }
  .ph { position: absolute; inset: 0; border-radius: 28px; background: color-mix(in srgb, var(--c-primary) 6%, transparent); border: 1.5px solid color-mix(in srgb, var(--c-primary) 45%, transparent); }
  .ghost { position: absolute; left: 0; top: 0; z-index: 5; border-radius: 28px; background: var(--c-primary-container); color: var(--c-on-primary-container); box-shadow: 0 12px 28px rgb(0 0 0 / .28); display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; scale: 1.04; pointer-events: none; animation: lift .2s var(--ease-emphasized); }
  @keyframes lift { from { scale: 1; } }
  .ghost .la-s { opacity: .7; }
  .gm { position: relative; width: 48px; height: 48px; display: grid; place-items: center; color: var(--c-on-primary); margin-bottom: 4px; }
  .gm svg { position: absolute; inset: 0; fill: var(--c-primary); }
  .gm :global(.icon) { position: relative; }
  .none { display: flex; flex-direction: column; align-items: center; gap: 12px; padding: 64px 0; }

  .menu { position: absolute; z-index: 6; translate: -100% -100%; min-width: 220px; padding: 8px 0; border-radius: 16px; background: var(--c-surface-container); box-shadow: 0 4px 12px rgb(0 0 0 / .2); }
  .mi { display: flex; align-items: center; gap: 12px; width: 100%; height: 48px; padding: 0 16px; }
  .mi .bo-l { flex: 1; }
  .mi.on .bo-l { color: var(--c-primary); font-weight: 600; }
  .glyph { flex: none; display: block; }
  .glyph .e { fill: var(--c-outline-variant); fill-opacity: .5; }
  .glyph .f { fill: var(--c-secondary); }
  .glyph .f.sel { fill: var(--c-primary); }

  .bar { position: absolute; left: 50%; bottom: 16px; z-index: 6; display: flex; align-items: center; gap: 4px; padding: 8px; border-radius: 999px; background: var(--c-primary-container); color: var(--c-on-primary-container); box-shadow: 0 3px 8px rgb(0 0 0 / .22); translate: -50% 160%; opacity: 0; transition: translate .4s var(--ease-emphasized), opacity .25s; }
  .bar.show { translate: -50% 0; opacity: 1; }
  .bar.compact { left: 12px; bottom: 88px; translate: 0 160%; }
  .bar.compact.show { translate: 0 0; }
  .bar .ib { color: var(--c-on-primary-container); }
  .bar .btn:disabled, .tb:disabled { opacity: .5; }
  .tb { width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: var(--c-secondary-container); color: var(--c-on-secondary-container); }

  .snack { position: absolute; left: 50%; bottom: 88px; translate: -50% 0; z-index: 7; display: flex; align-items: center; gap: 16px; min-height: 48px; padding: 0 8px 0 16px; border-radius: 4px; background: var(--c-inverse-surface); color: var(--c-inverse-on-surface); box-shadow: 0 3px 8px rgb(0 0 0 / .25); white-space: nowrap; }
  .snack.compact { bottom: 156px; }
  .snack button { height: 40px; padding: 0 12px; color: var(--c-inverse-primary); }

  .scrim { position: absolute; inset: 0; z-index: 8; background: rgb(0 0 0 / .32); }
  .sheet { position: absolute; z-index: 9; left: 50%; top: 50%; translate: -50% -50%; width: min(560px, calc(100% - 48px)); max-height: calc(100% - 96px); overflow-y: auto; padding: 16px 24px; border-radius: 28px; background: var(--c-surface-low); box-shadow: 0 8px 24px rgb(0 0 0 / .3); }
  .sheet.compact { top: auto; bottom: 0; translate: -50% 0; width: 100%; max-height: 80%; border-radius: 28px 28px 0 0; padding-top: 8px; }
  .handle { display: block; width: 32px; height: 4px; border-radius: 2px; background: var(--c-on-surface-variant); opacity: .4; margin: 8px auto 16px; }
  .sheet h2 { margin-bottom: 12px; }
  .sheet ul { display: flex; flex-direction: column; gap: 8px; }
  .all { padding: 24px 0; text-align: center; }
  .am { display: flex; align-items: center; gap: 12px; padding: 12px; border-radius: 16px; background: var(--c-surface-high); cursor: pointer; }
  .ams { position: relative; width: 44px; height: 44px; display: grid; place-items: center; flex: none; color: var(--c-on-secondary-container); }
  .ams svg { position: absolute; inset: 0; fill: var(--c-secondary-container); }
  .ams :global(.icon) { position: relative; }
  .amt { flex: 1; min-width: 0; display: flex; flex-direction: column; }
  .gs { display: flex; flex-wrap: wrap; gap: 4px; margin-top: 8px; }
  .gb { padding: 6px; border-radius: 8px; background: var(--c-surface-highest); }
  .gb:hover { background: color-mix(in srgb, var(--c-primary) 14%, var(--c-surface-highest)); }
  .am :global(.plus) { color: var(--c-primary); }

  @media (prefers-reduced-motion: reduce) { .editing .swing { animation: none; } .slot { transition: none; } }
</style>
