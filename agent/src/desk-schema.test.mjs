import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { deskTools } from "./desk-tools.mjs";

test("desk operations use the same local edge names and source units as the clients", async () => {
	const fixture = JSON.parse(
		await readFile(new URL("../../docs/specs/fixtures/canvas-schema.json", import.meta.url), "utf8"),
	);
	const draft = deskTools.find(({ name }) => name === "propose").inputSchema;
	const operations = draft.properties.operations.items.properties;
	assert.deepEqual(operations.width, { type: "number", minimum: 240, maximum: 1400 });
	assert.deepEqual(operations.height, { type: "number", minimum: 120, maximum: 1800 });
	const link = fixture.connections[0];
	for (const key of ["id", "from", "to"]) {
		assert.equal(typeof link[key], operations[key].type);
	}
	for (const key of ["from_edge", "to_edge"]) {
		assert(operations[key].enum.includes(link[key]));
	}
	const sources = fixture.objects[0].sources;
	const selection = deskTools.find(({ name }) => name === "source_slice").inputSchema.properties;
	assert.equal(selection.start.type, "integer");
	assert.equal(fixture.objects[0].text.slice(sources[0].start, sources[0].end), "😀");
	assert.equal(selection.region.minItems, sources[0].region.length);
	assert.equal(selection.from_ms.type, "integer");
	assert.equal(sources[1].time_end_ms - sources[1].time_start_ms, 850);
});

test("external scoped tools share write identity, evidence and bounded geometry schemas", async () => {
	const { appTools } = await import("./desk-app.mjs");
	const schemas = new Map([...appTools, ...deskTools].map((tool) => [tool.name, tool.inputSchema]));
	for (const name of [
		"create_course",
		"create_lecture",
		"attach_lecture_materials",
		"create_canvas",
		"open_canvas",
		"import_materials",
		"organize_folder",
		"request_material_prepare",
		"propose_schedule",
		"request_lecture_download",
		"propose",
		"note_learning_progress",
		"create_quiz",
	]) {
		for (const field of ["request_id", "task_id"])
			assert.equal(schemas.get(name).properties[field]?.type, "string", name + " " + field);
	}
	for (const name of [
		"canvas_map",
		"source_slice",
		"propose",
		"read_canvas_region",
		"read_material_page",
		"list_annotations",
		"create_quiz",
		"read_learning_memory",
		"note_learning_progress",
	])
		assert.ok(schemas.get(name).properties.canvas_id, name);
	const proposal = schemas.get("propose").properties;
	for (const op of ["update", "remove", "disconnect", "add_quiz_card"])
		assert.ok(proposal.operations.items.properties.op.enum.includes(op));
	assert.deepEqual(proposal.stage_only, { type: "boolean" });
	assert.ok(schemas.get("create_quiz").properties.questions.items.required.includes("source_token"));
	assert.equal(schemas.get("note_learning_progress").properties.path, undefined);
	assert.equal(schemas.get("read_canvas_region").properties.region.maxItems, 4);
});
