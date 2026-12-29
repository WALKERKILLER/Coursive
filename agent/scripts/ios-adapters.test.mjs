import test from "node:test";
import assert from "node:assert/strict";
import { build, transform } from "esbuild";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { Worker } from "node:worker_threads";
import { StringDecoder } from "../ios/string-decoder.mjs";
import { createInterface } from "../ios/readline.mjs";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
test("JSONL decoding preserves Unicode across read boundaries", async () => {
	const content = Buffer.from("ab中文\r\n尾");
	const decoder = new StringDecoder();
	assert.equal(decoder.write(content.subarray(0, 3)) + decoder.end(content.subarray(3)), "ab中文\r\n尾");
	async function* chunks() {
		for (const byte of content) yield Uint8Array.of(byte);
	}
	assert.deepEqual(await Array.fromAsync(createInterface({ input: chunks() })), ["ab中文", "尾"]);
});

test("scheduled and interactive tools keep their own bearer across concurrent awaits", async () => {
	const source = `
  import "zone.js";
  async function probe() {
  process.env.COURSIVE_TOKEN="interactive-fixture";
  process.env.COURSIVE_SCHEDULED_TOKEN="scheduled-fixture";
  globalThis.fetch=async(url,init)=>new Response(JSON.stringify(init.headers.Authorization));
  const {withScheduledAccess,get}=await import("./src/daemon.mjs");
  async function turn(){await new Promise(done=>setTimeout(done,1));return await get("/api/agent/status");}
  const result=await Promise.all([withScheduledAccess(turn),turn(),withScheduledAccess(turn)]);
  process.stdout.write(JSON.stringify(result));
  }
  probe().catch(error => { console.error(error); process.exitCode=1; });
 `;
	const out = await build({
		stdin: { contents: source, resolveDir: root },
		bundle: true,
		platform: "node",
		format: "esm",
		write: false,
		alias: { "node:async_hooks": resolve(root, "ios/async-context.mjs") },
	});
	const lowered = await transform(out.outputFiles[0].text, {
		format: "esm",
		supported: { "async-await": false, "async-generator": false },
	});
	const result = execFileSync(process.execPath, ["--input-type=module"], {
		input: lowered.code,
		encoding: "utf8",
	});
	assert.deepEqual(JSON.parse(result), [
		"Bearer scheduled-fixture",
		"Bearer interactive-fixture",
		"Bearer scheduled-fixture",
	]);
});

test("iPad usage appends through the private file bridge without replacing existing records", async t => {
	const { configure } = await import("../ios/connection.mjs");
	const { open } = await import("../ios/fs-promises.mjs");
	globalThis.location = { origin: "http://127.0.0.1:1" };
	t.after(() => { delete globalThis.location; });
	configure({ origin: globalThis.location.origin, hostKey: "fixture" });
	let text = "first\n";
	t.mock.method(globalThis, "fetch", async (_url, init) => {
		const request = JSON.parse(init.body);
		assert.equal(request.op, "append");
		assert.equal(request.path, "/agent/usage.jsonl");
		text += Buffer.from(request.bytes, "base64").toString();
		return Response.json({});
	});
	const file = await open("/agent/usage.jsonl", "a+");
	await file.appendFile("第二行\n");
	await file.close();
	assert.equal(text, "first\n第二行\n");
	await assert.rejects(file.appendFile("after close"));
});

test("the iPad bundle builds and runs code without APIs newer than iPadOS 17.0", async t => {
	const out = await mkdtemp(join(tmpdir(), "coursive-ios-"));
	t.after(() => rm(out, { recursive: true, force: true }));
	execFileSync(process.execPath, [join(root, "scripts/ios-bundle.mjs"), out], { stdio: "pipe" });
	const wasm = await WebAssembly.compile(await readFile(join(out, "quickjs.wasm")));
	const run = code => new Promise((done, fail) => {
		const worker = new Worker(`
  const {parentPort,workerData}=require("node:worker_threads");
  const Native=Symbol;
  const old=function Symbol(name){return Native(name);};
  for(const key of Reflect.ownKeys(Native))
   if(!["dispose","asyncDispose"].includes(key)) Object.defineProperty(old,key,Object.getOwnPropertyDescriptor(Native,key));
  globalThis.Symbol=old;
  delete Map.groupBy;
  globalThis.self=globalThis;
  globalThis.postMessage=value=>parentPort.postMessage(value);
  import(workerData).then(()=>{
   parentPort.on("message",data=>globalThis.onmessage({data}));
   parentPort.postMessage({type:"loaded"});
  });
 `, { eval: true, workerData: pathToFileURL(join(out, "codemode-worker.js")).href });
		t.after(() => worker.terminate());
		worker.on("error", fail);
		worker.on("message", message => {
			if (message.type === "loaded") worker.postMessage({ init: {
				wasm, code, tools: [], globals: [], pendingNamespaces: [], store: {}, interrupt: new SharedArrayBuffer(4),
			} });
			if (message.type === "done" || message.type === "crash") done(message);
		});
	});
	const result = await run("return 6*7");
	assert.deepEqual([result.ok, result.value], [true, "42"]);
	// Reporting a script's own mistake takes the path that needs Symbol.dispose.
	const broken = await run("return (");
	assert.match(JSON.stringify(broken), /SyntaxError/);
});
