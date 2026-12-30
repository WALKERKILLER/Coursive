import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, readdir, rename, rm, rmdir, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { replaceFile } from "./atomic-file.mjs";
import { createTools } from "./tools.mjs";
import { due, nextRun, prevRun, TaskScheduler, validateTask } from "./tasks.mjs";

const D = (s) => new Date(s); // local time
const daily = { type: "daily", time: "21:30" };
const schedulerFixture = (dir, runner, options = {}) =>
	new TaskScheduler(dir, runner, {
		commit: (_revision, snapshot) => replaceFile(join(dir, "tasks.json"), snapshot),
		...options,
	});
const until = async (cond) => {
	for (let i = 0; i < 200 && !cond(); i++) await new Promise((r) => setTimeout(r, 5));
	assert.ok(cond(), "condition not reached");
};

test("next and previous runs across a month end and weekdays", () => {
	assert.deepEqual(prevRun(daily, D("2026-10-31T22:00")), D("2026-10-31T21:30"));
	assert.deepEqual(prevRun(daily, D("2026-11-01T08:00")), D("2026-10-31T21:30"));
	assert.deepEqual(nextRun(daily, D("2026-10-31T22:00")), D("2026-11-01T21:30"));
	const mon = { type: "weekly", days: [1, 5], time: "08:00" };
	// 2026-10-14 is a Wednesday.
	assert.deepEqual(prevRun(mon, D("2026-10-14T10:00")), D("2026-10-12T08:00"));
	assert.deepEqual(nextRun(mon, D("2026-10-14T10:00")), D("2026-10-16T08:00"));
	assert.deepEqual(nextRun({ type: "weekly", days: [7], time: "09:00" }, D("2026-12-27T10:00")), D("2027-01-03T09:00"));
	const once = { type: "once", at: "2026-10-15T07:00" };
	assert.equal(prevRun(once, D("2026-10-14T10:00")), null);
	assert.deepEqual(nextRun(once, D("2026-10-14T10:00")), D("2026-10-15T07:00"));
	assert.equal(nextRun(once, D("2026-10-16T00:00")), null);
});

test("due respects the catch-up window and runs a time once", () => {
	const t = { enabled: true, schedule: daily, catch_up: true, handled: 0, created_at: 0 };
	assert.equal(due(t, D("2026-10-15T00:30")).action, "run");
	assert.equal(due(t, D("2026-10-15T10:00")).action, "skip"); // 12.5 h late
	assert.equal(due({ ...t, catch_up: false }, D("2026-10-14T21:33")).action, "run");
	assert.equal(due({ ...t, catch_up: false }, D("2026-10-14T21:45")).action, "skip");
	const d = due(t, D("2026-10-14T21:31"));
	assert.equal(due({ ...t, handled: d.scheduled }, D("2026-10-14T21:59")), null);
	assert.equal(due({ ...t, enabled: false }, D("2026-10-14T21:31")), null);
});

