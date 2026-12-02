import assert from "node:assert/strict";
import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Bot, Consolidator, PROPOSAL_TTL_MS, consolidationBatch, globalConsolidationCandidates, TRANSCRIPT_CHARS, turnsOf, validateBotPatch } from "./bot.mjs";

// The server integration suite exercises the real private HTTP writer. Bot
// unit cases supply the persisted result of the one-entry request.
function unitBot(dir) {
	const path = join(dir, "sessions-meta.json");
	return new Bot(dir, async (id, entry) => {
		let meta = {};
		try { meta = JSON.parse(await readFile(path, "utf8")); }
		catch (err) { if (err.code !== "ENOENT") throw err; }
		if (entry === null) delete meta[id];
		else meta[id] = entry;
		await writeFile(path, JSON.stringify(meta), { mode: 0o600 });
	});
}

async function fresh() {
	const dir = await mkdtemp(join(tmpdir(), "coursive-bot-"));
	const bot = unitBot(dir);
	await bot.load();
	return { bot, dir, done: () => rm(dir, { recursive: true, force: true }) };
}

test("identity patches are validated", () => {
	assert.deepEqual(validateBotPatch({ name: " 小 C ", shape: "ghost", color: "teal", memory: { auto: false } }), { name: "小 C", shape: "ghost", color: "teal", memory: { auto: false } });
	assert.throws(() => validateBotPatch({ name: "" }), /1–12/);
	assert.throws(() => validateBotPatch({ name: "一二三四五六七八九十一二三" }), /1–12/);
	assert.throws(() => validateBotPatch({ shape: "square" }), /形象/);
	assert.throws(() => validateBotPatch({ color: "#fff" }), /颜色/);
	assert.throws(() => validateBotPatch({ persona: "x".repeat(501) }), /500/);
	assert.throws(() => validateBotPatch({ memory: { auto: "yes" } }), /memory.auto/);
	assert.deepEqual(validateBotPatch({ session_id: "x", marks: {} }), {});
});

test("a bot.json replaced on disk (data sync) is picked up, not overwritten", async () => {
	const { bot, dir, done } = await fresh();
	try {
		await bot.update({ name: "阿布" });
		await writeFile(join(dir, "bot", "bot.json"), JSON.stringify({ ...bot.state, shape: "capsule", color: "green" }));
		await bot.fresh();
		assert.equal(bot.identity().shape, "capsule");
		await bot.setMarks({ s: 1 });
		const again = unitBot(dir);
		await again.load();
		assert.deepEqual([again.identity().name, again.identity().shape, again.identity().color, again.mark("s")], ["阿布", "capsule", "green", 1]);
	} finally {
		await done();
	}
});

test("identity, kinds and marks persist privately", async () => {
	const { bot, dir, done } = await fresh();
	try {
		await bot.update({ name: "阿布", memory: { learn_from_courses: true } });
		await writeFile(join(dir, "bot", "bot.json"), JSON.stringify({ ...bot.state, shape: "cookie" }));
		await bot.update({});
		await bot.setSession("s-bot");
		await bot.setKind("s-course", { kind: "course", course_id: 42 });
		await bot.setMarks({ "s-bot": 3 });
		const again = unitBot(dir);
		await again.load();
		assert.equal(again.identity().name, "阿布");
		assert.equal(again.identity().shape, "mochi");
		assert.deepEqual(again.identity().memory, { auto: true, learn_from_courses: true });
		assert.deepEqual(again.kindOf("s-bot"), { kind: "bot" });
		assert.deepEqual(again.kindOf("s-course"), { kind: "course", course_id: "42" });
		assert.deepEqual(again.kindOf("unknown"), { kind: "chat" });
		assert.equal(again.mark("s-bot"), 3);
		assert.equal((await stat(join(dir, "bot", "bot.json"))).mode & 0o777, 0o600);
		assert.equal((await stat(join(dir, "sessions-meta.json"))).mode & 0o777, 0o600);
		await again.forget("s-bot");
		assert.equal(again.identity().session_id, null);
		assert.equal(again.mark("s-bot"), 0);
	} finally {
		await done();
	}
});

