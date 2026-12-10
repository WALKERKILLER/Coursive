<script lang="ts">
  // The docked assistant (app/lib/features/assistant): scripted answers that
  // stream in, cite their moment and record an undoable action.
  import Icon from '../components/Icon.svelte';
  import Bot from './Bot.svelte';
  import { clock, use } from './state.svelte';

  const r = use();
  const t = r.text.assistant;
  interface Msg { me: boolean; text: string; kind?: number; full?: string; undone?: boolean }
  let msgs = $state<Msg[]>([]);
  let busy = $state(false);
  let input = $state('');
  let scope = $state(1);
  let box = $state<HTMLElement>();

  const scrollDown = () => requestAnimationFrame(() => box?.scrollTo({ top: box.scrollHeight }));
  async function ask(text: string, kind: number) {
    if (busy || !text.trim()) return;
    busy = true;
    msgs.push({ me: true, text });
    input = '';
    scrollDown();
    await new Promise((ok) => setTimeout(ok, 700));
    const full = kind >= 0 ? t.answers[kind] : t.demoOnly;
    msgs.push({ me: false, text: '', kind, full });
    const m = msgs[msgs.length - 1];
    const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
    // Stream at roughly reading speed; the whole answer at once under reduced motion.
    for (let i = reduce ? full.length : 0; i <= full.length; i += 3) {
      m.text = full.slice(0, i);
      scrollDown();
      await new Promise((ok) => setTimeout(ok, 16));
    }
    m.text = full;
    busy = false;
    scrollDown();
  }
  const send = () => ask(input, t.prompts.indexOf(input.trim()));
</script>

