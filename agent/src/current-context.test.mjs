import assert from "node:assert/strict";
import { createServer } from "node:http";
import test from "node:test";

test("current_context keeps what the message was about and adds what is shown now", async () => {
	let reply;
	const asked = [];
	const server = createServer((req, res) => {
		asked.push(req.url);
		res.writeHead(reply ? 200 : 403, { "content-type": "application/json" });
		res.end(JSON.stringify(reply ?? { error: "forbidden" }));
	});
	await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
	const prior = process.env.COURSIVE_URL;
	process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
	try {
		const { createTools } = await import("./tools.mjs");
		const read = async (conv) =>
			JSON.parse(
				(
					await createTools(conv)
						.find((t) => t.name === "current_context")
						.execute("1", {})
				).content[0].text,
			);
		const context = { page: "canvas", selected_cards: "paper", view_epoch: "a b" };
		reply = { state: "stale", views: [{ page: "schedule", epoch: "next", foreground: true }] };
		assert.deepEqual(await read({ context }), { ...context, live: reply });
		assert.equal(asked.at(-1), "/api/ui/snapshot?epoch=a%20b");
		reply = undefined;
		assert.deepEqual(await read({ context }), context, "an unattended run keeps working without the view");
		assert.deepEqual(await read({}), { screen: "unknown" });
	} finally {
		if (prior === undefined) delete process.env.COURSIVE_URL;
		else process.env.COURSIVE_URL = prior;
		server.closeAllConnections();
		await new Promise((resolve) => server.close(resolve));
	}
});
