import assert from "node:assert/strict";
import { once } from "node:events";
import { mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { readArguments, readOptions, run, sessionFile, UsageError } from "./cli.mjs";
import { toolFailure } from "./desk-guidance.mjs";

async function desk(t, answer) {
	const dir = await mkdtemp(join(tmpdir(), "coursive-cli-"));
	const calls = [];
	let attached = 0;
	const server = createServer(async (req, res) => {
		let body = "";
		for await (const chunk of req) body += chunk;
		const attach = req.url === "/desk/app/attach";
		const key = req.headers.authorization.slice(7);
		if (attach) attached++;
		else calls.push({ tool: req.url.split("/").at(-1), key, args: JSON.parse(body) });
		const [status, value] = attach
			? [
					200,
					{ key: `key-${attached}`, expires_at: Math.floor(Date.now() / 1000) + 600, target_canvas_supported: true },
				]
			: answer(calls.at(-1));
		res.writeHead(status, { "Content-Type": "application/json" }).end(JSON.stringify(value));
	});
	server.listen(0, "127.0.0.1");
	await once(server, "listening");
	t.after(async () => {
		server.close();
		await rm(dir, { recursive: true, force: true });
	});
	await writeFile(
		join(dir, "app-desk.json"),
		JSON.stringify({ url: `http://127.0.0.1:${server.address().port}`, pair: "pair" }),
	);
	return { dir, calls, attached: () => attached };
}

test("arguments are pairs or one object, and options stand anywhere", () => {
	assert.deepEqual(readArguments(["target=lecture", "t=90", "lecture_id=007x", 'kinds=["video"]']), {
		target: "lecture",
		t: 90,
		lecture_id: "007x",
		kinds: ["video"],
	});
	assert.deepEqual(readArguments(['{"id":"12"}']), { id: "12" });
	assert.throws(() => readArguments(["target"]), UsageError);
	assert.throws(() => readArguments(["{oops"]), UsageError);
	assert.deepEqual(readOptions(["a", "--request", "r", "b=1"]), { options: { request: "r" }, rest: ["a", "b=1"] });
	assert.throws(() => readOptions(["--epoch"]), UsageError);
});

test("runs share one private session and exit with the outcome", async (t) => {
	const outcomes = { schedule: "done", home: "refused", tasks: "unknown", usage: "stale" };
	const { dir, calls, attached } = await desk(t, ({ args }) => [200, { state: outcomes[args.args.target] }]);
	for (const [target, code] of [
		["schedule", 0],
		["home", 3],
		["tasks", 6],
		["usage", 5],
	]) {
		const got = await run(["call", "app.open", `target=${target}`, "--request", "r1", "--epoch", "e"], dir);
		assert.equal(got.code, code, target);
	}
	assert.deepEqual(calls[0], {
		tool: "call_capability",
		key: "key-1",
		args: { id: "app.open", args: { target: "schedule" }, request_id: "r1", expected_epoch: "e" },
	});
	assert.equal(attached(), 1);
	if (process.platform !== "win32") assert.equal((await stat(join(dir, "cli-session.json"))).mode & 0o777, 0o600);
});

test("an expired session is replaced before the call runs, but a tracked write is not repeated", async (t) => {
	const { dir, calls, attached } = await desk(t, ({ key }) =>
		key === "key-1" ? [401, { error: "expired" }] : [200, { courses: [] }],
	);
	assert.deepEqual((await run(["call", "list_courses"], dir)).output, { courses: [] });
	assert.equal(attached(), 2);

	const writes = await desk(t, () => [401, { error: "expired" }]);
	await assert.rejects(run(["call", "create_course", "title=X"], writes.dir), /expired/);
	assert.equal(writes.calls.filter((c) => c.tool === "create_course").length, 1);
	assert.equal(await sessionFile(writes.dir).read(), null);
	assert.equal(calls.length, 2);
});

test("wrong usage never reaches Coursive", async (t) => {
	const { dir, calls } = await desk(t, () => [200, {}]);
	for (const words of [["dance"], ["describe"], ["call"], ["call", "no_such_tool"], ["undo", "a", "b"]])
		await assert.rejects(run(words, dir), UsageError, words.join(" "));
	await assert.rejects(run(["call", "list_lectures"], dir), (e) =>
		JSON.stringify(toolFailure(e)).includes("course_id"),
	);
	assert.equal(calls.length, 0);
	assert.match((await run([], dir)).output, /Exit codes/);
	assert.equal((await run(["tools", "ui_snapshot"], dir)).output.name, "ui_snapshot");
	await rm(join(dir, "app-desk.json"));
	await assert.rejects(run(["status"], dir), /启动/);
	assert.match(await readFile(new URL("./cli.mjs", import.meta.url), "utf8"), /^#!\/usr\/bin\/env node\n/);
});
