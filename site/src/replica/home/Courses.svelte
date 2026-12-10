<script lang="ts">
  // _CoursesTile: how many on a small square, a row of them on a strip, a grid on a large
  // tile, and on a hero banners of their art with the latest one wide.
  import Frame from './Frame.svelte';
  import Link from './Link.svelte';
  import CourseGlyph from './CourseGlyph.svelte';
  import CourseArt from '../CourseArt.svelte';
  import { courseById } from '../courses';
  import { use } from '../state.svelte';
  import { strip, type Form } from '../dash';

  let { form, w, h }: { form: Form; w: number; h: number } = $props();
  const r = use();
  const t = r.text;
  // Most recently studied first.
  const ids = ['cv', 'prob', 'fluid', 'arch', 'aiphys', 'rs', 'audio', 'lab'];
  const dense = $derived(strip(form));
  const scrolls = $derived(dense || form === 'hero');
  const pad = $derived(!scrolls ? [12, 16, 16, 16] : dense ? [8, 0, 12, 12] : [12, 0, 16, 16]);
  const bw = $derived(w - pad[1] - pad[3]);
  const bh = $derived(h - pad[0] - pad[2] - (dense ? 32 : 44));
  const cols = $derived(Math.max(1, Math.floor(bw / 220)));
  const rows = $derived(Math.max(1, Math.floor((bh + 8) / 64)));
  let hover = $state<string | null>(null);
  const open = (id: string) => r.push({ page: 'course', course: id });
</script>

{#snippet all()}<Link label={t.dash.all} onclick={() => r.go('library')} />{/snippet}
{#snippet row(id: string)}
  <button class="rw st" onclick={() => open(id)}><CourseGlyph {id} size={32} /><span class="mt"><span class="ti-s ell">{r.course(id)[0]}</span><span class="bo-s var ell">{r.course(id)[1]}</span></span></button>
{/snippet}

{#if form === 'small'}
  <button class="sm st" onclick={() => r.go('library')}>
    <span class="fan">{#each ids.slice(0, 3).reverse() as id, i}<span class="g" style:left="{(2 - i) * 24}px"><CourseGlyph {id} size={36} /></span>{/each}</span>
    <span class="sp"></span>
    <span class="v num">{ids.length}</span><span class="la-m var ell">{t.dash.termCourses}</span>
  </button>
{:else}
  <Frame icon="schoolOutlined" title={t.dash.termCourses} {dense} {pad} action={all}>
    {#if dense}
      <div class="list" style:gap="8px">{#each ids as id}<div style:width="212px" class="it">{@render row(id)}</div>{/each}</div>
    {:else if form === 'hero'}
      <div class="list" style:gap="12px">
        {#each ids as id, i}
          {@const c = courseById(id)}
          <button class="bn k-{id}" class:lead={i === 0} style:width="{i === 0 ? Math.min(520, bw * 0.46) : 236}px" onpointerenter={() => (hover = id)} onpointerleave={() => (hover = null)} onclick={() => open(id)}>
            <span class="art"><CourseArt {id} w={i === 0 ? 240 : 224} h={i === 0 ? 200 : 110} t={hover === id ? 1 : 0} /></span>
            <span class="info">
              {#if i === 0}<CourseGlyph {id} size={40} t={hover === id ? 1 : 0} /><span class="sp"></span>{/if}
              <span class="{i === 0 ? 'hl-s two-l' : 'ti-s b ell'}">{r.course(id)[0]}</span>
              <span class="bo-s var ell">{r.course(id)[1]} · {t.demo.term}</span>
              <span class="pg"><span class="tr"><i style:width="{c.progress * 100}%"></i></span><span class="la-s var">{r.fmt(t.dash.lectures, { n: c.lectures })}</span></span>
            </span>
          </button>
        {/each}
      </div>
    {:else}
      <div class="grid" style:grid-template-columns="repeat({cols}, minmax(0, 1fr))">{#each ids.slice(0, cols * rows) as id}<div class="cell">{@render row(id)}</div>{/each}</div>
    {/if}
  </Frame>
{/if}

<style>
  .sm { position: absolute; inset: 0; border-radius: 28px; background: var(--c-surface-low); padding: 12px; display: flex; flex-direction: column; text-align: left; }
  .fan { position: relative; height: 40px; }
  .fan .g { position: absolute; top: 0; border-radius: 50%; box-shadow: 0 0 0 2px var(--c-surface-low); }
  .sp { flex: 1; }
  .v { font-size: 28px; line-height: 36px; font-weight: 500; }
  .list { display: flex; height: 100%; overflow-x: auto; scrollbar-width: none; padding-right: 16px; }
  .it { flex: none; height: 100%; }
  .rw { display: flex; align-items: center; gap: 8px; width: 100%; height: 100%; padding: 0 8px; border-radius: 16px; background: var(--c-surface-high); text-align: left; }
  .mt { display: flex; flex-direction: column; min-width: 0; flex: 1; }
  .grid { display: grid; grid-auto-rows: 56px; gap: 8px; }
  .bn { flex: none; height: 100%; padding: 6px; border-radius: 20px; background: var(--c-surface-high); display: flex; flex-direction: column; text-align: left; transition: border-radius .25s var(--ease-emphasized), background-color .25s; }
  .bn:hover { border-radius: 28px; background: color-mix(in srgb, var(--k-primary) 8%, var(--c-surface-high)); }
  .bn.lead { flex-direction: row; }
  .art { flex: 1; min-height: 0; border-radius: 16px; overflow: hidden; display: block; }
  .art :global(svg) { display: block; width: 100%; height: 100%; }
  .info { display: flex; flex-direction: column; gap: 2px; padding: 8px 8px 4px; min-width: 0; }
  .lead .info { flex: 1; padding: 8px 12px 8px 16px; }
  .b { font-weight: 600; }
  .two-l { display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .pg { display: flex; align-items: center; gap: 8px; margin-top: 6px; }
  .lead .pg { margin-top: 10px; }
  .tr { position: relative; flex: 1; height: 4px; border-radius: 4px; background: color-mix(in srgb, var(--k-primary-container) 50%, transparent); overflow: hidden; }
  .tr i { position: absolute; inset: 0 auto 0 0; background: var(--k-primary); border-radius: inherit; }
</style>