test("validation", () => {
	const ok = { name: "每晚复盘", prompt: "复盘今天的课", schedule: daily };
	assert.equal(validateTask(ok).budget_usd, 0.2);
	assert.deepEqual(validateTask(ok).writes, []); // read-only unless the user allows writes
	assert.throws(
		() => validateTask({ ...ok, writes: ["quiz"] }),
		(e) => e.status === 400,
	);
	assert.deepEqual(
		validateTask({ ...ok, schedule: { type: "weekly", days: [5, 1, 1, 9], time: "08:00" } }).schedule.days,
		[1, 5],
	);
	for (const [bad, msg] of [
		[{ ...ok, name: "" }, /名称/],
		[{ ...ok, schedule: { type: "daily", time: "25:00" } }, /HH:MM/],
		[{ ...ok, schedule: { type: "weekly", days: [], time: "08:00" } }, /至少选一天/],
		[{ ...ok, schedule: { type: "weekly", days: "1,5", time: "08:00" } }, /数组/],
		[{ ...ok, schedule: { type: "weekly", days: { 1: true }, time: "08:00" } }, /数组/],
		[{ ...ok, schedule: { type: "once", at: "2020-01-01T08:00" } }, /将来/],
		[{ ...ok, schedule: { type: "once", at: "2099-02-30T08:00" } }, /时间无效/],
		[{ ...ok, schedule: { type: "once", at: "2099-04-31T08:00" } }, /时间无效/],
		[{ ...ok, schedule: { type: "once", at: "2099-01-01T24:00" } }, /时间无效/],
		[{ ...ok, budget_usd: 10 }, /费用上限/],
		[{ ...ok, schedule: { type: "hourly" } }, /schedule.type/],
		[{ ...ok, writes: ["delete_everything"] }, /writes/],
		[{ ...ok, writes: "notes" }, /writes/],
	]) {
		assert.throws(
			() => validateTask(bad),
			(e) => e.status === 400 && msg.test(e.message),
		);
	}
});

test("a run refuses write tools its task does not allow", async () => {
	const tool = (conv, name) => createTools(conv).find((t) => t.name === name);
	const run = { writes: ["quiz"], calls: 0 };
	await assert.rejects(tool(run, "save_note").execute("1", { title: "x", body: "y" }), /没有被允许「保存笔记与大纲」/);
	await assert.rejects(tool(run, "mark_schedule").execute("1", {}), /没有被允许「标记与修改日程」/);
	await assert.rejects(tool(run, "create_quiz").execute("1", {}), /没有被允许/);
	assert.equal(run.calls, 0); // refused before anything ran
	// Chats set no writes and are not restricted (this call fails later, reaching daemon).
	await assert.rejects(
		tool({ calls: 0 }, "save_note").execute("1", { title: "x", body: "y" }),
		(e) => !/没有被允许/.test(e.message),
	);
});

