import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test, { after } from "node:test";

const dir = await mkdtemp(join(tmpdir(), "coursive-model-config-"));
after(() => rm(dir, { recursive: true, force: true }));
process.env.AGENT_DATA_DIR = dir;
const { ModelPipeline } = await import("./models.mjs");
const prefsFile = join(dir, "assistant.json");

test("a failed preference publication cannot change the active approval mode", async () => {
	const pipeline = new ModelPipeline();
	const notifications = [];
	pipeline.onChange(() => notifications.push(pipeline.prefs.approval));
	await pipeline.setPrefs({ approval: "ask" });
	if (process.platform !== "win32" && process.getuid?.() !== 0) {
		await chmod(dir, 0o500);
		try {
			await assert.rejects(pipeline.setPrefs({ approval: "auto" }), { code: "EACCES" });
			assert.equal(JSON.parse(await readFile(prefsFile, "utf8")).approval, "ask");
			assert.equal(pipeline.prefs.approval, "ask");
			assert.deepEqual(notifications, ["ask"]);
		} finally {
			await chmod(dir, 0o700);
		}
	}
	await rm(prefsFile);
	await mkdir(prefsFile);
	try {
		await assert.rejects(pipeline.setPrefs({ approval: "auto" }));
		assert.equal(pipeline.prefs.approval, "ask");
		assert.deepEqual(notifications, ["ask"]);
	} finally {
		await rm(prefsFile, { recursive: true });
	}
});

test("preference patches retain synced and unknown fields and refuse malformed data", async () => {
	const pipeline = new ModelPipeline();
	await writeFile(prefsFile, JSON.stringify({ provider: "remote", approval: "ask", futureSetting: [3] }));
	await Promise.all([pipeline.setPrefs({ model: "one" }), pipeline.setPrefs({ persona: "examples" })]);
	assert.deepEqual(pipeline.prefs.futureSetting, [3]);
	assert.equal(pipeline.prefs.provider, "remote");
	assert.equal(pipeline.prefs.model, "one");
	assert.equal(pipeline.prefs.persona, "examples");
	assert.deepEqual(JSON.parse(await readFile(prefsFile, "utf8")), pipeline.prefs);
	for (const bytes of ["broken config fixture", "[]", "null"]) {
		await writeFile(prefsFile, bytes);
		await assert.rejects(pipeline.setPrefs({ approval: "auto" }), (e) => !e.message.includes("broken config fixture"));
		assert.equal(await readFile(prefsFile, "utf8"), bytes);
		assert.equal(pipeline.prefs.approval, "ask");
	}
	await writeFile(prefsFile, "{}");
	await pipeline.setPrefs({ approval: "ask" });
	assert.equal(pipeline.prefs.approval, "ask");
});

test("missing preferences use the default; damaged startup preferences require approval", async () => {
	await rm(prefsFile, { force: true });
	const pipeline = new ModelPipeline();
	pipeline.rebuild = async () => {};
	await pipeline.init();
	assert.equal(pipeline.prefs.approval, "auto");
	for (const bytes of ["{", "null", '{"approval":"unexpected"}']) {
		await writeFile(prefsFile, bytes);
		await pipeline.init();
		assert.equal(pipeline.prefs.approval, "ask");
		assert.equal(await readFile(prefsFile, "utf8"), bytes);
		await assert.rejects(pipeline.setPrefs({ persona: "test" }));
	}
	await pipeline.setPrefs({ approval: "ask" });
	assert.equal(JSON.parse(await readFile(prefsFile, "utf8")).approval, "ask");
});
