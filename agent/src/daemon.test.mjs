import test from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";

test("canvas image fetch stops reading an oversized stream before buffering it all", async () => {
	const server = createServer((_req, res) => {
		res.writeHead(200, { "Content-Type": "image/png" });
		res.write(Buffer.alloc(64));
	});
	await new Promise((r) => server.listen(0, "127.0.0.1", r));
	const prior = process.env.COURSIVE_URL;
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	try {
		const { fetchBytes } = await import("./daemon.mjs?bounded-stream-test");
		await assert.rejects(fetchBytes("/image", { maxBytes: 32, signal: AbortSignal.timeout(1000) }), /图像超过/);
	} finally {
		if (prior === undefined) delete process.env.COURSIVE_URL;
		else process.env.COURSIVE_URL = prior;
		server.closeAllConnections();
		await new Promise((r) => server.close(r));
	}
});

test("host-only routes carry the host key, which child processes do not inherit", async () => {
	const seen = [];
	const server = createServer((req, res) => {
		seen.push([req.method, req.url, req.headers["x-coursive-host-key"] ?? null]);
		res.writeHead(200, { "Content-Type": "application/json" });
		res.end("{}");
	});
	await new Promise((r) => server.listen(0, "127.0.0.1", r));
	const prior = process.env.COURSIVE_URL;
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	process.env.COURSIVE_HOST_KEY = "host-fixture";
	try {
		const { api, commitSessionKind, commitTaskIndex, conversationStore, hostApi } =
			await import("./daemon.mjs?host-key-test");
		assert.equal(process.env.COURSIVE_HOST_KEY, undefined);
		await api("GET", "/api/courses");
		await hostApi("POST", "/api/plugins/index/tutor/stage", { version: "0.1.0" });
		await commitSessionKind("s", { kind: "chat" });
		await commitTaskIndex(null, "{}");
		const id = "device:A/turn?#";
		const path = "/api/agent/conversations/device%3AA%2Fturn%3F%23";
		await conversationStore.list();
		await conversationStore.read(id);
		await conversationStore.write(id, { log: "test" });
		await conversationStore.remove(id, "a+b");
		assert.deepEqual(seen, [
			["GET", "/api/courses", null],
			["POST", "/api/plugins/index/tutor/stage", "host-fixture"],
			["PUT", "/api/agent/session-metadata/s", "host-fixture"],
			["PUT", "/api/agent/task-index", "host-fixture"],
			["GET", "/api/agent/conversations", "host-fixture"],
			["GET", path, "host-fixture"],
			["PUT", path, "host-fixture"],
			["DELETE", path + "?revision=a%2Bb", "host-fixture"],
		]);
	} finally {
		delete process.env.COURSIVE_HOST_KEY;
		if (prior === undefined) delete process.env.COURSIVE_URL;
		else process.env.COURSIVE_URL = prior;
		server.closeAllConnections();
		await new Promise((r) => server.close(r));
	}
});

test("daemon HTTP failures retain their status across JSON and binary requests", async (t) => {
	let status = 409;
	let body = '{"error":"revision conflict"}';
	const server = createServer((req, res) => {
		req.resume();
		res.writeHead(status);
		res.end(body);
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	t.after(() => new Promise((resolve) => server.close(resolve)));
	const prior = process.env.COURSIVE_URL;
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	let client;
	try {
		client = await import("./daemon.mjs?status-contract");
	} finally {
		if (prior === undefined) delete process.env.COURSIVE_URL;
		else process.env.COURSIVE_URL = prior;
	}
	const calls = [
		() => client.get("/health"),
		() => client.api("POST", "/api/attachments/preview", { ref: "fixture" }),
		() => client.fetchBytes("/image"),
		() => client.fetchBytes("/api/attachments/file", { post: { ref: "fixture" } }),
	];
	for (const call of calls) {
		await assert.rejects(call(), { status, message: "revision conflict" });
	}
	status = 502;
	for (const raw of ["<html>proxy detail</html>", "null", '{"error":{}}', "x".repeat(128 * 1024)]) {
		body = raw;
		for (const call of calls) {
			await assert.rejects(call(), (err) => err.status === 502 && /HTTP 502$/.test(err.message));
		}
	}
});

test("parallel scheduled and interactive requests use separate credentials", async (t) => {
	const server = createServer((req, res) => res.end(JSON.stringify(req.headers.authorization)));
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	t.after(() => new Promise((resolve) => server.close(resolve)));
	const env = ["COURSIVE_URL", "COURSIVE_TOKEN", "COURSIVE_SCHEDULED_TOKEN"];
	const previous = env.map((key) => process.env[key]);
	try {
		process.env.COURSIVE_URL = "http://127.0.0.1:" + server.address().port;
		process.env.COURSIVE_TOKEN = "interactive-fixture";
		process.env.COURSIVE_SCHEDULED_TOKEN = "scheduled-fixture";
		const client = await import("./daemon.mjs?scoped-access-test");
		assert.equal(process.env.COURSIVE_SCHEDULED_TOKEN, undefined);
		const results = await Promise.all([
			client.withScheduledAccess(async () => {
				await new Promise((resolve) => setImmediate(resolve));
				return client.get("/api/notes");
			}),
			client.get("/api/notes"),
		]);
		assert.deepEqual(results, ["Bearer scheduled-fixture", "Bearer interactive-fixture"]);
		const missing = await import("./daemon.mjs?missing-scheduled-test");
		await assert.rejects(
			missing.withScheduledAccess(() => missing.get("/api/notes")),
			/credential unavailable/,
		);
	} finally {
		env.forEach((key, i) => {
			if (previous[i] === undefined) delete process.env[key];
			else process.env[key] = previous[i];
		});
	}
});

test("document conversion progress excludes the upload challenge and source pages", async (t) => {
	const calls = [];
	const server = createServer((req, res) => {
		calls.push([req.method, req.url]);
		res.writeHead(200, { "Content-Type": "application/json" });
		res.end(
			JSON.stringify({
				state: "running",
				review: { challenge: "example" },
				result: { pages: [{ markdown: "private" }] },
			}),
		);
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	t.after(() => new Promise((resolve) => server.close(resolve)));
	const prior = process.env.COURSIVE_URL;
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	try {
		const { documentParseProgress } = await import("./daemon.mjs?document-progress");
		assert.deepEqual(await documentParseProgress("nb:book", "task"), { state: "running", awaitingReview: true });
		assert.deepEqual(calls, [["GET", "/api/canvases/nb%3Abook/media/task"]]);
	} finally {
		if (prior === undefined) delete process.env.COURSIVE_URL;
		else process.env.COURSIVE_URL = prior;
	}
});