test("scheduler runs due tasks one at a time and records history", async () => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	try {
		let now = D("2026-10-14T21:00");
		let active = 0;
		let peak = 0;
		const gates = [];
		const events = [];
		const s = schedulerFixture(
			dir,
			async (task, signal) => {
				active++;
				peak = Math.max(peak, active);
				await new Promise((res) => {
					gates.push(res);
					signal.addEventListener("abort", res);
				});
				active--;
				return task.name === "贵"
					? { status: "budget", cost: 0.25, summary: "超出预算" }
					: { status: "ok", session_id: "s1", cost: 0.01, summary: "完成" };
			},
			{ now: () => now, notify: (e) => events.push(e) },
		);
		await s.load();
		const a = await s.create({ name: "每晚复盘", prompt: "p", schedule: daily });
		const b = await s.create({ name: "贵", prompt: "p", schedule: daily });
		assert.equal(a.next_run, D("2026-10-14T21:30").getTime());

		now = D("2026-10-14T21:30:20");
		await s.tick();
		await s.tick(); // already queued or handled: no duplicates
		assert.equal(s.queue.length, 1);
		assert.equal(s.view(s.get(a.id)).state, "running");
		gates.shift()();
		await until(() => gates.length === 1);
		gates.shift()();
		await until(() => s.running === null && s.runsOf(b.id).length === 1);
		assert.equal(peak, 1);
		assert.deepEqual(
			s.runsOf(a.id).map((r) => r.status),
			["ok"],
		);
		assert.deepEqual(
			s.runsOf(b.id).map((r) => r.status),
			["budget"],
		);
		assert.deepEqual(
			events.filter((e) => e.phase === "finished").map((e) => e.name),
			["每晚复盘", "贵"],
		);

		// Disabling a running task aborts it.
		await s.runNow(a.id);
		await until(() => gates.length === 1);
		await s.update(a.id, { enabled: false });
		await until(() => s.running === null && s.runsOf(a.id).length === 2);
		assert.equal(s.runsOf(a.id)[0].status, "aborted");

		// Missed beyond the window: recorded as skipped, not run.
		now = D("2026-10-16T10:00");
		await s.tick();
		assert.equal(s.runsOf(b.id)[0].status, "skipped");
		assert.equal(s.running, null);

		// History survives a restart.
		const again = schedulerFixture(dir, async () => ({}), { now: () => now });
		await again.load();
		assert.equal(again.list().length, 2);
		assert.equal(again.runsOf(b.id).length, 2);
		assert.match(await readFile(join(dir, "tasks.json"), "utf8"), /每晚复盘/);
		for (const f of ["tasks.json", "tasks-runs.jsonl"]) assert.equal((await stat(join(dir, f))).mode & 0o777, 0o600, f);

		// Runs of every task, newest first, filterable; deleted tasks keep theirs.
		await again.remove(b.id);
		assert.deepEqual(
			again.allRuns().map((r) => [r.name, r.status]),
			[
				["贵", "skipped"],
				["每晚复盘", "aborted"],
				["贵", "budget"],
				["每晚复盘", "ok"],
			],
		);
		assert.deepEqual(
			again.allRuns({ status: "ok" }).map((r) => r.deleted),
			[false],
		);
		assert.equal(again.allRuns({ status: "skipped" })[0].deleted, true);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("existing files become private and a failed history write does not stall the queue", async () => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	try {
		await writeFile(join(dir, "tasks.json"), JSON.stringify({ tasks: [] }), { mode: 0o644 });
		const s = schedulerFixture(dir, async () => ({ status: "ok", summary: "完成" }), {
			now: () => D("2026-10-14T21:00"),
		});
		await s.load();
		assert.equal((await stat(join(dir, "tasks.json"))).mode & 0o777, 0o600);
		const a = await s.create({ name: "甲", prompt: "p", schedule: daily });
		const b = await s.create({ name: "乙", prompt: "p", schedule: daily });
		// A directory in place of the history file blocks persistence.
		await mkdir(join(dir, "tasks-runs.jsonl"));
		await s.runNow(a.id);
		await s.runNow(b.id);
		await until(() => s.running === null && s.queue.length === 0 && s.runs.length === 2);
		assert.deepEqual(
			s.runs.map((r) => r.name),
			["甲", "乙"],
		);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("a failed skipped-run record still saves handled times and runs due tasks", async () => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	try {
		let now = D("2026-10-14T08:00");
		const ran = [];
		const make = () => schedulerFixture(dir, async (t) => (ran.push(t.name), { status: "ok" }), { now: () => now });
		const s = make();
		await s.load();
		await s.create({ name: "错过", prompt: "p", schedule: { type: "daily", time: "09:00" }, catch_up: false });
		await s.create({ name: "补跑", prompt: "p", schedule: { type: "daily", time: "21:00" } });
		await mkdir(join(dir, "tasks-runs.jsonl")); // every history write fails
		now = D("2026-10-14T21:30"); // 09:00 missed beyond 5 min, 21:00 within catch-up
		await s.tick();
		await until(() => s.running === null && ran.length === 1);
		assert.deepEqual(ran, ["补跑"]);
		// After a restart the missed slot is not handled again.
		const again = make();
		await again.load();
		assert.equal(due(again.get(again.list().find((t) => t.name === "错过").id), now), null);
	} finally {
		await rm(dir, { recursive: true, force: true });
	}
});

test("overlapping creates survive a host restart in submission order", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "coursive-tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const scheduler = schedulerFixture(dir);
	const names = Array.from({ length: 16 }, (_, i) => "task-" + i);
	const results = await Promise.allSettled(
		names.map((name) => scheduler.create({ name, prompt: "review", schedule: daily })),
	);
	assert.deepEqual(
		results.filter((r) => r.status === "rejected").map((r) => r.reason.code),
		[],
	);
	const restarted = schedulerFixture(dir);
	await restarted.load();
	assert.deepEqual(
		restarted.list().map((task) => task.name),
		names,
	);
});

async function obstructFile(path) {
	const previous = path + ".previous";
	await rename(path, previous);
	await mkdir(path);
	return async () => {
		await rmdir(path);
		await rename(previous, path);
	};
}

test("a rejected task edit stays out of memory and later snapshots", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const s = schedulerFixture(dir);
	const task = await s.create({ name: "original", prompt: "review", schedule: daily });
	const previous = await readFile(s.file);
	const restore = await obstructFile(s.file);
	try {
		await assert.rejects(s.create({ name: "rejected", prompt: "review", schedule: daily }));
		await assert.rejects(s.update(task.id, { name: "unsaved" }));
		assert.deepEqual(
			s.list().map((row) => row.name),
			["original"],
		);
	} finally {
		await restore();
	}
	assert.deepEqual(await readFile(s.file), previous);
	await Promise.all([
		s.update(task.id, { name: "committed" }),
		s.update(task.id, { budget_usd: 1 }),
		s.create({ name: "second", prompt: "review", schedule: daily }),
	]);
	const reopened = schedulerFixture(dir);
	await reopened.load();
	assert.deepEqual(
		reopened.list().map((row) => [row.name, row.budget_usd]),
		[
			["committed", 1],
			["second", 0.2],
		],
	);
});

test("task edits refuse damaged snapshots and read a restored index without restarting", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const scheduler = schedulerFixture(dir);
	const input = { name: "Existing task", prompt: "Review", schedule: daily };
	const original = await scheduler.create(input);
	const restored = JSON.parse(await readFile(scheduler.file, "utf8"));
	restored.tasks[0].name = "Restored task";
	restored.extension = { preserved: true };
	const invalidState = JSON.stringify({ tasks: [{ ...restored.tasks[0], enabled: "false" }] });
	for (const raw of ["[]", "{", '{"tasks":null}', invalidState]) {
		await writeFile(scheduler.file, raw);
		await assert.rejects(scheduler.create({ ...input, name: "Must not save" }));
		await assert.rejects(scheduler.runNow(original.id));
		assert.equal(await readFile(scheduler.file, "utf8"), raw);
	}
	await writeFile(scheduler.file, JSON.stringify(restored));
	await scheduler.create({ ...input, name: "New task" });
	const disk = JSON.parse(await readFile(scheduler.file, "utf8"));
	assert.deepEqual(
		disk.tasks.map((task) => task.name),
		["Restored task", "New task"],
	);
	assert.deepEqual(disk.extension, { preserved: true });
});

