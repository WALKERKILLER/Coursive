<script lang="ts">
  import Icon from '../../components/Icon.svelte';
  import { use } from '../state.svelte';
  import { plan, sameDay, type Kind } from '../schedule';

  const r = use();
  const t = r.text;
  let showAll = $state(false);
  let month = $state(new Date(r.now.getFullYear(), r.now.getMonth(), 1));
  let picked = $state(new Date(r.now));
  const items = $derived(plan(r));
  const pending = $derived(items.filter((i) => !r.done[i.id]));
  const visible = $derived(showAll ? items : pending);
  // Six weeks starting on Monday, as the app's month grid.
  const days = $derived.by(() => {
    const first = new Date(month);
    const lead = (first.getDay() + 6) % 7;
    return Array.from({ length: 42 }, (_, i) => new Date(first.getFullYear(), first.getMonth(), i - lead + 1));
  });
  const dayList = $derived.by(() => {
    const out: Date[] = [picked];
    for (const it of visible) if (!out.some((d) => sameDay(d, it.due))) out.push(it.due);
    return out.sort((a, b) => a.getTime() - b.getTime());
  });
  const kindIcon: Record<Kind, 'taskAlt' | 'flag' | 'quiz'> = { review: 'taskAlt', deadline: 'flag', exam: 'quiz' };
  const shift = (n: number) => (month = new Date(month.getFullYear(), month.getMonth() + n, 1));
</script>

