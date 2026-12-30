import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, readdir, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { replaceFile } from "./atomic-file.mjs";

test("failed publication cleans staging and permits the next save", async (t) => {
	const dir = await mkdtemp(join(tmpdir(), "coursive-publish-"));
	t.after(() => rm(dir, { recursive: true, force: true }));
	const path = join(dir, "settings");
	await mkdir(path);
	await assert.rejects(replaceFile(path, "cannot replace directory"));
	assert.deepEqual(await readdir(dir), ["settings"]);
	await rm(path, { recursive: true });
	await replaceFile(path, "recovered");
	assert.equal(await readFile(path, "utf8"), "recovered");
	if (process.platform !== "win32") assert.equal((await stat(path)).mode & 0o777, 0o600);
});
