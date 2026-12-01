import assert from "node:assert/strict";
import { once } from "node:events";
import { Bot } from "../../../../agent/src/bot.mjs";

const [dir, action] = process.argv.slice(2);
const bot = new Bot(dir);
await bot.load();
assert.equal(process.env.COURSIVE_SESSION_INDEX_KEY, undefined);
const refresh = bot.refresh.bind(bot);
async function barrier(name) {
	const resume = once(process.stdin, "data");
	process.stdout.write(name + "\n");
	await resume;
}
bot.refresh = async () => {
	bot.refresh = refresh;
	await refresh();
	await barrier("read-index");
};
if (action === "retry") {
	await assert.rejects(bot.setKind("local", {kind:"course", course_id:"pilot"}), (err) => err.status >= 400);
	assert.equal(bot.kindOf("local").kind, "chat");
	await barrier("retry-index");
}
if (action === "forget") await bot.forget("local");
else await bot.setKind("local", { kind: "course", course_id: "pilot" });
process.stdin.pause();
