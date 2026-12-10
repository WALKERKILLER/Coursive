<script lang="ts">
  // How the assistants fit together (docs/architecture.md; decisions 0006, 0017, 0100,
  // 0102, 0106, 0108): every entry point runs in the agent host, the host reaches your
  // data only through the local service, and changes come back as an undo, a proposal
  // card, drafts to review or numbered sources. A scenario walks one request along that
  // path while a packet travels the links measured between the parts it touches.
  import { onMount } from 'svelte';
  import Icon from './Icon.svelte';
  import { shapeD, type Shape } from '../replica/shapes';
  import type { IconName } from '../icons';
  import type { Dict } from '../i18n/en';

  type T = Dict['agents'];
  type Id = keyof T['nodes'];
  type Flow = keyof T['flows'];
  let { t }: { t: T } = $props();

  const LANES: { shape: Shape; nodes: [Id, IconName][] }[] = [
    { shape: 'cookie9', nodes: [['bot', 'smartToy'], ['course', 'school'], ['canvas', 'draw'], ['tasks', 'alarm'], ['mcp', 'cable']] },
    { shape: 'clover4', nodes: [['memory', 'psychology'], ['tools', 'build'], ['plugins', 'extension'], ['models', 'autoAwesome'], ['ledger', 'insights']] },
    { shape: 'softBurst', nodes: [['library', 'localLibrary'], ['evidence', 'factCheck'], ['doc', 'layers'], ['grant', 'shield'], ['vault', 'key']] },
    { shape: 'sunny', nodes: [['undo', 'undo'], ['proposal', 'taskAlt'], ['staged', 'rateReview'], ['cite', 'formatQuote']] },
  ];
  const lane = Object.fromEntries(LANES.flatMap((l, i) => l.nodes.map(([id]) => [id, i]))) as Record<Id, number>;
  // Each step of a scenario is one part; its text is the step with the same index in t.flows.
  const FLOWS: { id: Flow; icon: IconName; path: Id[] }[] = [
    { id: 'ask', icon: 'forum', path: ['course', 'memory', 'tools', 'library', 'evidence', 'models', 'cite'] },
    { id: 'canvas', icon: 'gesture', path: ['canvas', 'tools', 'doc', 'evidence', 'models', 'staged', 'undo'] },
    { id: 'operate', icon: 'bolt', path: ['bot', 'tools', 'undo', 'proposal'] },
    { id: 'remember', icon: 'bedtime', path: ['bot', 'models', 'ledger', 'memory'] },
    { id: 'tasks', icon: 'alarm', path: ['tasks', 'plugins', 'vault', 'library'] },
    { id: 'mcp', icon: 'cable', path: ['mcp', 'grant', 'doc', 'evidence', 'undo'] },
  ];
  const STEP = 2600, HOLD = 3600;

  let fi = $state(0);
  let si = $state(0);
  let playing = $state(true);
  let visible = $state(false);
  let still = $state(false);
  const flow = $derived(FLOWS[fi]);
  const text = $derived(t.flows[flow.id]);

  // Node boxes in the map's coordinates, measured whenever the map changes size.
  type Box = { x: number; y: number; w: number; h: number };
  let root: HTMLElement;
  let map: HTMLDivElement;
  const els: Partial<Record<Id, HTMLElement>> = {};
  let boxes = $state<Partial<Record<Id, Box>>>({});
  let size = $state({ w: 0, h: 0 });
  function measure() {
    const m = map.getBoundingClientRect();
    const next: Partial<Record<Id, Box>> = {};
    for (const [id, el] of Object.entries(els) as [Id, HTMLElement][]) {
      // The centre survives the current node's scale; the size comes from layout.
      const r = el.getBoundingClientRect();
      const w = el.offsetWidth, h = el.offsetHeight;
      next[id] = { x: r.left - m.left + r.width / 2 - w / 2, y: r.top - m.top + r.height / 2 - h / 2, w, h };
    }
    boxes = next;
    size = { w: map.clientWidth, h: map.clientHeight };
  }

  // Across lanes a link leaves one side and enters the other; within a lane it bows
  // out to the right; lanes stacked on a narrow screen join bottom to top.
  function link(a: Id, b: Id) {
    const p = boxes[a], q = boxes[b];
    if (!p || !q) return '';
    const ay = p.y + p.h / 2, by = q.y + q.h / 2, ax = p.x + p.w / 2, bx = q.x + q.w / 2;
    if (Math.abs(bx - ax) > (p.w + q.w) * 0.45) {
      const s = Math.sign(bx - ax);
      const x1 = ax + (s * p.w) / 2, x2 = bx - (s * q.w) / 2, k = Math.max(20, Math.abs(x2 - x1) / 2);
      return `M${x1} ${ay} C${x1 + s * k} ${ay} ${x2 - s * k} ${by} ${x2} ${by}`;
    }
    if (lane[a] === lane[b]) {
      const x = Math.max(p.x + p.w, q.x + q.w), k = Math.min(40, 18 + Math.abs(by - ay) * 0.12);
      return `M${p.x + p.w} ${ay} C${x + k} ${ay} ${x + k} ${by} ${q.x + q.w} ${by}`;
    }
    const s = Math.sign(by - ay);
    const y1 = ay + (s * p.h) / 2, y2 = by - (s * q.h) / 2, k = Math.max(20, Math.abs(y2 - y1) / 2);
    return `M${ax} ${y1} C${ax} ${y1 + s * k} ${bx} ${y2 - s * k} ${bx} ${y2}`;
  }
  const links = $derived(flow.path.slice(1).map((b, i) => link(flow.path[i], b)));
  const at = $derived(flow.path[si]);
  const seen = $derived(new Set(flow.path.slice(0, si + 1)));
  const on = $derived(new Set(flow.path));

  function select(i: number) { fi = i; si = 0; }
  function jump(i: number) { si = i; playing = false; }
  // A part outside the scenario opens the first scenario that passes through it.
  function pick(id: Id) {
    playing = false;
    const here = flow.path.indexOf(id);
    if (here >= 0) { si = here; return; }
    const f = FLOWS.findIndex((x) => x.path.includes(id));
    if (f >= 0) { fi = f; si = FLOWS[f].path.indexOf(id); }
  }

  $effect(() => {
    if (!playing || !visible) return;
    const last = si >= flow.path.length - 1;
    const id = setTimeout(() => {
      if (last) { fi = (fi + 1) % FLOWS.length; si = 0; } else si++;
    }, last ? HOLD : STEP);
    return () => clearTimeout(id);
  });

  onMount(() => {
    still = matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (still) playing = false;
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(map);
    document.fonts?.ready.then(measure);
    const io = new IntersectionObserver(([e]) => (visible = e.isIntersecting), { threshold: 0.3 });
    io.observe(root);
    return () => { ro.disconnect(); io.disconnect(); };
  });

  const begin = (el: SVGAnimationElement) => { el.beginElement(); };
  const bubble = shapeD('cookie6', 0, 0, 40, 40);
