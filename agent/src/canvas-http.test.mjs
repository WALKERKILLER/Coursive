import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import test from "node:test";

test("canvas HTTP adapters match the daemon's authenticated library fixture", async (t) => {
	const cases = JSON.parse(await readFile(new URL("../../daemon/internal/server/testdata/canvas-library/http.json", import.meta.url)));
	const received = [];
	const server = createServer(async (req, res) => {
		const response = cases[received.length];
		const chunks = [];
		for await (const chunk of req) chunks.push(chunk);
		const raw = Buffer.concat(chunks).toString();
		received.push({
			method: req.method, path: req.url.split("/").map(decodeURIComponent).join("/"),
			auth: req.headers.authorization, body: raw ? JSON.parse(raw) : undefined,
		});
		res.writeHead(response.status, {"Content-Type": "application/json"});
		res.end(JSON.stringify(response.response));
	});
	await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
	t.after(() => new Promise(resolve => server.close(resolve)));
	// Node runs this test file in its own process.
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	process.env.COURSIVE_TOKEN = "fixture";
	const api = await import("./daemon.mjs");
	const id = "nb:" + "a".repeat(32);
	for (const step of cases) {
		const {note_id, base_body, body} = step.body ?? {};
		const owner = step.canvas_id ?? id;
		const calls = {
			prepareCanvasMedia: () => api.prepareCanvasMedia(owner, step.body),
			canvasMediaTask: () => api.canvasMediaTask(owner, "job"),
			cancelCanvasMedia: () => api.cancelCanvasMedia(owner, "job"),
			createCanvasFolder: () => api.createCanvasFolder(id, step.body.path),
			listCanvasFolder: () => api.listCanvasFolder(id, "notes"),
			moveCanvasFile: () => api.moveCanvasFile(id, step.body.path, step.body.to),
			readCanvasDocument: () => api.readCanvasDocument(id),
			readCanvasMemory: () => api.readCanvasMemory(id),
			listCanvasDrafts: () => api.listCanvasDrafts(id),
			listCanvasCommits: () => api.listCanvasCommits(id),
			listCanvasSidebarThreads: () => api.listCanvasSidebarThreads(id),
			readCanvasOriginal: () => api.readCanvasOriginal(id, "reading"),
			readCanvasCardNote: () => api.readCanvasCardNote(id, "reading"),
			saveCanvasCardNote: () => api.saveCanvasCardNote(id, "reading", note_id, base_body, body),
			readCanvasViewport: () => api.readCanvasViewport(id),
			saveCanvasViewport: () => api.saveCanvasViewport(id, step.body),
		};
		const request = calls[step.operation]();
		if (step.status < 400) assert.deepEqual(await request, step.response);
		else await assert.rejects(request, {status: step.status, message: step.response.error});
		assert.deepEqual(received.at(-1), {
			method: step.method, path: step.path, auth: "Bearer fixture", body: step.body,
		});
	}
	assert.equal(received.length, cases.length);
});
