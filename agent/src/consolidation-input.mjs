import { courseMemoryPath } from "./memory.mjs";

const TRANSCRIPT_CHARS = 24_000;

const textOf = (m) =>
	(Array.isArray(m.content) ? m.content : [{ type: "text", text: m.content ?? "" }])
		.filter((c) => c.type === "text")
		.map((c) => c.text)
		.join("");

/**
 * The turns of a conversation: the user's words without the <context> block
 * and the assistant's last text before the next user message. Thinking and
 * tool results are left out.
 */
export function turnsOf(messages) {
	const turns = [];
	for (const m of messages) {
		if (m.role === "user") {
			turns.push({
				...(Number.isFinite(m.timestamp) ? { at: m.timestamp } : {}),
				user: textOf(m)
					.replace(/^<context>[\s\S]*?<\/context>\s*/, "")
					.trim(),
				assistant: "",
			});
		} else if (m.role === "assistant" && turns.length) {
			const t = textOf(m).trim();
			if (t) turns[turns.length - 1].assistant = t;
		}
	}
	return turns;
}

// A conversation's persisted cursor counts turns, so each selection must be
// a contiguous prefix. A deferred turn starts the next run with a full budget.
export function consolidationBatches(conversations, limit = TRANSCRIPT_CHARS) {
	const groups = new Map();
	const footer = "</conversation>\n";
	const clipped = "\n…(截断)\n";
	const label = (s) => (s ?? "").slice(0, 256).replace(/"/g, "'");
	let room = limit;
	for (const c of conversations) {
		if (!c.turns.length) continue;
		if (!Number.isSafeInteger(c.from) || c.from < 0) throw new Error("对话的记忆进度无效");
		const path = c.kind === "course" ? courseMemoryPath(c.course_id) : "";
		if (path === null) throw new Error("课程记忆缺少课程编号");
		const existing = groups.get(path);
		const instruction = path && !existing ? "只整理 " + path + "。先读取该文件，若不存在可以新建。\n" : "";
		let block = `${instruction}<conversation title="${label(c.title)}"${c.course ? ` course="${label(c.course)}"` : ""}>\n`;
		let count = 0;
		let evidenceSince = Infinity;
		for (const turn of c.turns) {
			const text = `用户：${turn.user}\n助手：${turn.assistant}\n\n`;
			const available = room - block.length - footer.length;
			if (text.length > available) {
				if (groups.size || count || available <= clipped.length) break;
				// One turn alone exceeds the full budget. Excerpt it once so
				// following turns remain reachable with the integer cursor.
				block += text.slice(0, available - clipped.length).replace(/[\uD800-\uDBFF]$/, "") + clipped;
			} else {
				block += text;
			}
			count++;
			evidenceSince = Math.min(evidenceSince, turn.at ?? 0);
		}
		if (count) {
			block += footer;
			const group = existing ?? { text: "", path, progress: [], evidenceSince: Infinity, needsCourseConsent: false };
			group.text += block;
			group.progress.push({ id: c.id, from: c.from, to: c.from + count });
			group.evidenceSince = Math.min(group.evidenceSince, evidenceSince);
			group.needsCourseConsent ||= c.kind === "course" || c.kind === "chat";
			groups.set(path, group);
			room -= block.length;
		}
		if (count < c.turns.length) break;
	}
	return [...groups.values()];
}