<div class="as glass-panel">
  <header>
    <Bot size={40} />
    <div class="who"><p class="ti-m">{t.name}</p><p class="bo-s var">{busy ? t.thinking : t.mood}</p></div>
    <button class="ib st" aria-label="history"><Icon name="history" /></button>
    <button class="ib st" aria-label="new" onclick={() => (msgs = [])}><Icon name="addBox" /></button>
    <button class="ib st" aria-label="close" onclick={() => (r.assistant = false)}><Icon name="lastPage" /></button>
  </header>
  <div class="chips">
    <span class="pair"><button class:sel={scope === 0} onclick={() => (scope = 0)}><Icon name="autoAwesome" size={16} />{t.name}</button><button class:sel={scope === 1} onclick={() => (scope = 1)}><Icon name="school" size={16} />{r.course('cv')[0]}</button></span>
    <span class="model la-l"><i></i>{t.model}</span>
  </div>
  <div class="msgs scroll" bind:this={box}>
    {#if !msgs.length}
      <p class="hello bo-m">{t.hello}</p>
    {/if}
    {#each msgs as m}
      {#if m.me}
        <p class="me bo-m">{m.text}</p>
      {:else}
        <div class="bot">
          <p class="bo-m txt">{m.text}{#if m.text.length < (m.full?.length ?? 0)}<span class="caret"></span>{/if}</p>
          {#if m.text === m.full}
            {#if m.kind === 0}
              <button class="cite la-m st" onclick={() => r.seek(654)}><Icon name="playCircle" size={16} />{r.fmt(t.cite, { t: clock(654) })}</button>
            {:else if m.kind === 1}
              <p class="act la-m"><Icon name={m.undone ? 'undo' : 'checkCircle'} size={16} />{m.undone ? t.undone : t.saved}{#if !m.undone}<button class="st" onclick={() => (m.undone = true)}>{t.undo}</button>{/if}</p>
            {/if}
            <span class="tools"><button class="ib st" aria-label="copy"><Icon name="contentCopy" size={18} /></button><button class="ib st" aria-label="retry"><Icon name="refresh" size={18} /></button></span>
          {/if}
        </div>
      {/if}
    {/each}
    {#if busy && msgs[msgs.length - 1]?.me}<p class="dots" aria-label={t.thinking}><i></i><i></i><i></i></p>{/if}
  </div>
  <div class="prompts">
    {#each t.prompts as p, i}<button class="chip st" disabled={busy} onclick={() => ask(p, i)}>{p}</button>{/each}
  </div>
  <form class="composer" onsubmit={(e) => { e.preventDefault(); send(); }}>
    <div class="ctx la-s var"><Icon name="myLocation" size={14} />{r.fmt(t.scope, { c: r.course('cv')[0] })}<span class="sp"></span><span class="auto">{t.auto}<Icon name="unfoldMore" size={14} /></span></div>
    <div class="in"><Icon name="addCircle" /><input bind:value={input} placeholder={t.input} aria-label={t.input} /><button class="send" disabled={!input.trim() || busy} aria-label="send"><Icon name="arrowUpward" /></button></div>
  </form>
</div>

<style>
  .as { position: relative; height: 100%; border-radius: 28px; display: flex; flex-direction: column; background: var(--c-surface-low); overflow: hidden; }
  .as::before { content: ''; position: absolute; inset: 0; border-radius: inherit; padding: 1px; background: linear-gradient(160deg, var(--c-tertiary), transparent 35%, transparent 70%, var(--c-primary)); mask: linear-gradient(#000 0 0) content-box exclude, linear-gradient(#000 0 0); opacity: .55; pointer-events: none; }
  header { display: flex; align-items: center; gap: 8px; padding: 12px 8px 4px 12px; }
  .who { flex: 1; min-width: 0; }
  .chips { display: flex; gap: 8px; padding: 4px 12px 8px; flex-wrap: wrap; }
  .pair { display: inline-flex; padding: 3px; border-radius: 999px; background: var(--c-surface-high); }
  .pair button { display: inline-flex; align-items: center; gap: 4px; height: 30px; padding: 0 10px; border-radius: 999px; color: var(--c-on-surface-variant); font-weight: 500; transition: background-color .2s var(--ease-emphasized); }
  .pair button.sel { background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .model { display: inline-flex; align-items: center; gap: 8px; height: 36px; padding: 0 14px; border-radius: 999px; background: var(--c-surface-high); color: var(--c-on-surface-variant); }
  .model i { width: 10px; height: 10px; border-radius: 50%; background: #4d6bfe; }
  .msgs { flex: 1; min-height: 0; padding: 8px 12px; display: flex; flex-direction: column; gap: 10px; }
  .hello { margin: auto 8px 0; color: var(--c-on-surface-variant); }
  .me { align-self: flex-end; max-width: 82%; padding: 10px 14px; border-radius: 20px; background: var(--c-primary-container); color: var(--c-on-primary-container); user-select: text; }
  .bot { align-self: stretch; padding: 14px 16px 6px; border-radius: 20px; background: var(--c-surface-high); }
  .txt { white-space: pre-line; user-select: text; }
  .caret { display: inline-block; width: 7px; height: 14px; margin-left: 2px; background: var(--c-primary); vertical-align: -2px; border-radius: 2px; }
  .cite, .act { display: inline-flex; align-items: center; gap: 6px; margin-top: 10px; padding: 5px 10px; border-radius: 999px; background: var(--c-secondary-container); color: var(--c-on-secondary-container); }
  .act button { margin-left: 6px; padding: 0 6px; color: var(--c-primary); font-weight: 600; border-radius: 6px; }
  .tools { display: flex; margin: 4px 0 0 -8px; }
  .tools .ib { width: 32px; height: 32px; }
  .dots { display: flex; gap: 5px; padding: 12px 16px; }
  .dots i { width: 7px; height: 7px; border-radius: 50%; background: var(--c-primary); animation: dot 1s infinite var(--ease-emphasized); }
  .dots i:nth-child(2) { animation-delay: .15s; }
  .dots i:nth-child(3) { animation-delay: .3s; }
  @keyframes dot { 50% { translate: 0 -4px; opacity: .5; } }
  .prompts { display: flex; gap: 6px; padding: 6px 12px; overflow-x: auto; scrollbar-width: none; }
  .prompts .chip { flex: none; }
  .prompts .chip:disabled { opacity: .5; }
  .composer { margin: 6px 12px 12px; border-radius: 24px; background: var(--c-surface-highest); padding: 8px 8px 8px 12px; }
  .ctx { display: flex; align-items: center; gap: 4px; padding: 2px 4px 6px; }
  .sp { flex: 1; }
  .auto { display: inline-flex; align-items: center; gap: 2px; color: var(--c-primary); }
  .in { display: flex; align-items: center; gap: 10px; color: var(--c-on-surface-variant); }
  .in input { flex: 1; font-size: 16px; color: var(--c-on-surface); height: 40px; }
  .send { width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: var(--c-primary); color: var(--c-on-primary); transition: opacity .2s, scale .15s var(--ease-emphasized); }
  .send:disabled { background: var(--c-surface-high); color: var(--c-on-surface-variant); }
  .send:active { scale: .94; }
</style>
