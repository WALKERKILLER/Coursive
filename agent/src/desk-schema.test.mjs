import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { deskTools } from "./desk-tools.mjs";

test("desk operations use the same local edge names and source units as the clients", async () => {
 const fixture = JSON.parse(await readFile(new URL("../../docs/specs/fixtures/canvas-schema.json", import.meta.url), "utf8"));
 const draft = deskTools.find(({name}) => name === "propose").inputSchema;
 const operations = draft.properties.operations.items.properties;
 assert.deepEqual(operations.width,{type:"number",minimum:240,maximum:1400});
 assert.deepEqual(operations.height,{type:"number",minimum:120,maximum:1800});
 const link = fixture.connections[0];
 for (const key of ["id", "from", "to"]) {
  assert.equal(typeof link[key], operations[key].type);
 }
 for (const key of ["from_edge", "to_edge"]) {
  assert(operations[key].enum.includes(link[key]));
 }
 const sources = fixture.objects[0].sources;
 const selection = deskTools.find(({name}) => name === "source_slice").inputSchema.properties;
 assert.equal(selection.start.type, "integer");
 assert.equal(fixture.objects[0].text.slice(sources[0].start, sources[0].end), "😀");
 assert.equal(selection.region.minItems, sources[0].region.length);
 assert.equal(selection.from_ms.type, "integer");
 assert.equal(sources[1].time_end_ms - sources[1].time_start_ms, 850);
});
