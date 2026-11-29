import assert from "node:assert/strict";
import { chmod, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Bot, Consolidator, PROPOSAL_TTL_MS, transcriptOf, turnsOf, validateBotPatch } from "./bot.mjs";

async function fresh() {
	const dir = await mkdtemp(join(tmpdir(), "coursive-bot-"));
	const bot = new Bot(dir);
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
		const again = new Bot(dir);
		await again.load();
		assert.deepEqual([again.identity().name, again.identity().shape, again.identity().color, again.mark("s")], ["阿布", "capsule", "green", 1]);
	} finally {
		await done();
	}
});

test("a partial sync cannot publish mixed bot state or run a stale proposal", async () => {
	const { bot, done } = await fresh();
	try {
		await bot.update({ name: "before" });
		const p = await bot.propose({ kind: "task", title: "Review", op: { type: "task" } });
		const proposals = await readFile(bot.proposalsFile);
		const replacement = JSON.stringify({ ...bot.state, name: "incoming" });
		await writeFile(bot.file, replacement);
		for (const incomplete of ["{", "{}", "null"]) {
			await writeFile(bot.proposalsFile, incomplete);
			await bot.fresh();
			assert.equal(bot.identity().name, "before");
			let calls = 0;
			await assert.rejects(bot.transition(p.id, ["pending"], "applied", () => { calls++; }, String));
			assert.equal(calls, 0);
			await assert.rejects(bot.update({ name: "local" }));
			assert.equal(await readFile(bot.proposalsFile, "utf8"), incomplete);
			assert.equal(await readFile(bot.file, "utf8"), replacement);
		}
		await writeFile(bot.proposalsFile, proposals);
		await bot.fresh();
		assert.equal(bot.identity().name, "incoming");
		await bot.transition(p.id, ["pending"], "applied", () => "ok", String);
		assert.equal(bot.proposal(p.id).state, "applied");
	} finally {
		await done();
	}
});

