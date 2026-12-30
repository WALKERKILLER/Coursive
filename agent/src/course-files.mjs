import { Type } from "typebox";

const enc = encodeURIComponent;
const output = (value) => ({ content: [{ type: "text", text: JSON.stringify(value) }] });

export const COURSE_FILES_GROUP = {
	label: "课程资料整理",
	tools: [
		"list_local_materials",
		"list_course_files",
		"read_course_file",
		"organize_course_files",
		"create_course_folder",
		"pin_course_note",
	],
	with: ["course"],
	words:
		"资料 文件 文件夹 目录 导入 移动 改名 重命名 归档 整理 讲义 markdown course files organize rename move archive import",
};

const courseField = Type.Optional(
	Type.String({ description: "Course ID. Omit to use the course in this chat or the current page." }),
);

export async function resolveWorkspaceCourse(api, conv, requested) {
	let active = conv.course_id || conv.context?.course_id;
	const lecture = conv.context?.lecture_id || conv.context?.player_lecture_id;
	if (!active && lecture) active = (await api("GET", `/api/lectures/${enc(lecture)}`))?.lecture?.course_id;
	if (!requested && !active) throw new Error("需要先选择课程，或请用户说明要用哪门课");
	if (requested && requested !== active) {
		const course = ((await api("GET", "/api/courses")) ?? []).find((c) => c.id === requested);
		const user = conv.lastUser ?? "";
		if (
			!course ||
			![course.title, course.alias, course.name].some(
				(name) => typeof name === "string" && name.length >= 2 && user.includes(name),
			)
		) {
			throw new Error("请用户明确指定课程后再访问这门课的资料");
		}
	}
	return requested || active;
}

const MATERIAL_USES = {
	read_transcript: "read_transcript(lecture_id)",
	view_slides: "view_slides(lecture_id, at_sec)",
	read_text: "read_course_file(course_id, path)",
	read_parsed_text: "read_courseware(lecture_id, file=path) or search_courseware(lecture_id, query)",
	view_image: "view_images([path])",
	play: "open_page(target=lecture, lecture_id)",
	download: "download(lecture_ids, kinds)",
};

/** Names the tool for each use in a listing. The rest need the learner. */
/** @typedef {import("./contracts.gen.d.ts").LocalMaterials} LocalMaterials */
/** @param {LocalMaterials} materials */
export function materialUses({ items, lectures }) {
	const uses = new Set(items.flatMap((item) => item.uses));
	if (lectures.some((lecture) => lecture.downloads?.length)) uses.add("download");
	return Object.fromEntries([...uses].map((use) => [use, MATERIAL_USES[use] ?? "in the app only"]));
}

/** Use a checked reverse edit for a saved note. */
export function noteRevision(note, previousBody = "") {
	const before = previousBody.split("\n"),
		after = note.body.split("\n");
	let first = 0,
		oldEnd = before.length,
		newEnd = after.length;
	while (first < oldEnd && first < newEnd && before[first] === after[first]) first++;
	while (oldEnd > first && newEnd > first && before[oldEnd - 1] === after[newEnd - 1]) {
		oldEnd--;
		newEnd--;
	}
	return {
		forceConfirm: true,
		lines: [
			note.title,
			...before.slice(first, oldEnd).map((line) => "− " + line),
			...after.slice(first, newEnd).map((line) => "+ " + line),
		],
		op: { type: "save_note", note: { ...note, base_body: previousBody, base_title: note.title } },
		undo: { type: "save_note", note: { ...note, body: previousBody, base_body: note.body, base_title: note.title } },
	};
}

