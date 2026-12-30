// Builds the iPad bundle and runs it in Node without the APIs that iPadOS 17.0
// lacks. ios-ipa.yml runs the same bundle in WebKit; this check needs no Mac.
import test, { after, before } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { Worker } from "node:worker_threads";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
let out;
before(async () => {
	out = await mkdtemp(join(tmpdir(), "coursive-ios-"));
	execFileSync(process.execPath, [join(root, "scripts/ios-bundle.mjs"), out], {
		stdio: "pipe",
		env: { ...process.env, COURSIVE_TEST_BUNDLE: "1" },
	});
});
after(() => rm(out, { recursive: true, force: true }));

const webWorker = `
const { parentPort, workerData } = require("node:worker_threads");
const Native = Symbol;
const Old = function Symbol(name) { return Native(name); };
for (const key of Reflect.ownKeys(Native))
	if (!["dispose", "asyncDispose"].includes(key))
		Object.defineProperty(Old, key, Object.getOwnPropertyDescriptor(Native, key));
globalThis.Symbol = Old;
delete Map.groupBy;
globalThis.self = globalThis;
globalThis.location = { origin: "http://127.0.0.1:1", href: "http://127.0.0.1:1/host.html" };
globalThis.postMessage = (value) => parentPort.postMessage(value);
// The daemon: file storage in a temporary folder, and a socket that opens at once.
const fs = require("node:fs");
const { dirname, join } = require("node:path");
const { bundle, data } = workerData;
const local = (path) => (path.startsWith("/bundled/") ? join(dirname(bundle), path.slice(8)) : join(data, path));
const describe = (file, name) => {
	const info = fs.statSync(file);
	return { name, file: info.isFile(), dir: info.isDirectory(), link: false, size: info.size, mtimeMs: info.mtimeMs };
};
const operations = {
	read: (file) => fs.readFileSync(file).toString("base64"),
	stat: (file) => describe(file),
	list: (file) => fs.readdirSync(file).map((name) => describe(join(file, name), name)),
	write: (file, { bytes, exclusive }) => fs.writeFileSync(file, bytes, { encoding: "base64", flag: exclusive ? "wx" : "w" }),
	append: (file, { bytes }) => fs.appendFileSync(file, bytes, "base64"),
	mkdir: (file, { recursive }) => void fs.mkdirSync(file, { recursive }),
	remove: (file, { recursive }) => fs.rmSync(file, { recursive }),
	rename: (file, { to }) => fs.renameSync(file, local(to)),
};
function storage(body) {
	const { op, path, ...options } = JSON.parse(body);
	try {
		return [200, JSON.stringify(operations[op](local(path), options) ?? {})];
	} catch (error) {
		return [404, JSON.stringify({ code: error.code ?? String(error) })];
	}
}
globalThis.fetch = async (...args) => {
	const request = new Request(...args);
	if (!request.url.endsWith("/_ipad/fs")) return new Response("{}", { status: 404 });
	const [status, text] = storage(await request.text());
	return new Response(text, { status });
};
globalThis.XMLHttpRequest = class {
	open() {}
	setRequestHeader() {}
	send(body) { [this.status, this.responseText] = storage(body); }
};
globalThis.WebSocket = class {
	static OPEN = 1;
	readyState = 1;
	constructor() { setImmediate(() => this.onopen()); }
	send(frame) { parentPort.postMessage({ sent: JSON.parse(frame) }); }
};
// Listen first: the bundle's zone.js patches listeners added after it loads.
parentPort.once("message", async (data) => {
	await import(require("node:url").pathToFileURL(bundle));
	globalThis.onmessage({ data });
});
`;

/** Runs a bundled worker, sends it `input` and resolves with its first answer. */
async function run(t, file, input) {
	const data = await mkdtemp(join(out, "data-"));
	await Promise.all(["agent", "library"].map((name) => mkdir(join(data, name))));
	const worker = new Worker(webWorker, { eval: true, workerData: { bundle: join(out, file), data } });
	t.after(() => worker.terminate());
	return new Promise((resolve, reject) => {
		worker.on("error", reject);
		worker.on("message", resolve);
		worker.postMessage(input);
	});
}

test("the iPad assistant host starts and reports ready", { timeout: 60_000 }, async (t) => {
	const answer = await run(t, "ios-host.bundle.js", {
		origin: "http://127.0.0.1:1",
		token: "fixture",
		hostKey: "fixture-key",
		scheduledToken: "fixture",
	});
	assert.deepEqual(answer, { sent: { kind: "ready", key: "fixture-key" } });
});

test("the iPad code sandbox returns values and reports a script's mistakes", { timeout: 60_000 }, async (t) => {
	const wasm = await WebAssembly.compile(await readFile(join(out, "quickjs.wasm")));
	const execute = (code) =>
		run(t, "codemode-worker.js", {
			init: {
				wasm,
				code,
				tools: [],
				globals: [],
				pendingNamespaces: [],
				store: {},
				interrupt: new SharedArrayBuffer(4),
			},
		});
	const result = await execute("return 6*7");
	assert.deepEqual([result.ok, result.value], [true, "42"]);
	assert.match(JSON.stringify(await execute("return (")), /SyntaxError/);
});
