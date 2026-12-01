// Session kinds are persisted by Pi's host. Canvas conversations live in the
// daemon and never acquire Pi session tools.
export function sessionAccess({kind, course_id}) {
	switch (kind) {
		case "bot":
		case "chat": return { kind, scope: "global" };
		case "course": return { kind, course_id, scope: "pack" };
		case "task": return { kind, scope: "scheduled", writes: [] };
		default: throw new Error("未知的会话类型");
	}
}

export function identityPrompt({name, persona}) {
	const intro = `你是「${name}」，Coursive 的学习助手。`;
	return persona ? `${intro}\n用户希望你这样相处：${persona}` : intro;
}