test("proposals apply once, undo once and expire", async () => {
	const { bot, done } = await fresh();
	try {
		const p = await bot.propose({ kind: "download", title: "下载", lines: ["a"], op: { type: "download" }, undo: { type: "x" } });
		assert.equal(p.state, "pending");
		const ran = [];
		const r = await bot.transition(p.id, ["pending"], "applied", async (x) => (ran.push(x.op.type), { jobs: 2 }), (s) => `refused ${s}`);
		assert.deepEqual(r, { state: "applied", result: { jobs: 2 } });
		await assert.rejects(bot.transition(p.id, ["pending"], "applied", async () => ran.push("again"), (s) => `refused ${s}`), (e) => e.status === 409 && /refused applied/.test(e.message));
		assert.deepEqual(ran, ["download"]);
		await bot.transition(p.id, ["applied"], "undone", async () => ({ ok: true }), (s) => s);
		await assert.rejects(bot.transition(p.id, ["applied"], "undone", null, (s) => s), (e) => e.status === 409);

		const failing = await bot.propose({ kind: "task", title: "t", op: { type: "task" } });
		await assert.rejects(bot.transition(failing.id, ["pending"], "applied", async () => {
			throw new Error("boom");
		}, (s) => s));
		assert.equal(bot.proposal(failing.id).state, "failed");

		const old = await bot.propose({ kind: "plugin", title: "p", op: { type: "plugin" } });
		assert.equal(bot.proposal(old.id, Date.now() + PROPOSAL_TTL_MS + 1).state, "expired");
		await assert.rejects(Promise.resolve().then(() => bot.proposal("nope")), (e) => e.status === 404);
		const applied = await bot.propose({ kind: "course", title: "c", op: { type: "course" }, undo: { type: "course" }, applied: true });
		assert.deepEqual(bot.view(applied).state, "applied");
		assert.equal(bot.view(applied).undoable, true);
		assert.equal("op" in bot.view(applied), false);
	} finally {
		await done();
	}
});

test("turns drop context blocks, thinking and tool results", () => {
	const turns = turnsOf([
		{ role: "user", content: [{ type: "text", text: "<context>\npage: course\n</context>\n\n以后回答短一点" }] },
		{ role: "assistant", content: [{ type: "thinking", thinking: "secret plan" }, { type: "toolCall", name: "x" }] },
		{ role: "toolResult", content: [{ type: "text", text: "tool output" }] },
		{ role: "assistant", content: [{ type: "text", text: "好的" }] },
		{ role: "user", content: "第二个问题" },
	]);
	assert.deepEqual(turns, [
		{ user: "以后回答短一点", assistant: "好的" },
		{ user: "第二个问题", assistant: "" },
	]);
	const batch = consolidationBatch([{ id: "a", title: "A", start: 0, turns }]);
	assert.doesNotMatch(batch.transcript, /secret plan|tool output|page: course/);
	const long = consolidationBatch([{id: "big", start: 0, turns: [
		{user: "📝".repeat(TRANSCRIPT_CHARS), assistant: ""},
		{user: "next turn", assistant: ""},
	]}]);
	assert.equal(long.marks.get("big"), 1);
	assert.ok(long.transcript.length <= TRANSCRIPT_CHARS);
	assert.ok(long.transcript.isWellFormed());
	assert.match(long.transcript, /截断/);
	assert.doesNotMatch(long.transcript, /next turn/);
});

test("consolidation runs once at a time, moves marks only on success and logs", async () => {
	const { bot, done } = await fresh();
	try {
		let waiting = [{ id: "s1", title: "t", turns: [{ user: "我是土木的", assistant: "好" }] }];
		const events = [];
		let calls = 0;
		let fail = false;
		const c = new Consolidator(
			bot,
			{
				candidates: async () => waiting.map(c => ({...c, start: bot.mark(c.id)})),
				run: async (transcript) => {
					calls++;
					assert.match(transcript, /我是土木的/);
					if (fail) throw new Error("model down");
					await new Promise((r) => setTimeout(r, 20));
					return { changes: [{ path: "profile.md", action: "created" }], cost: 0.01, summary: "记下了专业" };
				},
				notify: (d) => events.push(d.kind),
			},
			{ idleMs: 10_000, turns: 6 },
		);
		const [a, b] = [c.now(), c.now()];
		assert.equal(a, b);
		const run = await a;
		assert.equal(run.status, "ok");
		assert.equal(bot.mark("s1"), 1);
		await c.running;
		assert.equal(calls, 2, "a trigger during a run runs once more after it");
		fail = true;
		waiting = [{ id: "s1", title: "t", turns: [{ user: "我是土木的", assistant: "好" }] }];
		const bad = await c.now();
		assert.equal(bad.status, "error");
		assert.equal(bot.mark("s1"), 2, "marks stay after a failure");
		waiting = [];
		assert.equal((await c.now()).status, "empty");
		const runs = await bot.runs();
		assert.deepEqual(runs.map((r) => r.status), ["empty", "error", "ok", "ok"]);
		assert.ok(events.includes("consolidated") && events.includes("failed"));
		c.stop();
	} finally {
		await done();
	}
});

test("six waiting turns consolidate without the idle wait; auto off does nothing", async () => {
	const { bot, done } = await fresh();
	try {
		let runs = 0;
		const six = Array.from({ length: 6 }, () => ({ user: "u", assistant: "a" }));
		const c = new Consolidator(bot, { candidates: async () => [{ id: "s", title: "t", start: 0, turns: six }], run: async () => (runs++, { changes: [] }), notify: () => {} }, { idleMs: 60_000, turns: 6 });
		await c.touch();
		await c.running;
		assert.equal(runs, 1);
		await bot.update({ memory: { auto: false } });
		await c.touch();
		assert.equal(c.running, null);
		assert.equal(runs, 1);
		c.stop();
	} finally {
		await done();
	}
});