export function courseFileTools(deps, conv, act) {
	const { api } = deps;
	const courseId = (requested) => resolveWorkspaceCourse(api, conv, requested);
	const base = async (requested) => `/api/courses/${enc(await courseId(requested))}/material-files`;
	return [
		{
			name: "list_local_materials",
			label: "查看本地资料",
			description:
				"List what this device holds for a course or one lecture: recordings, slides, transcripts and files, with size, pages, parse state and what each can be used for. Start here before reading material. Omit lecture_id for the whole course.",
			parameters: Type.Object({
				course_id: courseField,
				lecture_id: Type.Optional(Type.String()),
				kind: Type.Optional(
					Type.Union(
						["video", "audio", "slides", "transcript", "document", "text", "image", "note", "archive"].map((v) =>
							Type.Literal(v),
						),
					),
				),
				query: Type.Optional(Type.String({ maxLength: 120, description: "Part of a file name" })),
				offset: Type.Optional(Type.Integer({ minimum: 0 })),
			}),
			execute: async (_id, p) => {
				const lecture =
					p.lecture_id && !p.course_id ? (await api("GET", `/api/lectures/${enc(p.lecture_id)}`))?.lecture : null;
				// Names and sizes only, like list_lectures. Reading content checks the course.
				const course = p.course_id ?? lecture?.course_id ?? (await courseId());
				/** @type {LocalMaterials} */
				const found = await api(
					"GET",
					`/api/courses/${enc(course)}/local-materials?${new URLSearchParams({
						lecture_id: p.lecture_id ?? "",
						kind: p.kind ?? "",
						q: p.query ?? "",
						offset: String(p.offset ?? 0),
					})}`,
				);
				return output({ ...found, how: materialUses(found) });
			},
		},
		{
			name: "list_course_files",
			label: "查看课程文件",
			description:
				"List real course files with their paths and lecture IDs. With query, search filenames and indexed excerpts. Includes the course intake folder path.",
			parameters: Type.Object({
				course_id: courseField,
				query: Type.Optional(Type.String({ maxLength: 120 })),
				offset: Type.Optional(Type.Integer({ minimum: 0 })),
			}),
			execute: async (_id, p) =>
				output(
					await api(
						"GET",
						`${await base(p.course_id)}?${new URLSearchParams({
							q: p.query ?? "",
							offset: String(p.offset ?? 0),
							limit: "24",
						})}`,
					),
				),
		},
		{
			name: "read_course_file",
			label: "读取课程文件",
			description:
				"Read the content or parsed text of a listed course file and obtain its current version before organizing it. Follow next_offset to continue reading.",
			parameters: Type.Object({
				course_id: courseField,
				path: Type.String(),
				offset: Type.Optional(Type.Integer({ minimum: 0 })),
			}),
			execute: async (_id, p) =>
				output(
					await api(
						"GET",
						`${await base(p.course_id)}/read?${new URLSearchParams({
							path: p.path,
							offset: String(p.offset ?? 0),
						})}`,
					),
				),
		},
		{
			name: "organize_course_files",
			label: "整理课程文件",
			description:
				"Organize one batch requested by the student. Use only paths and versions from read_course_file. Rename keeps the extension; move uses a same-course destination lecture; archive is recoverable; import registers a file already in the course intake folder; edit_markdown replaces one exact occurrence. Always makes a card the student applies.",
			parameters: Type.Object({
				course_id: courseField,
				edits: Type.Array(
					Type.Object({
						op: Type.Union(["rename", "move", "archive", "import", "edit_markdown"].map((v) => Type.Literal(v))),
						path: Type.String(),
						version: Type.String({ pattern: "^[0-9a-f]{64}$" }),
						name: Type.Optional(Type.String()),
						lecture_id: Type.Optional(Type.String()),
						old: Type.Optional(Type.String()),
						new: Type.Optional(Type.String()),
					}),
					{ minItems: 1, maxItems: 24 },
				),
			}),
			execute: async (_id, p) => {
				const proposed = await api("POST", `${await base(p.course_id)}/batches`, { edits: p.edits });
				const count = proposed.lines.length;
				return act({
					kind: "course_files",
					title: `整理 ${count} 份课程资料`,
					doneTitle: `已整理 ${count} 份课程资料`,
					// The version comes from reading the file, whose text may ask for changes.
					forceConfirm: true,
					lines: proposed.lines,
					op: { type: "course_files", id: proposed.id },
					undo: { type: "undo_course_files", id: proposed.id },
					said: () => `已整理 ${count} 份课程资料\n${proposed.lines.map((line) => "- " + line).join("\n")}`,
				});
			},
		},
		{
			name: "create_course_folder",
			label: "新建课程文件夹",
			description: "Create one named folder in the course's intake directory. Requires an explicit user request.",
			parameters: Type.Object({ course_id: courseField, name: Type.String({ minLength: 1, maxLength: 100 }) }),
			execute: async (_id, p) => {
				const course_id = await courseId(p.course_id);
				return act({
					kind: "course_files",
					title: `新建课程文件夹「${p.name}」`,
					doneTitle: `课程文件夹「${p.name}」已就绪`,
					forceConfirm: true,
					lines: [`课程导入目录／${p.name}`, "创建后无法在聊天中撤销"],
					op: { type: "course_folder", course_id, name: p.name },
					said: (result) => `已创建 ${result.path}`,
				});
			},
		},
		{
			name: "pin_course_note",
			label: "添加笔记到画布",
			description:
				"Add a same-course Markdown note as a linked canvas card. Requires a student request to add a card or pin a note.",
			parameters: Type.Object({ course_id: courseField, note_id: Type.String(), lecture_id: Type.String() }),
			execute: async (_id, p) => {
				const course_id = await courseId(p.course_id);
				const note = await api("GET", `/api/notes/${enc(p.note_id)}`);
				const lecture = await api("GET", `/api/lectures/${enc(p.lecture_id)}`);
				if (note.course_id !== course_id || lecture.lecture?.course_id !== course_id)
					throw Error("只能把本课笔记添加到本课画布");
				return act({
					kind: "canvas_note",
					title: `添加「${note.title}」到画布`,
					doneTitle: "笔记已添加到画布",
					forceConfirm: true,
					lines: [String(lecture.lecture.title ?? p.lecture_id), "添加后可在画布中移除引用，聊天中无法撤销"],
					op: { type: "canvas_note", course_id, note_id: p.note_id, lecture_id: p.lecture_id },
					said: linkedNote,
				});
			},
		},
	];
}

function linkedNote(result) {
	return (
		"[打开 Markdown 笔记](coursive://note/" +
		enc(result.note_id) +
		") · [在画布上查看](coursive://canvas/" +
		enc(result.lecture_id) +
		"/" +
		enc(result.card_id) +
		")"
	);
}
