import test from "node:test";
import assert from "node:assert/strict";
import { build, transform } from "esbuild";
import { execFileSync } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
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