test("a restored snapshot cancels a removed task before it leaves the queue", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	let finish;
	const held = new Promise((resolve) => {
		finish = resolve;
	});
	t.after(finish);
	const ran = [];
	const scheduler = schedulerFixture(dir, async (task) => {
		ran.push(task.name);
		await held;
		return {};
	});
	const input = { prompt: "Review", schedule: daily };
	const first = await scheduler.create({ ...input, name: "First" });
	const second = await scheduler.create({ ...input, name: "Queued" });
	await scheduler.runNow(first.id);
	await scheduler.runNow(second.id);
	const snapshot = JSON.parse(await readFile(scheduler.file, "utf8"));
	await replaceFile(scheduler.file, JSON.stringify({ ...snapshot, tasks: [snapshot.tasks[0]] }));
	finish();
	await until(() => scheduler.running === null && scheduler.queue.length === 0);
	assert.deepEqual(ran, ["First"]);
});

test("a failed disable or delete leaves running and queued tasks alone", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	const signals = [];
	let finish;
	const held = new Promise((resolve) => {
		finish = resolve;
	});
	const s = schedulerFixture(dir, async (task, signal) => {
		signals.push({ name: task.name, signal });
		await Promise.race([held, new Promise((resolve) => signal.addEventListener("abort", resolve, { once: true }))]);
		return {};
	});
	t.after(async () => {
		finish();
		await until(() => s.running === null);
		await rm(dir, { recursive: true, force: true });
	});
	const active = await s.create({ name: "active", prompt: "review", schedule: daily });
	const queued = await s.create({ name: "queued", prompt: "review", schedule: daily });
	await s.runNow(active.id);
	await s.runNow(queued.id);
	const restore = await obstructFile(s.file);
	try {
		await assert.rejects(s.update(active.id, { enabled: false }));
		await assert.rejects(s.remove(queued.id));
		assert.equal(signals[0].signal.aborted, false);
		assert.deepEqual(
			s.list().map((row) => [row.enabled, row.state]),
			[
				[true, "running"],
				[true, "queued"],
			],
		);
	} finally {
		await restore();
	}
	await s.update(active.id, { enabled: false });
	assert.equal(signals[0].signal.aborted, true);
	await until(() => s.view(s.get(queued.id)).state === "running");
	assert.deepEqual(
		signals.map(({ name }) => name),
		["active", "queued"],
	);
});