</script>

<div class="orch" bind:this={root} style:--step="{STEP}ms">
  <div class="tabs" role="tablist" aria-label={t.scenarios}>
    {#each FLOWS as f, i}
      <button role="tab" aria-selected={i === fi} class:on={i === fi} onclick={() => select(i)}><Icon name={f.icon} size={20} />{t.flows[f.id].name}</button>
    {/each}
  </div>

  <div class="map" bind:this={map}>
    <svg class="wires" width={size.w} height={size.h} aria-hidden="true">
      {#key fi}
        {#each links as d, i}
          <path class="base" {d} />
          <path class="ink" class:done={i < si} {d} pathLength="1" />
        {/each}
      {/key}
      {#if si > 0 && !still && links[si - 1]}
        {#key `${fi}.${si}`}
          <circle class="pk" r="6">
            <animateMotion use:begin begin="indefinite" dur=".9s" fill="freeze" path={links[si - 1]} calcMode="spline" keyTimes="0;1" keyPoints="0;1" keySplines=".2 0 0 1" />
          </circle>
        {/key}
      {/if}
    </svg>
    {#each LANES as l, li}
      <section class="lane" class:gate={li === 3}>
        <header>
          <span class="ls"><svg viewBox="0 0 40 40" aria-hidden="true"><path d={shapeD(l.shape, 0, 0, 40, 40)} /></svg><b>{li + 1}</b></span>
          <div><h3>{t.lanes[li].name}</h3><code>{t.lanes[li].tech}</code></div>
        </header>
        <ul>
          {#each l.nodes as [id, icon]}
            <li>
              <button class="node" bind:this={els[id]} class:off={!on.has(id)} class:lit={seen.has(id)} class:cur={at === id} aria-current={at === id ? 'step' : undefined} onclick={() => pick(id)}>
                <span class="nb"><svg viewBox="0 0 40 40" aria-hidden="true"><path d={bubble} /></svg><Icon name={icon} size={20} /></span>
                <span class="nt"><span class="nn">{t.nodes[id][0]}</span><span class="no">{t.nodes[id][1]}</span></span>
              </button>
            </li>
          {/each}
        </ul>
      </section>
    {/each}
  </div>

  <div class="story">
    <p class="ask"><Icon name={flow.icon} size={20} /><span>{text.prompt}</span></p>
    <div class="tell">
      <div class="ctl">
        <button class="pp" onclick={() => (playing = !playing)} aria-label={playing ? t.pause : t.play} title={playing ? t.pause : t.play}><Icon name={playing ? 'pause' : 'play'} size={20} /></button>
        <ol class="dots">
          {#each flow.path as id, i}
            <li><button class:on={i === si} class:past={i < si} class:run={i === si && playing && visible} onclick={() => jump(i)} aria-label={t.nodes[id][0]}><i></i></button></li>
          {/each}
        </ol>
        <span class="count">{t.of.replace('{n}', String(si + 1)).replace('{m}', String(flow.path.length))}</span>
      </div>
      {#key `${fi}.${si}`}
        <p class="say" aria-live="polite"><b>{t.nodes[at][0]}</b>{text.steps[si]}</p>
      {/key}
    </div>
  </div>

  <ul class="rules">
    {#each t.rules as r}
      <li><span class="ri"><Icon name={r.icon as IconName} size={22} /></span><div><h3>{r.title}</h3><p>{r.body}</p></div></li>
    {/each}
  </ul>
</div>

<style>
  .orch { margin-top: clamp(36px, 5vw, 64px); }

  .tabs { display: flex; flex-wrap: wrap; gap: 8px; padding: 2px; margin: 0 -2px 20px; }
  .tabs button { flex: none; display: inline-flex; align-items: center; gap: 8px; height: 44px; padding: 0 18px 0 14px; border: 1px solid var(--c-outline-variant); border-radius: 999px; background: none; color: var(--c-on-surface-variant); font: inherit; font-size: 15px; font-weight: 500; cursor: pointer; transition: background-color .3s var(--ease-emphasized), color .3s, border-color .3s; }
  .tabs button:hover { color: var(--c-on-surface); border-color: var(--c-outline); }
  .tabs button.on { background: var(--c-primary); border-color: var(--c-primary); color: var(--c-on-primary); }

  .map {
    position: relative; display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: clamp(28px, 3.6vw, 56px);
    padding: clamp(16px, 2.4vw, 32px); border-radius: 40px; border: 1px solid var(--c-outline-variant);
    background: radial-gradient(circle, color-mix(in srgb, var(--c-on-surface) 14%, transparent) 1px, transparent 1.5px) 0 0 / 22px 22px, var(--c-surface-low);
  }
  .wires { position: absolute; left: 0; top: 0; z-index: 1; overflow: visible; pointer-events: none; }
  .wires path { fill: none; stroke-linecap: round; }
  .base { stroke: var(--c-outline); stroke-width: 1.5; stroke-dasharray: 2 6; opacity: .7; }
  .ink { stroke: var(--c-primary); stroke-width: 3; stroke-dasharray: 1 1; stroke-dashoffset: 1; transition: stroke-dashoffset .9s var(--ease-emphasized); filter: drop-shadow(0 0 6px color-mix(in srgb, var(--c-primary) 60%, transparent)); }
  .ink.done { stroke-dashoffset: 0; }
  .pk { fill: var(--c-on-primary-container); stroke: var(--c-primary); stroke-width: 3; filter: drop-shadow(0 0 8px var(--c-primary)); }

  .lane { position: relative; display: flex; flex-direction: column; gap: 14px; padding: 16px 12px 12px; border-radius: 28px; background: color-mix(in srgb, var(--c-surface-high) 70%, transparent); }
  .lane.gate { background: color-mix(in srgb, var(--c-tertiary-container) 38%, transparent); }
  header { display: flex; align-items: center; gap: 12px; padding: 0 4px; }
  .ls { position: relative; width: 40px; height: 40px; flex: none; display: grid; place-items: center; color: var(--c-on-tertiary); font-size: 15px; }
  .ls svg { position: absolute; inset: 0; fill: var(--c-tertiary); }
  .ls b { position: relative; }
  h3 { font-size: 17px; font-weight: 600; line-height: 1.3; }
  code { display: block; margin-top: 2px; font: 500 12px/1.4 ui-monospace, 'SF Mono', 'JetBrains Mono', Menlo, Consolas, monospace; color: var(--c-on-surface-variant); letter-spacing: .02em; }
  .lane ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }

  .node {
    position: relative; z-index: 2; width: 100%; display: flex; align-items: center; gap: 10px; padding: 10px 12px 10px 10px; border: 0; border-radius: 18px;
    background: var(--c-surface-high); color: var(--c-on-surface); font: inherit; text-align: start; cursor: pointer;
    transition: opacity .5s var(--ease-emphasized), background-color .5s var(--ease-emphasized), box-shadow .5s var(--ease-emphasized), scale .5s var(--ease-emphasized), color .5s;
  }
  .node:hover { background: var(--c-surface-highest); }
  .node.off { opacity: .38; }
  .node.lit { background: color-mix(in srgb, var(--c-primary) 16%, var(--c-surface-high)); }
  .node.cur { background: var(--c-primary-container); color: var(--c-on-primary-container); scale: 1.04; box-shadow: 0 0 0 2px var(--c-primary), 0 10px 32px -8px color-mix(in srgb, var(--c-primary) 70%, transparent); }
  .node.cur::after { content: ''; position: absolute; inset: -2px; border-radius: 20px; border: 2px solid var(--c-primary); animation: ping 1.6s var(--ease-decelerate) infinite; pointer-events: none; }
  @keyframes ping { from { opacity: .7; scale: 1; } to { opacity: 0; scale: 1.08 1.3; } }
  .nb { position: relative; width: 40px; height: 40px; flex: none; display: grid; place-items: center; color: var(--c-on-secondary-container); }
  .nb svg { position: absolute; inset: 0; fill: var(--c-secondary-container); transition: rotate .8s var(--ease-emphasized), fill .5s; }
  .nb :global(.icon) { position: relative; }
  .cur .nb { color: var(--c-on-primary); }
  .cur .nb svg { fill: var(--c-primary); rotate: 60deg; }
  .nt { min-width: 0; display: flex; flex-direction: column; }
  .nn { font-size: 15px; font-weight: 600; line-height: 1.3; }
  .no { font-size: 12.5px; line-height: 1.35; color: var(--c-on-surface-variant); }
  .cur .no { color: inherit; opacity: .8; }

  .story { display: grid; grid-template-columns: minmax(0, 5fr) minmax(0, 7fr); gap: 16px 40px; align-items: start; margin-top: 28px; }
  .ask { display: flex; gap: 10px; align-items: flex-start; justify-self: start; padding: 14px 20px 14px 16px; border-radius: 24px 24px 24px 6px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); font-size: 17px; line-height: 1.5; }
  .ask :global(.icon) { margin-top: 2px; }
  .ctl { display: flex; align-items: center; gap: 12px; }
  .pp { width: 40px; height: 40px; flex: none; display: grid; place-items: center; border: 0; border-radius: 50%; background: var(--c-surface-high); color: var(--c-on-surface); cursor: pointer; }
  .pp:hover { background: var(--c-surface-highest); }
  .dots { list-style: none; margin: 0; padding: 0; display: flex; gap: 6px; }
  .dots button { display: block; width: 10px; height: 10px; padding: 0; border: 0; border-radius: 999px; background: var(--c-outline-variant); overflow: hidden; cursor: pointer; transition: width .4s var(--ease-emphasized), background-color .4s; }
  .dots button.past { background: color-mix(in srgb, var(--c-primary) 55%, var(--c-outline-variant)); }
  .dots button.on { width: 36px; background: color-mix(in srgb, var(--c-primary) 30%, var(--c-outline-variant)); }
  .dots i { display: block; height: 100%; width: 0; background: var(--c-primary); }
  .dots .on:not(.run) i { width: 100%; }
  .dots .run i { animation: fill var(--step) linear forwards; }
  @keyframes fill { to { width: 100%; } }
  .count { font-size: 13px; color: var(--c-on-surface-variant); font-variant-numeric: tabular-nums; }
  .say { margin-top: 14px; font-size: clamp(18px, 1.6vw, 22px); line-height: 1.55; color: var(--c-on-surface); animation: say .5s var(--ease-emphasized); }
  .say b { display: block; margin-bottom: 4px; font-size: 14px; font-weight: 600; color: var(--c-primary); }
  @keyframes say { from { opacity: 0; translate: 0 8px; } }

  .rules { list-style: none; margin: clamp(48px, 6vw, 80px) 0 0; padding: 0; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; }
  .rules li { display: flex; gap: 16px; padding: 24px; border-radius: 28px; background: var(--c-surface-container); }
  .ri { width: 44px; height: 44px; flex: none; border-radius: 14px; display: grid; place-items: center; background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .rules h3 { margin-bottom: 6px; }
  .rules p { font-size: 15px; line-height: 1.6; color: var(--c-on-surface-variant); }

  @media (max-width: 1040px) {
    .map { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .rules { grid-template-columns: 1fr; }
  }
  /* Phones: lanes stack and the story rides along at the bottom of the screen. */
  @media (max-width: 640px) {
    .tabs { flex-wrap: nowrap; overflow-x: auto; scrollbar-width: none; }
    .map { grid-template-columns: 1fr; gap: 20px; border-radius: 32px; padding: 12px; }
    .lane { gap: 12px; padding: 14px 10px 10px; }
    .lane ul { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .node { height: 100%; padding: 8px 10px 8px 8px; gap: 8px; }
    .nb { width: 32px; height: 32px; }
    .no { display: none; }
    .story { position: sticky; bottom: 12px; z-index: 3; grid-template-columns: 1fr; gap: 10px; margin-top: 16px; padding: 14px 16px 16px; border-radius: 28px; background: color-mix(in srgb, var(--c-surface-high) 90%, transparent); backdrop-filter: blur(16px); box-shadow: 0 8px 28px rgb(0 0 0 / .4); }
    .ask { padding: 0; background: none; color: var(--c-on-surface-variant); font-size: 14px; }
    .say { margin-top: 10px; font-size: 16px; }
  }
  @media (prefers-reduced-motion: reduce) {
    .ink, .node, .nb svg, .dots button { transition: none; }
    .node.cur::after, .say { animation: none; }
  }
</style>