test("a file replacement during refresh prevents publication until the next read", async () => {
	const { bot, done } = await fresh();
	try {
		await bot.update({ name: "before" });
		await bot.fresh();
		await writeFile(bot.file, JSON.stringify({ ...bot.state, name: "first copy" }));
		const signature = bot.signature.bind(bot);
		let scans = 0;
		bot.signature = async () => {
			if (++scans === 2) await writeFile(bot.file, JSON.stringify({ ...bot.state, name: "last copy" }));
			return signature();
		};
		await assert.rejects(bot.update({ name: "local" }), (e) => e.status === 409);
		assert.equal(bot.identity().name, "before");
		await bot.fresh();
		assert.equal(bot.identity().name, "last copy");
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
		const again = new Bot(dir);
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

		const material = await bot.propose({ kind: "course_files", title: "整理资料", op: {type:"course_files", id:"batch"} });
		await assert.rejects(bot.transition(material.id, ["pending"], "applied", async () => {
			throw Object.assign(new Error("资料正在同步，请稍后重试"), {status:409});
		}, s => s));
		assert.equal(bot.proposal(material.id).state,"pending");
		assert.equal((await bot.transition(material.id, ["pending"], "applied", async () => ({ok:true}), s=>s)).state,"applied");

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
	const t = transcriptOf([{ id: "a", title: "A", turns }]);
	assert.doesNotMatch(t, /secret plan|tool output|page: course/);
	const long = transcriptOf(
		Array.from({ length: 10 }, (_, i) => ({ id: `${i}`, title: `${i}`, turns: [{ user: "x".repeat(5000), assistant: "y" }] })),
		12_000,
	);
	assert.ok(long.length <= 12_000);
	assert.match(long, /截断/);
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
				candidates: async () => waiting,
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
		const c = new Consolidator(bot, { candidates: async () => [{ id: "s", title: "t", turns: six }], run: async () => (runs++, { changes: [] }), notify: () => {} }, { idleMs: 60_000, turns: 6 });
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

test("a failed write cannot publish a bot preference, session, mark, kind or proposal", async () => {
	const { dir, done } = await fresh();
	try {
		const bot = new Bot(join(dir, "not-created"));
		await assert.rejects(bot.update({ name: "Unpublished", memory: { learn_from_courses: true } }), { code: "ENOENT" });
		assert.equal(bot.identity().name, "小 C");
		assert.equal(bot.identity().memory.learn_from_courses, false);
		await assert.rejects(bot.setSession("ghost-session"), { code: "ENOENT" });
		assert.equal(bot.identity().session_id, null);
		await assert.rejects(bot.setMarks({ session: 9 }), { code: "ENOENT" });
		assert.equal(bot.mark("session"), 0);
		await assert.rejects(bot.setKind("session", { kind: "course", course_id: 3 }), { code: "ENOENT" });
		assert.deepEqual(bot.kindOf("session"), { kind: "chat" });
		await assert.rejects(bot.propose({ kind: "task", title: "absent", op: { type: "task" } }), { code: "ENOENT" });
		assert.equal(bot.proposals.length, 0);

		await bot.load();
		await bot.update({ name: "Saved" });
		const reopened = new Bot(join(dir, "not-created"));
		await reopened.load();
		assert.equal(reopened.identity().name, "Saved");
		assert.equal(reopened.identity().memory.learn_from_courses, false);
		assert.equal(reopened.mark("session"), 0);
	} finally {
		await done();
	}
});

test("failed bot writes cannot leak into the next successful edit", async () => {
	const { bot, done } = await fresh();
	try {
		await assert.rejects(bot.setMarks({ bogus: 1n }), TypeError);
		await bot.setSession("second-edit");
		const disk = JSON.parse(await readFile(bot.file, "utf8"));
		assert.deepEqual(disk.marks, {});
		assert.equal(disk.session_id, "second-edit");
	} finally {
		await done();
	}
});

test("forget retries just the unfinished cleanup after the identity write fails", {
	skip: process.platform === "win32" || process.getuid?.() === 0,
}, async () => {
	const { bot, dir, done } = await fresh();
	try {
		await bot.setSession("removed");
		await bot.setKind("removed", { kind: "bot" });
		await bot.setKind("other", { kind: "course", course_id: "os" });
		await bot.setMarks({ removed: 3, other: 2 });
		await chmod(bot.dir, 0o500);
		try {
			await assert.rejects(bot.forget("removed"), { code: "EACCES" });
			assert.equal(bot.state.session_id, "removed");
			assert.equal(bot.mark("removed"), 3);
			assert.equal(Object.hasOwn(bot.meta, "removed"), false);
			assert.deepEqual(bot.meta, JSON.parse(await readFile(bot.metaFile, "utf8")));
			assert.deepEqual(bot.state, JSON.parse(await readFile(bot.file, "utf8")));
		} finally {
			await chmod(bot.dir, 0o700);
		}
		await bot.forget("removed");
		const reopened = new Bot(dir);
		await reopened.load();
		assert.equal(reopened.identity().session_id, null);
		assert.equal(reopened.mark("removed"), 0);
		assert.equal(reopened.mark("other"), 2);
		assert.deepEqual(reopened.kindOf("other"), { kind: "course", course_id: "os" });
	} finally {
		await done();
	}
});

test("concurrent consolidation history publications keep the last hundred in submission order", async () => {
	const { bot, done } = await fresh();
	try {
		await writeFile(bot.runsFile, '{"id":"legacy"}\npartial\n');
		await Promise.all(Array.from({ length: 105 }, (_, i) => bot.addRun({ id: String(i) })));
		const ids = (await bot.runs()).map((r) => r.id);
		assert.deepEqual(ids, Array.from({ length: 100 }, (_, i) => String(104 - i)));
		const disk = (await readFile(bot.runsFile, "utf8")).trimEnd().split("\n").map((line) => JSON.parse(line).id);
		assert.deepEqual(disk, [...ids].reverse());
		assert.equal((await stat(bot.runsFile)).mode & 0o777, 0o600);
	} finally {
		await done();
	}
});

test("turning automatic memory off cancels an idle run but permits an explicit run", async (t) => {
	const { bot, done } = await fresh();
	t.mock.timers.enable({ apis: ["setTimeout"] });
	let calls = 0;
	const c = new Consolidator(bot, {
		candidates: async () => [{ id: "s", turns: [{ user: "question", assistant: "answer" }] }],
		run: async () => { calls++; return { changes: [] }; }, notify: () => {},
	}, { idleMs: 100 });
	try {
		await c.touch();
		await bot.update({ memory: { auto: false } });
		t.mock.timers.tick(101);
		await c.running;
		assert.equal(calls, 0);
		await c.now();
		assert.equal(calls, 1);
	} finally {
		c.stop();
		await done();
	}
});

test("a queued automatic trigger rechecks consent and an explicit follow-up takes priority", async () => {
	const { bot, done } = await fresh();
	try {
		for (const manualFollowUp of [false, true]) {
			await bot.update({ memory: { auto: true } });
			let signalStart, finish;
			const started = new Promise((resolve) => { signalStart = resolve; });
			const hold = new Promise((resolve) => { finish = resolve; });
			let calls = 0;
			const c = new Consolidator(bot, {
				candidates: async () => [{ id: "s", turns: [{ user: "q", assistant: "a" }] }],
				run: async () => {
					calls++;
					signalStart();
					await hold;
					return { changes: [] };
				}, notify: () => {},
			}, { turns: 1 });
			const first = c.now();
			await started;
			if (manualFollowUp) c.now();
			await c.touch();
			await bot.update({ memory: { auto: false } });
			finish();
			await first;
			await c.running;
			assert.equal(calls, manualFollowUp ? 2 : 1);
			c.stop();
		}
	} finally {
		await done();
	}
});
