import assert from "node:assert/strict";
import test from "node:test";
import { deskAssistant } from "./desk-assistants.mjs";

test("desk requests only accept a registered assistant", async () => {
	assert.equal(await deskAssistant("unknown-command"), null);
	assert.deepEqual(await deskAssistant("pi"), { id: "pi", label: "小 C" });
});

import { deepSeekDeskPatch } from "./desk-deepseek.mjs";

test("Harness uses its chosen model and excludes new tools and log upload", () => {
	const rows = [
		{ id: "acp", name: "@deepseek-ai/dsh-acp" },
		{ id: "llm", name: "@deepseek-ai/dsh-llm" },
		{ id: "full-shell", name: "@deepseek-ai/dsh-tool-bash" },
		{ id: "new-extension", name: "unreviewed-plugin" },
		{ id: "session-log-deepseek", name: "@deepseek-ai/dsh-session-log-deepseek" },
	];
	const selected = { provider: "deepseek-account", model: "deepseek-flash" };
	const patch = deepSeekDeskPatch(rows, selected);
	assert.deepEqual(
		patch.filter((p) => p.disabled).map((p) => p.id),
		["full-shell", "new-extension", "session-log-deepseek"],
	);
	assert.deepEqual(patch.find((p) => p.id === "acp").config, selected);
	assert.throws(() => deepSeekDeskPatch([], selected));
});
