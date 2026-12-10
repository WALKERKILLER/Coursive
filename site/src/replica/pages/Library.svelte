<script lang="ts">
  import Icon from '../../components/Icon.svelte';
  import CourseArt from '../CourseArt.svelte';
  import { COURSES } from '../courses';
  import { emphasized } from '../motion';
  import { use } from '../state.svelte';

  const r = use();
  const t = r.text;
  let q = $state('');
  let hover = $state<string | null>(null);
  // Hovering a card morphs its hero shape (CourseCard's TweenAnimationBuilder, long2, emphasized).
  let morph = $state<Record<string, number>>({});
  let frames: Record<string, number> = {};
  function animate(id: string, to: number) {
    cancelAnimationFrame(frames[id]);
    const from = morph[id] ?? 0, start = performance.now();
    const step = (now: number) => {
      const k = Math.min(1, (now - start) / 500);
      morph[id] = from + (to - from) * emphasized(k);
      if (k < 1) frames[id] = requestAnimationFrame(step);
    };
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) morph[id] = to;
    else frames[id] = requestAnimationFrame(step);
  }
  const shown = $derived(COURSES.filter((c) => !q.trim() || r.course(c.id).join(' ').toLowerCase().includes(q.trim().toLowerCase())));
  const groups = $derived([
    { name: t.library.pinned, items: shown.filter((c) => c.pinned) },
    { name: t.library.term, items: shown.filter((c) => !c.pinned) },
  ].filter((g) => g.items.length));
</script>

<div class="lib scroll">
  <div class="top">
    <label class="search"><Icon name="search" /><input bind:value={q} placeholder={t.library.search} aria-label={t.library.search} /></label>
    <button class="ib st" aria-label="list"><Icon name="viewList" /></button>
  </div>
  <div class="bar2">
    <span class="bo-m var">{r.fmt(t.library.count, { n: shown.length })}</span><span class="sp"></span>
    <button class="btn text st"><Icon name="history" size={18} />{t.library.sort}<Icon name="arrowDownward" size={16} /></button>
    <button class="ib st on" aria-label="grid"><Icon name="gridView" /></button>
  </div>
  {#each groups as g (g.name)}
    <h3 class="gh ti-m">{g.name}<span class="n la-m">{g.items.length}</span><span class="sp"></span><Icon name="expandMore" /></h3>
    <div class="grid">
      {#each g.items as c (c.id)}
        {@const [name, teacher] = r.course(c.id)}
        <button class="cc k-{c.id}" onpointerenter={() => { hover = c.id; animate(c.id, 1); }} onpointerleave={() => { hover = null; animate(c.id, 0); }} onclick={() => r.push({ page: 'course', course: c.id })}>
          <span class="art"><CourseArt id={c.id} w={267} h={134} t={morph[c.id] ?? 0} />
            {#if c.pinned || c.local}<span class="tags">{#if c.pinned}<i><Icon name="pushPin" size={12} /></i>{/if}{#if c.local}<i><Icon name="checklist" size={12} /> {c.local}</i>{/if}</span>{/if}
          </span>
          <span class="body">
            <span class="ti-m ell">{name}</span>
            <span class="bo-s var">{teacher} · {t.demo.term}</span>
            <span class="pr"><span class="track"><i style:width="{c.progress * 100}%"></i></span><span class="la-s var num">{r.fmt(t.library.lectures, { n: c.lectures })}</span></span>
          </span>
        </button>
      {/each}
    </div>
  {:else}
    <div class="empty"><p class="ti-m">{r.fmt(t.library.empty, { q })}</p><button class="btn tonal st" onclick={() => (q = '')}>{t.library.clear}</button></div>
  {/each}
</div>

<style>
  .lib { position: absolute; inset: 0; padding: 12px 16px 96px; }
  .top { display: flex; align-items: center; gap: 12px; }
  .search { flex: 1; height: 56px; border-radius: 999px; background: var(--c-surface-highest); display: flex; align-items: center; gap: 16px; padding: 0 20px; color: var(--c-on-surface-variant); }
  .search input { flex: 1; color: var(--c-on-surface); font-size: 16px; }
  .bar2 { display: flex; align-items: center; gap: 4px; margin: 16px 0 4px 4px; }
  .sp { flex: 1; }
  .gh { display: flex; align-items: center; gap: 8px; margin: 12px 8px 8px 4px; }
  .gh .n { background: var(--c-secondary-container); color: var(--c-on-secondary-container); border-radius: 999px; padding: 0 8px; }
  .gh :global(.icon) { color: var(--c-on-surface-variant); }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 12px; }
  .cc { border-radius: 24px; background: var(--c-surface-high); padding: 4px; text-align: left; display: flex; flex-direction: column; transition: scale .2s var(--ease-emphasized); }
  .cc:active { scale: .98; }
  .art { position: relative; height: 134px; border-radius: 20px; overflow: hidden; display: block; }
  .tags { position: absolute; top: 8px; right: 8px; display: flex; gap: 4px; }
  .tags i { font-style: normal; height: 22px; min-width: 26px; padding: 0 7px; border-radius: 999px; display: inline-flex; align-items: center; justify-content: center; gap: 2px; font-size: 11px; background: rgb(255 255 255 / .75); color: #333; }
  .body { display: flex; flex-direction: column; padding: 12px 12px 10px; gap: 1px; }
  .pr { display: flex; align-items: center; gap: 8px; margin-top: 10px; }
  .track { flex: 1; height: 4px; border-radius: 4px; background: var(--k-primary-container); position: relative; overflow: hidden; }
  .track i { position: absolute; inset: 0 auto 0 0; background: var(--k-primary); border-radius: 4px; }
  .empty { display: grid; justify-items: center; gap: 12px; padding: 64px 0; }
</style>