test("scheduled runs wait for a published handled time and do not repeat after restart", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	let now = D("2026-10-14T08:00");
	const ran = [];
	let finish;
	const held = new Promise((resolve) => {
		finish = resolve;
	});
	const make = () =>
		schedulerFixture(
			dir,
			async (task) => {
				ran.push(task.name);
				await held;
				return {};
			},
			{ now: () => now },
		);
	const s = make();
	t.after(async () => {
		finish();
		await until(() => s.running === null);
		await rm(dir, { recursive: true, force: true });
	});
	const dueTask = await s.create({ name: "due", prompt: "review", schedule: daily });
	const missed = await s.create({
		name: "missed",
		prompt: "review",
		schedule: { type: "daily", time: "09:00" },
		catch_up: false,
	});
	now = D("2026-10-14T21:30");
	const restore = await obstructFile(s.file);
	try {
		await assert.rejects(s.tick());
		assert.deepEqual(ran, []);
		assert.deepEqual(s.allRuns(), []);
		assert.ok(due(s.get(dueTask.id), now));
		assert.ok(due(s.get(missed.id), now));
	} finally {
		await restore();
	}

	const restarted = make();
	await restarted.load();
	assert.ok(due(restarted.get(dueTask.id), now));
	assert.ok(due(restarted.get(missed.id), now));

	const tick = s.tick();
	const manual = assert.rejects(
		Promise.resolve().then(() => s.runNow(dueTask.id)),
		{ status: 409 },
	);
	await Promise.all([tick, manual]);
	assert.deepEqual(ran, ["due"]);
	assert.equal(s.runsOf(missed.id)[0].status, "skipped");
	finish();
	await until(() => s.running === null);

	await restarted.load();
	await restarted.tick();
	assert.deepEqual(ran, ["due"]);
	assert.equal(restarted.runsOf(missed.id).length, 1);
});

test("concurrent history writes and retention leave one valid snapshot", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const scheduler = schedulerFixture(dir);
	const seed = Array.from({ length: 50 }, (_, i) => ({ task_id: "alpha", run_id: `seed-${i}` }));
	for (const run of seed) await scheduler.record(run);
	const next = Array.from({ length: 48 }, (_, i) => ({
		task_id: i % 2 === 0 ? "alpha" : "beta",
		run_id: `next-${i}`,
	}));
	await Promise.all(next.map((run) => scheduler.record(run)));
	const expected = [...seed.slice(24), ...next];
	const saved = (await readFile(scheduler.runsFile, "utf8"))
		.trimEnd()
		.split("\n")
		.map((line) => JSON.parse(line));
	assert.deepEqual(saved, expected);
	const restarted = schedulerFixture(dir);
	await restarted.load();
	assert.deepEqual(restarted.runs, expected);
	assert.equal((await stat(scheduler.runsFile)).mode & 0o777, 0o600);
	assert.deepEqual(await readdir(dir), ["tasks-runs.jsonl"]);
});

