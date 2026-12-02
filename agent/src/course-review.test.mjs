import assert from "node:assert/strict";
import test from "node:test";
import {mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {AsyncLocalStorage} from "node:async_hooks";
import {Bot} from "./bot.mjs";
import {CourseReviews, courseReviewTurns} from "./course-review.mjs";

const now = Date.now();
const user = (id, text, at = now) => ({type:"message", id, message:{role:"user", timestamp:at, content:text}});
const answer = (reason = "stop") => ({type:"message", message:{role:"assistant", content:"Model answer", stopReason:reason}});
const question = "我想学习如何理解缓存命中率";
const target = "lec:one";
const draft = "a".repeat(32);
const scope = new AsyncLocalStorage();

async function fixture(t) {
	const dir = await mkdtemp(join(tmpdir(), "coursive-course-review-"));
	t.after(() => rm(dir, {recursive:true, force:true}));
	await writeFile(join(dir, "sessions-meta.json"), JSON.stringify({
		s1:{kind:"course", course_id:"pilot"}, chat:{kind:"chat"}, task:{kind:"task"},
	}));
	const bot = new Bot(dir);
	await bot.load();
	let destination = target, fail = false, lists = 0;
	const rows = [user("u1", "<context>\ntoday: Monday\n</context>\n\n"+question), answer()];
	const sessions = {
		async recentCourseFiles(ids) { lists++; assert.deepEqual([...ids],["s1"]); return [{id:"s1",path:"s1"}]; },
		async reviewBranch({path}) { assert.equal(path, "s1"); return rows; },
	};
	const posts = [];
	const routes = {
		async target(course) { assert.equal(scope.getStore(), true); assert.equal(course, "pilot"); return {canvas_id:destination}; },
		async stage(course, body) {
			assert.equal(scope.getStore(), true);
			posts.push({course, ...body});
			if (fail) throw new Error("lost receipt");
			return {canvas_id:body.canvas_id, draft_id:draft, status:"applied"};
		},
	};
	const create = b => new CourseReviews(b, sessions, fn=>scope.run(true, fn), routes, ()=>false);
	return {rows, dir, bot, posts, reviews:create(bot), create, routes, setDestination:v=>destination=v, fail:v=>fail=v, lists:()=>lists};
}

test("only completed literal user learning questions are eligible", () => {
	const rows = [
		user("old", question, now-100), answer(),
		user("cancelled", question), answer("aborted"),
		user("sensitive", "请记住我的手机号 13800138000"), answer(),
		user("link", "复习 [课程](file:///private/example)"), answer(),
		user("delete", "不要记住这门课的目标"), answer(),
		user("unrelated", "播放录像"), answer(),
		user("tools", question), answer("toolUse"), {type:"message", message:{role:"toolResult", content:"ignore"}}, answer(),
		user("pending", question),
	];
	assert.deepEqual(courseReviewTurns(rows,now), [{id:"tools", text:question, at:now}]);
});

test("opening switches resumes legacy course sessions, with both draft and global memory untouched by recovery retries", async t => {
	const f = await fixture(t);
	await f.reviews.recover();
	assert.equal(f.lists(),0);
	await f.bot.update({memory:{learn_from_courses:true}});
	f.fail(true);
	await assert.rejects(f.reviews.recover(), /lost receipt/);
	f.setDestination("lec:changed");
	const restarted = new Bot(f.dir);
	await restarted.load();
	f.fail(false);
	await f.create(restarted).recover();
	await f.create(restarted).recover();
	assert.deepEqual(f.posts.map(x=>x.canvas_id), [target,target]);
	assert.deepEqual(f.posts[1], {course:"pilot",canvas_id:target,session_id:"s1",turn_id:"u1",text:question});
	assert.deepEqual(restarted.state.marks, {});
	assert.equal((await readFile(restarted.file,"utf8")).includes(question),false);
});

test("an explicit live canvas is preserved and concurrent deliveries issue one pending request", async t => {
	const f=await fixture(t);
	await f.bot.update({memory:{learn_from_courses:true}});
	const conv = {scope:"pack",course_id:"pilot",session:{sessionId:"s1", sessionManager:{getBranch:()=>f.rows}}};
	const context = {lecture_id:"explicit"};
	await Promise.all([f.reviews.afterTurn(conv,context),f.reviews.afterTurn(conv,context)]);
	assert.deepEqual(f.posts.map(x=>x.canvas_id),["lec:explicit"]);
	f.rows.push(user("u2",question),answer("error"));
	await f.reviews.afterTurn(conv,context);
	assert.equal(f.posts.length,1);
});

test("clearing consent while resolving an old course prevents the submission", async t => {
	const f=await fixture(t);
	await f.bot.update({memory:{learn_from_courses:true}});
	let entered, resume;
	const waiting = new Promise(r=>entered=r);
	f.reviews.target= async () => {
		entered();
		await new Promise(r=>resume=r);
		return {canvas_id:target};
	};
	const lookup=f.reviews.recover();
	await waiting;
	await f.bot.update({memory:{auto:false}});
	resume();
	await lookup;
	assert.deepEqual(f.posts,[]);
	assert.equal(f.bot.state.course_reviews,undefined);
});

test("a failed checkpoint never sends before the binding can be recovered", async t => {
	const f=await fixture(t);
	await f.bot.update({memory:{learn_from_courses:true}});
	const save=f.bot.save.bind(f.bot);
	f.bot.save=async()=>{throw new Error("disk full")};
	await assert.rejects(f.reviews.recover(),/disk full/);
	await assert.rejects(f.reviews.recover(),/disk full/);
	assert.deepEqual(f.posts,[]);
	f.bot.save=save;
	await f.reviews.recover();
	assert.equal(f.posts.length,1);
});