test("only the first independent free chat becomes the startup thread", async (t) => {
	const { bot, dir, done } = await fresh();
	t.after(done);
	await bot.recordSession("pack", {kind: "course", course_id: "p"});
	await bot.recordSession("scheduled", {kind: "task"});
	assert.equal(bot.identity().session_id, null);
	await Promise.all(["first", "second"].map(id => bot.recordSession(id, {kind: "chat"})));
	const reopened = unitBot(dir);
	await reopened.load();
	assert.equal(reopened.identity().session_id, "first");
	assert.deepEqual(reopened.kindOf("second"), {kind: "chat"});
	assert.deepEqual(reopened.kindOf("pack"), {kind: "course", course_id: "p"});
	assert.deepEqual(reopened.kindOf("scheduled"), {kind: "task"});
});

test("consolidation resumes at the first deferred turn after a restart", async t => {
	const { bot, dir, done } = await fresh();
	t.after(done);
	const source = [
		{id: "recent", turns: [
			{user: "first:" + "a".repeat(15000), assistant: "", at: 50},
			{user: "second:" + "b".repeat(15000), assistant: "", at: 40},
		]},
		{id: "older", turns: [{user: "older turn", assistant: "", at: 20}]},
	];
	const received = [];
	function runner(state) {
		return new Consolidator(state, {
			candidates: async () => source.map(c => ({...c, start: state.mark(c.id), turns: c.turns.slice(state.mark(c.id))})),
			run: async (text, evidenceSince) => {
				received.push({text, evidenceSince});
				return {changes: []};
			},
			notify() {},
		});
	}
	const first = await runner(bot).now();
	assert.deepEqual([first.sessions, first.turns, bot.mark("recent"), bot.mark("older")], [1, 1, 1, 0]);
	assert.match(received[0].text, /first:/);
	assert.doesNotMatch(received[0].text, /second:|older turn/);
	assert.equal(received[0].evidenceSince, 50);
	const reopened = unitBot(dir);
	await reopened.load();
	const next = await runner(reopened).now();
	assert.deepEqual([next.sessions, next.turns, reopened.mark("recent"), reopened.mark("older")], [2, 2, 2, 1]);
	assert.match(received[1].text, /second:/);
	assert.match(received[1].text, /older turn/);
	assert.equal(received[1].evidenceSince, 20);
});

test("global consolidation never opens scoped or busy branches, including when pack learning is enabled", async t => {
	const { bot, done } = await fresh();
	t.after(done);
	await bot.update({memory: {learn_from_courses: true}});
	await bot.setKind("pack", {kind: "course", course_id: "algebra"});
	await bot.setKind("recurring", {kind: "task"});
	const now = Date.now();
	const ids = ["pack", "recurring", "busy", "free"];
	const opened = [];
	const sessions = {
		list: async () => ids.map((id, i) => ({id, modified: now - i, path: id})),
		open(path) {
			opened.push(path);
			assert.equal(path, "free");
			return {getBranch: () => [
				{type: "message", message: {role: "user", content: "my own goal", timestamp: now}},
				{type: "message", message: {role: "user", content: "canvas question", coursiveCanvas: {id: "lec:algebra"}}},
				{type: "message", message: {role: "assistant", content: "canvas answer", coursiveCanvas: {id: "lec:algebra"}}},
			]};
		},
	};
	const run = new Consolidator(bot, {
		candidates: () => globalConsolidationCandidates(bot, sessions, id => id === "busy", info => info.id),
		run: async (text, evidenceSince) => {
			assert.match(text, /my own goal/);
			assert.doesNotMatch(text, /canvas question|canvas answer/);
			assert.equal(evidenceSince, now);
			return {changes: []};
		},
		notify() {},
	});
	const result = await run.now();
	assert.deepEqual(opened, ["free"]);
	assert.equal(result.turns, 1);
	assert.deepEqual(ids.map(id => bot.mark(id)), [0, 0, 0, 1]);
});


test("a late consolidation result retains progress synced during the model call", async t => {
	const {bot, done} = await fresh();
	t.after(done);
	const run = new Consolidator(bot, {
		candidates: async () => [{id: "s", start: 0, turns: [{user: "one", assistant: "ok"}]}],
		run: async () => {
			await bot.setMarks({s: 5});
			return {changes: []};
		},
		notify() {},
	});
	await run.now();
	assert.equal(bot.mark("s"), 5);
});

test("a malformed synced index retains the last readable conversation scopes", async t => {
	const { bot, dir, done } = await fresh();
	t.after(done);
	await bot.setKind("lesson", { kind: "course", course_id: "fixture" });
	for (const bad of [null, [], { lesson: null }, { lesson: [] }]) {
		await writeFile(join(dir, "sessions-meta.json"), JSON.stringify(bad));
		await bot.fresh();
		assert.deepEqual(bot.kindOf("lesson"), { kind: "course", course_id: "fixture" });
		await assert.rejects(unitBot(dir).load(), /session index/);
	}
	assert.deepEqual(bot.kindOf("constructor"), { kind: "chat" });
});