test("history retries preserve readable records and incorporate a synced replacement", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const scheduler = schedulerFixture(dir);
	const a = { task_id: "alpha", run_id: "stored-a" };
	const b = { task_id: "alpha", run_id: "stored-b" };
	const pending = { task_id: "alpha", run_id: "pending" };
	const other = { task_id: "beta", run_id: "pending-too" };
	const remote = { task_id: "beta", run_id: "synced" };
	const last = { task_id: "alpha", run_id: "retry-trigger" };
	const original = [JSON.stringify(a), "{broken}", JSON.stringify(b)].join("\n");
	await writeFile(scheduler.runsFile, original);
	await scheduler.load();
	assert.deepEqual(scheduler.runs, [a, b]);
	const restore = await obstructFile(scheduler.runsFile);
	try {
		await assert.rejects(scheduler.record(pending), { code: "EISDIR" });
		await assert.rejects(scheduler.record(other), { code: "EISDIR" });
		assert.deepEqual(scheduler.runs, [a, b, pending, other]);
	} finally {
		await restore();
	}
	assert.equal(await readFile(scheduler.runsFile, "utf8"), original);

	// Sync can publish while the host is running, including a run already in memory.
	const synced = join(dir, "incoming.jsonl");
	await writeFile(synced, [original, JSON.stringify(pending), JSON.stringify(remote)].join("\n"));
	await rename(synced, scheduler.runsFile);
	await scheduler.record(last);
	const restarted = schedulerFixture(dir);
	await restarted.load();
	assert.deepEqual(restarted.runs, [a, b, pending, remote, other, last]);
});

test("synced lines keep the most recent runs even when older ones are appended", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "tasks-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const scheduler = schedulerFixture(dir);
	const recent = Array.from({ length: 50 }, (_, i) => ({
		task_id: "alpha",
		run_id: `recent-${i}`,
		finished: i + 100,
	}));
	const older = { task_id: "alpha", run_id: "older", finished: 20 };
	const badTime = { task_id: "alpha", run_id: "bad-time", finished: "unknown" };
	const synced = [...recent, older, badTime];
	await writeFile(scheduler.runsFile, synced.map((run) => JSON.stringify(run)).join("\n"));
	await scheduler.load();
	assert.deepEqual(scheduler.runs, recent);
	await scheduler.record({ task_id: "beta", run_id: "latest", finished: 200 });
	const restarted = schedulerFixture(dir);
	await restarted.load();
	assert.deepEqual(restarted.runsOf("alpha"), recent.toReversed());
});

test("legacy grants are cleared on load, edit and restart", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "task-grants-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const legacy = { ...validateTask({ name: "fixture", prompt: "read", schedule: daily }), writes: ["quiz", "notes"] };
	await writeFile(join(dir, "tasks.json"), JSON.stringify({ tasks: [legacy] }));
	const tasks = schedulerFixture(dir, async () => ({ status: "ok" }));
	await tasks.load();
	await assert.rejects(tasks.create({ ...legacy, id: legacy.id }), { status: 400 });
	assert.deepEqual(tasks.get(legacy.id).writes, []);
	assert.deepEqual((await tasks.update(legacy.id, { name: "edited" })).writes, []);
	await assert.rejects(tasks.update(legacy.id, { writes: ["notes", "schedule"] }), { status: 400 });
	await assert.rejects(tasks.update(legacy.id, { writes: ["notes"] }), { status: 400 });
	await tasks.update(legacy.id, { writes: [] });
	const reopened = schedulerFixture(dir, async () => ({ status: "ok" }));
	await reopened.load();
	assert.deepEqual(reopened.get(legacy.id).writes, []);
	await assert.rejects(reopened.update(legacy.id, { writes: ["notes"] }), { status: 400 });
});
