import test from "node:test";
import assert from "node:assert/strict";
import { courseFileTools } from "./course-files.mjs";

test("the local inventory names a reader for each use and marks what needs the learner", async () => {
	const calls = [];
	const api = async (method, path) => {
		calls.push(`${method} ${path}`);
		if (path === "/api/lectures/l%2F1") return { lecture: { course_id: "c" } };
		return {
			items: [
				{ name: "讲义.pdf", uses: ["read_pages", "parse"] },
				{ name: "transcript.srt", uses: ["read_transcript"] },
			],
			lectures: [{ id: "l/1", downloads: ["video"] }],
		};
	};
	const tool = courseFileTools({ api }, {}, null).find((t) => t.name === "list_local_materials");
	const found = JSON.parse((await tool.execute("", { lecture_id: "l/1", kind: "document" })).content[0].text);
	assert.match(calls[1], /^GET \/api\/courses\/c\/local-materials\?lecture_id=l%2F1&kind=document&/);
	assert.deepEqual(found.how, {
		read_pages: "in the app only",
		parse: "in the app only",
		read_transcript: "read_transcript(lecture_id)",
		download: "download(lecture_ids, kinds)",
	});
});
