<script lang="ts">
  import Icon from '../../components/Icon.svelte';
  import CourseArt from '../CourseArt.svelte';
  import { courseById } from '../courses';
  import { use } from '../state.svelte';

  const r = use();
  const t = r.text;
  const id = r.route.course ?? 'cv';
  const c = courseById(id);
  const [name, teacher] = r.course(id);
  const lectures = $derived(id === 'cv' ? t.demo.lectures.map((_, i) => i + 1) : [1, 2, 3, 4]);
  const title = (n: number) => (id === 'cv' ? r.lecture(n) : r.fmt(t.demo.lecture, { n, t: '' }).replace(/ · $/, ''));
</script>

<div class="course k-{id}">
  <div class="appbar"><button class="ib st" aria-label="back" onclick={() => r.back()}><Icon name="arrowBack" /></button><span class="sp"></span><button class="ib st" aria-label="sync"><Icon name="sync" /></button><button class="ib st" aria-label="more"><Icon name="moreVert" /></button></div>
  <div class="body scroll">
    <section class="hero">
      <div class="info">
        <h2 class="hl-m">{name}</h2>
        <p class="bo-m sub">{teacher} · {t.demo.term}</p>
        <div class="stats">
          <span class="la-s"><Icon name="libraryAdd" size={14} />{r.fmt(t.course.stats[0], { n: c.lectures })}</span>
          <span class="la-s"><Icon name="check" size={14} />{r.fmt(t.course.stats[1], { n: c.local })}</span>
          <span class="la-s"><Icon name="trendingUp" size={14} />{r.fmt(t.course.stats[2], { n: Math.round(c.progress * 100) })}</span>
        </div>
        <button class="go st" onclick={() => r.seek(627)}><Icon name="play" size={20} />{t.course.continue} · {r.lecture(5)}</button>
      </div>
      <div class="art"><CourseArt {id} w={300} h={216} /></div>
    </section>

    <h3 class="sh ti-m">{t.course.canvases}<span class="sp"></span><button class="btn text st"><Icon name="add" size={18} />{t.course.newCanvas}</button></h3>
    {#if id === 'cv'}
      <button class="li st" onclick={() => r.push({ page: 'canvas' })}><Icon name="gesture" /><span class="bo-m">{t.demo.canvases[0]}</span></button>
    {/if}
    <div class="li2"><span class="bo-l">{t.course.textNotes}</span><span class="sp"></span><Icon name="noteAdd" /></div>
    <button class="li2 st"><Icon name="folder" /><span class="bo-l">{t.course.files}</span><span class="sp"></span><Icon name="chevronRight" /></button>

    <h3 class="sh ti-m">{r.fmt(t.course.recordings, { n: lectures.length })}<span class="sp"></span><button class="btn text st"><Icon name="arrowUpward" size={18} />{t.course.oldestFirst}</button></h3>
    <ul class="lectures">
      {#each lectures as n}
        <li>
          <button class="lec st" onclick={() => (id === 'cv' && n === 5 ? r.seek(627) : r.seek(600))}>
            <span class="lic"><Icon name="playCircle" /></span>
            <span class="meta"><span class="bo-l ell">{title(n)}</span><span class="bo-s var">{r.fmt(t.course.session, { n })}</span>{#if n < 6}<span class="seen" style:width={n === 5 ? '30%' : '100%'}></span>{/if}</span>
            <span class="ib" aria-hidden="true"><Icon name="download" /></span>
            <span class="pp"><Icon name="play" size={20} /></span>
          </button>
        </li>
      {/each}
    </ul>
  </div>
</div>

<style>
  .course { position: absolute; inset: 0; display: flex; flex-direction: column; }
  .appbar { display: flex; align-items: center; padding: 8px 12px 0 8px; height: 64px; flex: none; }
  .sp { flex: 1; }
  .body { flex: 1; padding: 0 24px 96px; }
  .hero { display: flex; gap: 16px; align-items: stretch; background: color-mix(in srgb, var(--k-primary-container) 55%, var(--c-surface-lowest)); border-radius: 32px; padding: 8px; max-width: 1040px; margin: 0 auto; }
  .info { flex: 1; padding: 24px 24px; display: flex; flex-direction: column; gap: 8px; min-width: 0; }
  .sub { color: var(--k-on-surface-variant); }
  .stats { display: flex; flex-wrap: wrap; gap: 6px; margin-top: 4px; }
  .stats span { display: inline-flex; align-items: center; gap: 4px; padding: 3px 8px; border-radius: 999px; background: color-mix(in srgb, var(--k-primary-container) 80%, transparent); color: var(--k-on-primary-container); }
  .go { margin-top: 16px; align-self: flex-start; height: 40px; padding: 0 20px 0 16px; border-radius: 999px; background: var(--k-primary); color: var(--k-on-primary); display: inline-flex; align-items: center; gap: 8px; font-weight: 600; white-space: nowrap; max-width: 100%; transition: scale .15s var(--ease-emphasized); }
  .go:active { scale: .96; }
  .art { width: 42%; min-height: 200px; border-radius: 26px; overflow: hidden; }
  .sh { display: flex; align-items: center; margin: 24px 0 4px; max-width: 1040px; margin-inline: auto; }
  .sh .btn { color: var(--k-primary); }
  .li, .li2 { display: flex; align-items: center; gap: 16px; width: 100%; max-width: 1040px; margin: 0 auto; height: 48px; padding: 0 16px; border-radius: 12px; color: var(--c-on-surface); }
  .li :global(.icon), .li2 :global(.icon) { color: var(--c-on-surface-variant); }
  .li2 { height: 56px; }
  .lectures { display: flex; flex-direction: column; gap: 4px; max-width: 1040px; margin: 8px auto 0; }
  .lec { display: flex; align-items: center; gap: 12px; width: 100%; padding: 10px 12px 10px 10px; border-radius: 16px; background: var(--c-surface-container); text-align: left; }
  .lic { width: 52px; height: 52px; border-radius: 12px; display: grid; place-items: center; background: var(--k-primary-container); color: var(--k-on-primary-container); flex: none; }
  .meta { flex: 1; display: flex; flex-direction: column; min-width: 0; position: relative; }
  .seen { height: 3px; border-radius: 2px; background: var(--k-primary); margin-top: 4px; max-width: 120px; }
  .pp { width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: var(--k-primary-container); color: var(--k-on-primary-container); flex: none; }
  @container page (width < 640px) {
    .body { padding: 0 12px 104px; }
    .hero { flex-direction: column-reverse; }
    .art { width: 100%; min-height: 150px; height: 150px; }
    .info { padding: 8px 12px 16px; }
  }
</style>
