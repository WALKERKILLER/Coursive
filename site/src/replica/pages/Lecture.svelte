<script lang="ts">
  import { onDestroy, tick } from 'svelte';
  import Icon from '../../components/Icon.svelte';
  import Slide from '../Slide.svelte';
  import { clock, use } from '../state.svelte';

  const r = use();
  const t = r.text;
  const d = t.demo;
  const DURATION = 5400;
  let tab = $state(1);
  let q = $state('');
  let cc = $state(true);
  let notes = $state(true);
  let list = $state<HTMLElement>();
  let timer: ReturnType<typeof setInterval> | undefined;

  const chapter = $derived(Math.max(0, d.chapters.findLastIndex((c) => c.t <= r.time)));
  const current = $derived(d.transcript.findLastIndex((l) => l.t <= r.time));
  const lines = $derived(d.transcript.map((l, i) => ({ ...l, i })).filter((l) => !q.trim() || l.text.toLowerCase().includes(q.trim().toLowerCase())));

  function toggle() {
    r.playing = !r.playing;
    clearInterval(timer);
    if (r.playing) timer = setInterval(() => (r.time = Math.min(DURATION, r.time + 0.25)), 250);
  }
  onDestroy(() => { clearInterval(timer); r.playing = false; });

  function seek(s: number) { r.time = Math.max(0, Math.min(DURATION, s)); }
  function scrub(e: PointerEvent) {
    const el = e.currentTarget as HTMLElement;
    const b = el.getBoundingClientRect();
    const move = (ev: PointerEvent) => seek(((ev.clientX - b.left) / b.width) * DURATION);
    move(e);
    el.setPointerCapture(e.pointerId);
    el.onpointermove = move;
    el.onpointerup = () => (el.onpointermove = null);
  }
  // Keep the spoken line in view inside the panel, without moving the page.
  $effect(() => {
    const i = current; r.seekTick;
    if (tab !== 1 || !list) return;
    tick().then(() => {
      const row = list?.querySelector<HTMLElement>(`[data-i="${i}"]`);
      if (!row || !list) return;
      const top = row.offsetTop - list.clientHeight / 3;
      list.scrollTo({ top, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
    });
  });
  const mark = (text: string) => {
    const k = q.trim();
    if (!k) return [text];
    const at = text.toLowerCase().indexOf(k.toLowerCase());
    return at < 0 ? [text] : [text.slice(0, at), text.slice(at, at + k.length), text.slice(at + k.length)];
  };
</script>

<div class="lec">
  <section class="player">
    <header>
      <button class="ib st" aria-label="back" onclick={() => r.back()}><Icon name="arrowBack" /></button>
      <div class="ttl"><p class="ti-m ell">{r.lecture(5)}</p><p class="bo-s ell">{r.course('cv')[0]}</p></div>
      <button class="ib st" aria-label="add"><Icon name="dashboardCustomize" /></button>
      <button class="ib st" aria-label="panel"><Icon name="viewSidebar" /></button>
    </header>
    <button class="screen" onclick={toggle} aria-label={r.playing ? 'pause' : 'play'}>
      <Slide index={chapter} title={d.slides[chapter]} note={d.slideNotes[chapter]} />
      {#if cc && current >= 0}<span class="cap bo-m">{d.transcript[current].text}</span>{/if}
    </button>
    <footer>
      <button class="chap la-l" onclick={() => (tab = 0)}><span class="num">{chapter + 1}/{d.chapters.length}</span> {d.chapters[chapter].title}<Icon name="chevronRight" size={18} /></button>
      <div class="track" role="slider" tabindex="0" aria-label="seek" aria-valuemin={0} aria-valuemax={DURATION} aria-valuenow={Math.round(r.time)} onpointerdown={scrub}
        onkeydown={(e) => e.key === 'ArrowRight' ? seek(r.time + 10) : e.key === 'ArrowLeft' ? seek(r.time - 10) : null}>
        <span class="rail"><i style:width="{(r.time / DURATION) * 100}%"></i>{#each d.chapters as c}<b style:left="{(c.t / DURATION) * 100}%"></b>{/each}</span>
        <span class="knob" style:left="{(r.time / DURATION) * 100}%"></span>
      </div>
      <div class="ctl">
        <button class="pbtn" onclick={toggle} aria-label={r.playing ? 'pause' : 'play'}><Icon name={r.playing ? 'pause' : 'play'} size={28} /></button>
        <button class="ib st" aria-label="-10s" onclick={() => seek(r.time - 10)}><Icon name="replay10" /></button>
        <button class="ib st" aria-label="+10s" onclick={() => seek(r.time + 10)}><Icon name="forward10" /></button>
        <button class="ib st hide-s" aria-label="volume"><Icon name="volumeUp" /></button>
        <span class="la-l num tc">{clock(r.time)} / {clock(DURATION)}</span>
        <span class="sp"></span>
        <span class="speed la-l hide-s">{t.lecture.speed}</span>
        <button class="ib st" class:on={cc} aria-pressed={cc} aria-label="captions" onclick={() => (cc = !cc)}><Icon name="closedCaption" /></button>
        <button class="ib st hide-s" aria-label="bookmark"><Icon name="bookmarkAdd" /></button>
        <button class="ib st hide-s" aria-label="fullscreen"><Icon name="fullscreen" /></button>
      </div>
    </footer>
  </section>

  <aside class="side">
    <div class="tabs" role="tablist">
      {#each t.lecture.tabs as name, i}
        <button role="tab" aria-selected={tab === i} class="tab la-l st" class:sel={tab === i} onclick={() => (i === 4 ? (r.assistant = true) : (tab = i))}>{name}{#if i === 0}<span class="var cnt">{d.chapters.length}</span>{/if}</button>
      {/each}
    </div>
    {#if tab === 1}
      <div class="review">
        <button class="btn tonal icon st"><Icon name="spellcheck" size={18} />{t.lecture.review}</button>
        <button class="chip st" class:sel={notes} aria-pressed={notes} onclick={() => (notes = !notes)}>{#if notes}<Icon name="check" size={18} />{/if}{t.lecture.showReview}</button>
      </div>
      <p class="bo-s var hint">{t.lecture.reviewHint}</p>
      <label class="find"><Icon name="search" /><input bind:value={q} placeholder={t.lecture.find} aria-label={t.lecture.find} />
        {#if q}<button class="ib st" aria-label="clear" onclick={() => (q = '')}><Icon name="close" size={20} /></button>{/if}
        <button class="ib st on" aria-label="current" onclick={() => { q = ''; r.seekTick++; }}><Icon name="myLocation" /></button>
      </label>
      <ol class="lines scroll" bind:this={list}>
        {#each lines as l (l.i)}
          {@const ch = d.chapters.findIndex((c) => c.t === l.t)}
          {#if ch >= 0 && !q}<li class="ch la-l"><span class="num">{String(ch + 1).padStart(2, '0')}</span> {d.chapters[ch].title}</li>{/if}
          <li data-i={l.i}>
            <button class="line st" class:now={l.i === current} onclick={() => seek(l.t)}>
              <span class="ts la-s num">{clock(l.t)}</span>
              <span class="tx bo-m">{#each mark(l.text) as part, k}{#if k === 1}<mark>{part}</mark>{:else}{part}{/if}{/each}</span>
            </button>
            {#if l.t === 627 && notes && !q}<span class="todo la-s"><Icon name="taskAlt" size={14} />{t.lecture.todo}</span>{/if}
          </li>
        {:else}
          <li class="none bo-m var">{r.fmt(t.lecture.noMatch, { q })}</li>
        {/each}
      </ol>
    {:else if tab === 0}
      <ol class="outline">
        {#each d.chapters as c, i}
          <li><button class="oc st" class:now={i === chapter} onclick={() => seek(c.t)}><span class="la-s num ts">{clock(c.t)}</span><span class="ti-s">{String(i + 1).padStart(2, '0')} · {c.title}</span></button></li>
        {/each}
      </ol>
    {:else if tab === 2}
      <ul class="outline">{#each t.lecture.materials as m}<li class="file bo-m"><Icon name="slideshow" />{m}</li>{/each}</ul>
    {:else}
      <p class="bo-m var empty">{t.lecture.notesEmpty}</p>
    {/if}
  </aside>
</div>

<style>
  .lec { position: absolute; inset: 0; display: flex; gap: 12px; padding: 12px; background: var(--c-surface-lowest); }
  .player { flex: 1; min-width: 0; background: #000; border-radius: 28px; display: flex; flex-direction: column; color: #fff; overflow: hidden; }
  header { display: flex; align-items: center; gap: 8px; padding: 12px 12px 0 12px; }
  header .ib { color: #fff; }
  .ttl { flex: 1; min-width: 0; }
  .ttl .bo-s { opacity: .75; }
  .screen { flex: 1; min-height: 0; display: grid; place-items: center; padding: 8px 6%; position: relative; cursor: pointer; }
  .screen :global(.slide) { max-height: 100%; width: auto; max-width: 100%; aspect-ratio: 16 / 9; }
  .cap { position: absolute; left: 50%; bottom: 16px; translate: -50% 0; max-width: 82%; padding: 4px 12px; border-radius: 8px; background: rgb(0 0 0 / .72); color: #fff; text-align: center; }
  footer { padding: 0 16px 16px; }
  .chap { display: inline-flex; align-items: center; gap: 6px; color: #fff; opacity: .9; margin: 0 0 6px 4px; }
  .track { position: relative; height: 24px; cursor: pointer; touch-action: none; }
  .rail { position: absolute; left: 0; right: 0; top: 10px; height: 4px; border-radius: 2px; background: rgb(255 255 255 / .28); }
  .rail i { position: absolute; inset: 0 auto 0 0; background: #fff; border-radius: 2px; }
  .rail b { position: absolute; top: -1px; width: 2px; height: 6px; background: #000; }
  .knob { position: absolute; top: 5px; width: 14px; height: 14px; margin-left: -7px; border-radius: 50%; background: #fff; }
  .ctl { display: flex; align-items: center; gap: 4px; }
  .ctl .ib { color: #fff; }
  .ctl .ib.on { color: var(--c-inverse-primary); }
  .pbtn { width: 48px; height: 48px; border-radius: 50%; background: #fff; color: #000; display: grid; place-items: center; margin-right: 4px; transition: scale .15s var(--ease-emphasized); }
  .pbtn:active { scale: .94; }
  .tc { margin-left: 8px; white-space: nowrap; }
  .sp { flex: 1; }
  .speed { padding: 8px 14px; border-radius: 999px; background: rgb(255 255 255 / .14); }

  .side { width: 368px; flex: none; background: var(--c-surface-low); border-radius: 28px; display: flex; flex-direction: column; min-height: 0; padding: 12px 12px 0; }
  .tabs { display: flex; gap: 2px; overflow-x: auto; scrollbar-width: none; }
  .tab { padding: 6px 12px; border-radius: 999px; white-space: nowrap; color: var(--c-on-surface-variant); }
  .cnt { margin-left: 4px; }
  .tab.sel { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .review { display: flex; gap: 8px; margin: 14px 0 6px 8px; flex-wrap: wrap; }
  .review .chip { height: 40px; border-radius: 8px; }
  .hint { margin: 0 0 8px 12px; }
  .find { display: flex; align-items: center; gap: 12px; height: 48px; padding: 0 4px 0 12px; color: var(--c-on-surface-variant); border-radius: 999px; }
  .find:focus-within { background: var(--c-surface-high); }
  .find input { flex: 1; color: var(--c-on-surface); font-size: 16px; }
  .lines { flex: 1; min-height: 0; padding: 4px 0 24px; position: relative; }
  .ch { color: var(--c-primary); padding: 10px 8px 4px; }
  .ch .num { font-size: 12px; margin-right: 6px; }
  .line { display: flex; gap: 14px; width: 100%; text-align: left; padding: 7px 8px; border-radius: 12px; transition: background-color .2s var(--ease-emphasized); }
  .line .ts { color: var(--c-primary); padding-top: 2px; width: 36px; flex: none; }
  .line.now { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .tx { user-select: text; }
  mark { background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); border-radius: 3px; padding: 0 1px; }
  .todo { display: inline-flex; align-items: center; gap: 4px; margin: 0 0 4px 58px; padding: 2px 8px; border-radius: 999px; background: var(--c-surface-highest); color: var(--c-on-surface-variant); }
  .none, .empty { padding: 24px 12px; }
  .outline { display: flex; flex-direction: column; gap: 4px; margin-top: 12px; }
  .oc { display: flex; gap: 14px; width: 100%; padding: 12px; border-radius: 12px; text-align: left; align-items: baseline; }
  .oc.now { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .ts { color: var(--c-primary); }
  .file { display: flex; gap: 12px; align-items: center; padding: 12px; color: var(--c-on-surface); }
  .file :global(.icon) { color: var(--c-on-surface-variant); }

  @container page (width < 820px) {
    .lec { flex-direction: column; padding: 0; gap: 0; }
    .player { flex: none; border-radius: 0; }
    .screen { padding: 4px 0; }
    .side { width: auto; flex: 1; border-radius: 0; background: var(--c-surface-lowest); padding-bottom: 80px; }
    .hide-s { display: none; }
    .review, .hint { display: none; }
    .find { flex: none; }
  }
</style>