<div class="sch scroll">
  <div class="head">
    <div><h2 class="hl-m">{t.schedule.title}</h2><p class="bo-m var">{r.fmt(t.schedule.pending, { n: pending.length })}</p></div>
    <div class="seg"><button class:sel={!showAll} onclick={() => (showAll = false)}>{t.schedule.todo}</button><button class:sel={showAll} onclick={() => (showAll = true)}>{t.schedule.all}</button></div>
  </div>
  <div class="cols">
    <section class="cal">
      <div class="mh"><span class="ti-m">{r.date(month, t.monthTitle)}</span><span class="sp"></span>
        <button class="ib st" aria-label="previous month" onclick={() => shift(-1)}><Icon name="chevronLeft" /></button>
        <button class="ib st" aria-label="next month" onclick={() => shift(1)}><Icon name="chevronRight" /></button></div>
      <div class="wk la-s var">{#each t.weekShort as w}<span>{w}</span>{/each}</div>
      <div class="days">
        {#each days as d}
          {@const due = items.filter((i) => sameDay(i.due, d))}
          <button class="day bo-m num" class:out={d.getMonth() !== month.getMonth()} class:today={sameDay(d, r.now)} class:pick={sameDay(d, picked)} onclick={() => (picked = d)}>
            <span>{d.getDate()}</span>
            {#if due.length}<i class:hot={due[0].kind === 'deadline'} class:exam={due[0].kind === 'exam'}></i>{/if}
          </button>
        {/each}
      </div>
    </section>
    <section class="agenda">
      <p class="la-l mo">{r.date(picked, t.monthShort)}</p>
      {#each dayList as d (d.toDateString())}
        {@const its = visible.filter((i) => sameDay(i.due, d))}
        <div class="drow">
          <div class="dl" class:today={sameDay(d, r.now)}><span class="la-s">{t.weekdays[d.getDay()]}</span><span class="n ti-l num">{d.getDate()}</span></div>
          <div class="dits">
            {#each its as it (it.id)}
              <div class="item" class:done={r.done[it.id]}>
                <button class="chk" aria-pressed={!!r.done[it.id]} aria-label={it.title} onclick={() => (r.done[it.id] = !r.done[it.id])}><Icon name={r.done[it.id] ? 'checkCircle' : 'radioUnchecked'} /></button>
                <button class="txt" onclick={() => it.at && r.seek(it.at)}>
                  <span class="bo-l ell tt">{it.title}</span>
                  <span class="sub bo-s var"><span class="k {it.kind} la-s"><Icon name={kindIcon[it.kind]} size={12} />{t.schedule.kinds[it.kind]}</span>{it.time ? `${it.time} · ` : ''}{r.course(it.course)[0]}</span>
                </button>
                <button class="ib st" aria-label="more"><Icon name="moreVert" /></button>
              </div>
            {:else}
              <div class="none"><span class="bo-m">{t.schedule.empty}</span><button class="btn text st"><Icon name="add" size={18} />{t.schedule.add}</button></div>
            {/each}
          </div>
        </div>
      {/each}
    </section>
  </div>
  <button class="fab st"><Icon name="add" />{t.schedule.new}</button>
</div>

<style>
  .sch { position: absolute; inset: 0; padding: 28px 24px 96px; }
  .head { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; margin-bottom: 20px; }
  .cols { display: flex; gap: 32px; align-items: flex-start; }
  .cal { width: 340px; flex: none; background: var(--c-surface-low); border-radius: 28px; padding: 12px 16px 16px; }
  .mh { display: flex; align-items: center; padding-left: 4px; }
  .sp { flex: 1; }
  .wk, .days { display: grid; grid-template-columns: repeat(7, 1fr); text-align: center; }
  .wk { margin: 8px 0 4px; }
  .day { position: relative; height: 44px; display: grid; place-items: center; }
  .day span { width: 36px; height: 36px; border-radius: 50%; display: grid; place-items: center; transition: background-color .2s var(--ease-emphasized); }
  .day:hover span { background: color-mix(in srgb, var(--c-on-surface) 8%, transparent); }
  .day.out { color: color-mix(in srgb, var(--c-on-surface) 38%, transparent); }
  .day.pick span { outline: 1px solid var(--c-primary); }
  .day.today span { background: var(--c-primary); color: var(--c-on-primary); font-weight: 600; }
  .day i { position: absolute; bottom: 1px; width: 4px; height: 4px; border-radius: 50%; background: var(--c-on-surface-variant); }
  .day i.hot { background: var(--c-error); }
  .day i.exam { background: var(--c-tertiary); }
  .agenda { flex: 1; min-width: 0; }
  .mo { color: var(--c-primary); margin: 0 0 6px 4px; }
  .drow { display: flex; gap: 12px; margin-bottom: 14px; }
  .dl { width: 44px; flex: none; display: flex; flex-direction: column; align-items: center; padding-top: 6px; color: var(--c-on-surface-variant); }
  .dl .n { color: var(--c-on-surface); }
  .dl.today { color: var(--c-primary); }
  .dl.today .n { width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; background: var(--c-primary); color: var(--c-on-primary); }
  .dits { flex: 1; display: flex; flex-direction: column; gap: 8px; min-width: 0; }
  .item { display: flex; align-items: center; gap: 4px; padding: 8px 4px 8px 8px; border-radius: 16px; background: var(--c-surface-low); transition: opacity .3s var(--ease-emphasized); }
  .item.done { opacity: .6; }
  .item.done .tt { text-decoration: line-through; }
  .chk { width: 40px; height: 40px; display: grid; place-items: center; color: var(--c-on-surface-variant); border-radius: 50%; flex: none; }
  .item.done .chk { color: var(--c-primary); }
  .txt { flex: 1; min-width: 0; display: flex; flex-direction: column; text-align: left; }
  .sub { display: flex; align-items: center; gap: 6px; margin-top: 2px; }
  .k { display: inline-flex; align-items: center; gap: 3px; padding: 1px 7px; border-radius: 999px; background: var(--c-surface-highest); }
  .k.deadline { background: var(--c-error-container); color: var(--c-on-error-container); }
  .k.exam { background: var(--c-tertiary-container); color: var(--c-on-tertiary-container); }
  .none { display: flex; align-items: center; justify-content: space-between; height: 56px; padding: 0 4px 0 12px; border: 1px solid var(--c-outline-variant); border-radius: 16px; }
  .fab { position: absolute; right: 16px; bottom: 84px; height: 56px; padding: 0 20px 0 16px; border-radius: 16px; display: flex; align-items: center; gap: 12px; background: var(--c-primary-container); color: var(--c-on-primary-container); font-weight: 500; box-shadow: 0 3px 8px rgb(0 0 0 / .14); }
  @container page (width < 760px) {
    .cols { flex-direction: column; gap: 20px; }
    .cal { width: 100%; }
    .sch { padding: 20px 16px 104px; }
    .fab { display: none; }
  }
</style>
