import assert from "node:assert/strict";
import test from "node:test";
import { DeskRuns } from "./desk-runs.mjs";

test("a repeated start during authorization shares the same check and model run", async (t) => {
	let checks = 0;
	let completions = 0;
	const gate = Promise.withResolvers();
	t.mock.method(globalThis, "fetch", async () => {
		checks++;
		await gate.promise;
		return Response.json({ cards: [] });
	});
	const desk = new DeskRuns({
		currentModel: async () => ({}),
		runtime: {
			completeSimple: async () => {
				completions++;
				return { content: [{ type: "text", text: "完成" }] };
			},
		},
	});
	const input = { key: "test", task: "a".repeat(32), prompt: "整理" };
	const first = desk.start(input);
	const duplicate = desk.start({ ...input, assistant: "pi" });
	assert.equal(desk.status(input.task).state, "running");
	await assert.rejects(desk.start({ ...input, key: "another" }), /授权/);
	gate.resolve();
	await Promise.all([first, duplicate]);
	await assert.rejects(desk.start({ ...input, assistant: "unknown-command" }), /整理要求/);
	await desk.runs.get(input.task).done;
	assert.equal(desk.status(input.task).state, "done");
	assert.equal(checks, 1);
	assert.equal(completions, 1);
});
