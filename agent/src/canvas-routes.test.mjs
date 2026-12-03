import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createServer} from "node:http";
import test from "node:test";

test("each canvas adapter sends the registered method and encoded path", async (t) => {
	const fixture = JSON.parse(await readFile(new URL("../../daemon/internal/server/testdata/canvas-library/routes.json", import.meta.url)));
	const received = [];
	const server = createServer(async (req, res) => {
		const chunks = [];
		for await (const chunk of req) chunks.push(chunk);
		received.push({url: new URL(req.url, "http://localhost"), method: req.method,
			auth: req.headers.authorization, body: Buffer.concat(chunks)});
		res.writeHead(200, {"Content-Type": "application/json"});
		res.end("{}");
	});
	await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
	t.after(() => new Promise(resolve => server.close(resolve)));
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	process.env.COURSIVE_TOKEN = "fixture";
	const api = await import("./daemon.mjs");
	const {id, card, draft, commit, conversation, attachment, media, object} = fixture.parameters;
	const source = "lectures/A + B.pdf";
	const bytes = Buffer.from([1, 2, 3]);
	const calls = {
		courseReviewTarget: () => api.courseReviewTarget(id),
		stageCourseReview: () => api.stageCourseReview(id, {canvas_id:"lec:one", session_id:"s1", turn_id:"u1", text:"Why study this?"}),
		listCanvases: () => api.listCanvases({pack_id:"pack-A", q:"线索 +?#", limit:7}),
		createCanvas: () => api.createCanvas(),
		patchCanvas: () => api.patchCanvas(id, {}),
		deleteCanvas: () => api.deleteCanvas(id, {onlyEmpty:true}),
		courseCanvasHome: () => api.courseCanvasHome(id),
		canvasTabs: () => api.canvasTabs(id),
		createCanvasTab: () => api.createCanvasTab(id, "Midterm"),
		listCanvasFolder: () => api.listCanvasFolder(id, "notes"),
		createCanvasFolder: () => api.createCanvasFolder(id, "notes"),
		moveCanvasFile: () => api.moveCanvasFile(id, source, "notes/book.pdf"),
		readCanvasFile: async () => (await api.readCanvasFile(id, source)).cancel(),
		uploadCanvasFile: () => api.uploadCanvasFile(id, source, bytes),
		parseFolderPDF: () => api.parseFolderPDF(id, source),
		placeCanvasFile: () => api.placeCanvasFile(id, source),
		readCanvasDocument: () => api.readCanvasDocument(id),
		saveCanvasRecoveryCopy: () => api.saveCanvasRecoveryCopy(id, {}),
		saveCanvasDocument: () => api.saveCanvasDocument(id, {}),
		readCanvasViewport: () => api.readCanvasViewport(id),
		saveCanvasViewport: () => api.saveCanvasViewport(id, {}),
		readCanvasMemory: () => api.readCanvasMemory(id),
		saveCanvasMemory: () => api.saveCanvasMemory(id, {}),
		patchCardMemory: () => api.patchCardMemory(id, card, {}),
		forkCard: () => api.forkCard(id, {source_canvas_id:id, source_card_id:card, x:1, y:2}),
		readCanvasOriginal: () => api.readCanvasOriginal(id, card),
		readCanvasCardNote: () => api.readCanvasCardNote(id, card),
		saveCanvasCardNote: () => api.saveCanvasCardNote(id, card, "note", "", "updated"),
		listCanvasDrafts: () => api.listCanvasDrafts(id),
		createCanvasDraft: () => api.createCanvasDraft(id, {title:"Review"}, "fixture-hash"),
		applyCanvasDraft: () => api.applyCanvasDraft(id, draft, []),
		rejectCanvasDraft: () => api.rejectCanvasDraft(id, draft, ["op-one"]),
		listCanvasCommits: () => api.listCanvasCommits(id),
		revertCanvasCommit: () => api.revertCanvasCommit(id, commit),
		reportCanvasTrace: () => api.reportCanvasTrace(id, {}),
		readCanvasContext: () => api.readCanvasContext(id, {objects:["lesson","copy"], object_video_ms:{lesson:4500}, video_ranges:{copy:[1000,3000]}}),
		listCanvasSidebarThreads: () => api.listCanvasSidebarThreads(id),
		canvasConversation: () => api.canvasConversation(id, conversation),
		saveCanvasConversation: () => api.saveCanvasConversation(id, conversation, {}),
		exportCanvasBundle: () => api.exportCanvasBundle(id, true),
		importCanvasBundle: () => api.importCanvasBundle(bytes),
		importCanvasAsset: () => api.importCanvasAsset(id, "A & B+图.png", bytes),
		attachCanvasLecture: () => api.attachCanvasLecture(id, "pack-A", "lecture-B"),
		attachCanvasMaterial: () => api.attachCanvasMaterial(id, "pack-A", source),
		listCanvasMaterials: () => api.listCanvasMaterials(id),
		importCanvasMaterial: () => api.importCanvasMaterial(id, source),
		readCanvasPDFPage: () => api.readCanvasPDFPage(id, source, 3),
		prepareCanvasMedia: () => api.prepareCanvasMedia(id, {}),
		canvasMediaTask: () => api.canvasMediaTask(id, media),
		cancelCanvasMedia: () => api.cancelCanvasMedia(id, media),
		canvasMediaFilePath: () => api.fetchBytes(api.canvasMediaFilePath(id, object)),
		uploadCanvasAttachment: () => api.uploadCanvasAttachment(id, bytes, {}),
		readCanvasAttachment: () => api.readCanvasAttachment(id, attachment),
		canvasAttachmentImagePath: () => api.fetchBytes(api.canvasAttachmentImagePath(id, attachment)),
		searchCanvasSources: () => api.searchCanvasSources(id, "needle"),
		readCanvasSource: () => api.readCanvasSource(id, {}),
		resolveCanvasSource: () => api.resolveCanvasSource(id, {}),
	};
	assert.deepEqual(Object.keys(calls).sort(), Object.keys(fixture.routes).sort());
	for (const [name, route] of Object.entries(fixture.routes)) {
		await calls[name]();
		assert.equal(received.length, 1, name);
		const request = received.shift();
		const [method, path] = route.split(" ");
		const segments = path.split("/").map(s => s.startsWith("{") ? fixture.parameters[s.slice(1, -1)] : s);
		assert.equal(request.method, method, name);
		assert.deepEqual(request.url.pathname.split("/").map(decodeURIComponent), segments, name);
		assert.deepEqual(Object.fromEntries(request.url.searchParams), fixture.queries[name] ?? {}, name);
		assert.equal(request.auth, "Bearer fixture", name);
		if (fixture.bodies[name]) assert.deepEqual(JSON.parse(request.body), fixture.bodies[name], name);
	}
});
