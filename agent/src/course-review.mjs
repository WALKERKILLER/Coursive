// Course review copies the learner's own question into a pending suggestion.
// It does not call a model or process an assistant answer as learning evidence.
import {createHash} from "node:crypto";
import {sensitiveKind} from "./memory.mjs";

const WEEK = 7 * 24 * 60 * 60 * 1000;
const enabled = bot => bot.state.memory.auto === true && bot.state.memory.learn_from_courses === true;

function userQuestion(content) {
	const body = typeof content === "string" ? content :
		Array.isArray(content) && content.every(p => p?.type === "text" && typeof p.text === "string") ? content.map(p => p.text).join("") : "";
	const text = body.replace(/^<context>[^]*?<\/context>\n\n/, "").trim();
	if (!text || [...text].length > 480 || /[\p{Cc}<>]|:\/\/|!\[|\]\(|\[\[e:/u.test(text) || sensitiveKind(text)) return null;
	if (/忘掉|别记|不要记|取消|撤销|删除|\b(?:forget|delete|cancel)\b/i.test(text)) return null;
	return /复习|回顾|我想学|学习目标|我希望|这门课我|没理解|不明白|为什么|什么是|是什么|怎么理解|如何|请记住|\b(?:review|revise|why|how|explain|remember|understand|what is)\b/i.test(text) ? text : null;
}

// A completed response can include tool calls. Only the final stop closes
// that user turn; an error, abort or incomplete response contributes nothing.
export function courseReviewTurns(entries, since) {
	let turn = null;
	const turns = [];
	for (const entry of entries) {
		if (entry.type !== "message" || !entry.message) continue;
		const msg = entry.message;
		if (msg.role === "user") {
			const text = !msg.coursiveCanvas && msg.timestamp >= since && userQuestion(msg.content);
			turn = text && entry.id ? {id: entry.id, at: msg.timestamp, text} : null;
		} else if (turn && msg.role === "assistant" && msg.stopReason !== "toolUse") {
			if (msg.stopReason === "stop" || msg.stopReason === "length") turns.push(turn);
			turn = null;
		}
	}
	return turns;
}

export class CourseReviews {
	constructor(bot, sessions, access, {target, stage}, busy) {
		Object.assign(this, {bot, sessions, access, target, stage, busy});
	}

	// This stores only the dispatch address and receipt. The question remains
	// in its original session until the daemon accepts a pending proposal.
	async deliver(session, course, turn, targetHint) {
		const {bot} = this;
		const key = createHash("sha256").update(JSON.stringify([session, course, turn.id])).digest("hex");
		const allowed = () => enabled(bot) && bot.kindOf(session).kind === "course" && bot.kindOf(session).course_id === course;
		await bot.fresh();
		if (!allowed() || bot.state.course_reviews?.[key]?.done) return;
		let canvas = bot.state.course_reviews?.[key]?.canvas ?? targetHint;
		if (!canvas) canvas = (await this.access(() => this.target(course))).canvas_id;
		if (!canvas) return;
		return bot.serial(async () => {
			if (!allowed()) return;
			const receipts = bot.state.course_reviews ??= {};
			const prior = receipts[key];
			if (prior?.done) return;
			canvas = prior?.canvas ?? canvas;
			if (!prior) {
				for (const [id, record] of Object.entries(receipts)) {
					if (record.at < Date.now() - WEEK) delete receipts[id];
				}
				receipts[key] = {canvas, at: turn.at};
				try {
					await bot.save();
				} catch (error) {
					delete receipts[key];
					throw error;
				}
			}
			const receipt = await this.access(() => this.stage(course, {
				canvas_id: canvas, session_id: session, turn_id: turn.id, text: turn.text,
			}));
			if (receipt.canvas_id !== canvas || !/^[0-9a-f]{32}$/.test(receipt.draft_id) ||
				!["pending", "applied", "rejected"].includes(receipt.status)) throw new Error("Invalid course review receipt");
			receipts[key].done = true;
			try {
				await bot.save();
			} catch (error) {
				delete receipts[key].done;
				throw error;
			}
		});
	}

	// The live request has structured screen context. Never interpret text
	// pasted into a transcript as an instruction to choose a destination.
	async afterTurn(conv, context) {
		if (!enabled(this.bot) || conv.scope !== "pack") return;
		const entries = conv.session.sessionManager.getBranch();
		const latest = entries.findLast(e => e.type === "message" && e.message.role === "user");
		const turn = courseReviewTurns(entries.slice(entries.indexOf(latest)), Date.now() - WEEK)[0];
		if (!turn) return;
		const canvas = context?.canvas_id || (context?.lecture_id && "lec:" + context.lecture_id);
		await this.deliver(conv.session.sessionId, conv.course_id, turn, canvas);
	}

	recover() {
		if (!this.recovering) this.recovering = this.recoverRecent().finally(() => { this.recovering = null; });
		return this.recovering;
	}

	async recoverRecent() {
		await this.bot.fresh();
		if (!enabled(this.bot)) return;
		const since = Date.now() - WEEK;
		const ids = new Set(Object.keys(this.bot.meta).filter(id => this.bot.kindOf(id).kind === "course"));
		if (!ids.size) return;
		const recent = await this.sessions.recentCourseFiles(ids, since);
		for (const info of recent) {
			if (!enabled(this.bot)) return;
			const scope = this.bot.kindOf(info.id);
			if (scope.kind !== "course" || this.busy(info.id)) continue;
			let branch;
			try { branch = await this.sessions.reviewBranch(info); }
			catch (error) {
				if (error.code === "ENOENT" || error.code === "ELOOP") continue;
				throw error;
			}
			const turns = courseReviewTurns(branch, since);
			for (const turn of turns.slice(-6)) {
				try { await this.deliver(info.id, scope.course_id, turn); }
				catch (error) {
					// An obsolete binding or removed course affects only this turn.
					if (![400, 403, 404, 409, 413].includes(error.status)) throw error;
				}
			}
		}
	}
}
