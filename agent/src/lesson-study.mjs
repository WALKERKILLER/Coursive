import { createHash } from "node:crypto";
import { transcriptIndex } from "./teaching-evidence.mjs";

const hash = (text) => createHash("sha256").update(text).digest("hex");
const enc = encodeURIComponent;

function source(lectureId, kind, text, label, link, position, segments, role) {
	const fingerprint = hash(text);
	const id = "e_" + hash(JSON.stringify([lectureId, kind, link, position, fingerprint])).slice(0, 24);
	return { id, kind, text, label, link, position, segments, role, fingerprint, lectureId };
}

// Sample throughout a long reading rather than silently presenting its first page as the lesson.
function sample(items, count) {
	if (items.length <= count) return items;
	return Array.from({ length: count }, (_, i) => items[Math.round((i * (items.length - 1)) / (count - 1))]);
}

export function transcriptSources(lectureId, segments) {
	const windows = [];
	for (const row of segments ?? []) {
		if (!row.text?.trim() || !Number.isFinite(row.start_ms)) continue;
		let w = windows.at(-1);
		if (!w || w.text.length + row.text.length > 720) {
			w = { pos: Math.floor(row.start_ms / 1000), text: "", rows: [] };
			windows.push(w);
		}
		w.rows.push({
			at: w.text.length + (w.text ? 1 : 0),
			seconds: Math.floor(row.start_ms / 1000),
			...(Number.isFinite(row.end_ms) && row.end_ms > row.start_ms ? { startMs: row.start_ms, endMs: row.end_ms } : {}),
		});
		w.text += (w.text ? "\n" : "") + row.text.trim();
	}
	return windows.map((w) =>
		source(
			lectureId,
			"transcript",
			w.text.slice(0, 850),
			"课堂录音 · " + w.pos + " 秒",
			"coursive://lecture/" + enc(lectureId) + "?t=" + w.pos,
			w.pos,
			w.rows,
		),
	);
}

const readRole = (name) => {
	if (/答案|答题纸|answer[ _-]*key/iu.test(name)) return "supplement";
	if (/真题|往年卷|往年试卷|历年试卷|past[ _-]*(exam|paper)/iu.test(name)) return "past_exam";
	return /教材|参考书|textbook|reading/iu.test(name) ? "supplement" : "courseware";
};

// All input paths are bound to the lecture before the model can request a lookup.
export async function lectureEvidence(call, lectureId, readSlide, verify, { localSlides = false } = {}) {
	const base = "/api/lectures/" + enc(lectureId);
	const [segments, files, slides] = await Promise.all([
		call("GET", base + "/transcript"),
		call("GET", base + "/courseware"),
		call("GET", base + (localSlides ? "/slides?local=1" : "/slides")).catch(() => []),
	]);
	const windows = transcriptSources(lectureId, segments);
	let searchTranscript;
	const parsed = new Map((files ?? []).filter((f) => f.parse?.state === "done").map((f) => [f.path, f]));
	const pictures = (slides ?? []).filter((s) => Number.isInteger(s.idx)).sort((a, b) => a.t_sec - b.t_sec);
	const inspected = new Map();
	let lookups = 0,
		figures = 0,
		failed = 0,
		signal;
	const catalog = {
		timeline: sample(windows, 14).map((w) => ({ seconds: w.position, preview: w.text.slice(0, 380) })),
		files: (files ?? [])
			.slice(0, 24)
			.map((f) => ({ name: f.name, role: readRole(f.name), readable: parsed.has(f.path) })),
		screenshots: pictures.length,
	};
	async function see(slide) {
		if (inspected.has(slide.idx)) return inspected.get(slide.idx);
		signal ??= AbortSignal.timeout(60000);
		if (!readSlide || figures >= 6 || signal.aborted) return null;
		figures++;
		try {
			const image = await readSlide(base + "/slides/" + slide.idx + "/image", signal);
			const text = (typeof image === "string" ? image : image?.text)?.trim().slice(0, 1100);
			const item = text
				? source(
						lectureId,
						"slide",
						text,
						"课件截图 " + slide.idx,
						"coursive://slide/" + enc(lectureId) + "/" + slide.idx,
						slide.idx,
					)
				: null;
			if (item && image?.imageHash) item.imageHash = image.imageHash;
			inspected.set(slide.idx, item);
			return item;
		} catch {
			failed++;
			inspected.set(slide.idx, null);
			return null;
		}
	}
	async function readFileExcerpt(file, offset) {
		try {
			const part = await call(
				"GET",
				base + "/courseware/text?path=" + enc(file.path) + "&offset=" + offset + "&max=750",
			);
			const text = part.text?.trim();
			if (text)
				return source(
					lectureId,
					"courseware",
					text,
					file.name,
					"coursive://courseware/" + enc(lectureId) + "?file=" + enc(file.path),
					offset,
					undefined,
					readRole(file.name),
				);
		} catch {
			failed++;
		}
		return null;
	}
	async function lookup(
		query,
		/** @type {{visual?: boolean, seconds?: number, question?: string}} */ { visual = false, seconds, question } = {},
	) {
		if (typeof query !== "string" || !query.trim() || query.length > 140 || ++lookups > 10) return [];
		searchTranscript ??= transcriptIndex(windows);
		const ranked = searchTranscript(query);
		const matches = ranked.map((hit) => ({
			...hit.item,
			position: hit.seconds,
			link: "coursive://lecture/" + enc(lectureId) + "?t=" + hit.seconds,
		}));
		const near =
			seconds !== undefined && Number.isFinite(seconds) ? windows.findLast((w) => w.position <= seconds) : null;
		if (near && !matches.some((x) => x.id === near.id)) matches.push(near);
		const hits = parsed.size
			? await call("GET", base + "/courseware/search?limit=8&q=" + enc(query)).catch(() => {
					failed++;
					return [];
				})
			: [];
		const reading = (hits ?? []).filter(
			(h) => h.lecture_id === lectureId && parsed.has(h.file) && Number.isInteger(h.offset) && h.offset >= 0,
		);
		const distinctFiles = [...new Set(reading.map((h) => h.file))].slice(0, 3);
		const excerpts = await Promise.all(
			distinctFiles.map((path) => readFileExcerpt(parsed.get(path), reading.find((hit) => hit.file === path).offset)),
		);
		const slidesForTopic = [];
		if (visual) {
			const anchors = [
				...new Set([
					...ranked
						.map((hit) => hit.seconds)
						.filter(Number.isFinite)
						.slice(0, 2),
					...(Number.isFinite(seconds) ? [seconds] : []),
				]),
			];
			for (const second of anchors) {
				const active = pictures.findLast((s) => s.t_sec <= second);
				if (active && second - active.t_sec <= 150) slidesForTopic.push(active);
			}
			if (!slidesForTopic.length) slidesForTopic.push(...sample(pictures, 3));
		}
		for (const picture of new Set(slidesForTopic)) {
			const slide = await see(picture);
			if (!slide) continue;
			excerpts.push(slide);
			if (!parsed.size) continue;
			const result = await call("GET", base + "/courseware/displayed-page?visible=" + enc(slide.text)).catch(
				() => null,
			);
			const page = result?.match;
			if (
				!parsed.has(page?.file) ||
				!Number.isInteger(page.page) ||
				page.page < 1 ||
				!page.text ||
				!/^[a-f0-9]{64}$/.test(page.revision)
			)
				continue;
			const url = new URL("coursive://courseware/" + enc(lectureId));
			url.searchParams.set("file", page.file);
			url.searchParams.set("page", String(page.page));
			url.searchParams.set("slide", String(picture.idx));
			url.searchParams.set("index_rev", page.revision);
			excerpts.push(
				source(
					lectureId,
					"courseware",
					page.text,
					page.name + " · 第" + page.page + "页",
					url.href,
					page.page,
					undefined,
					"displayed_page",
				),
			);
		}
		const candidates = [...matches, ...excerpts.filter(Boolean)];
		return verify ? verify(question || query, candidates) : candidates;
	}
	return {
		catalog,
		lookup,
		async overviewSources() {
			if (windows.length) return sample(windows, 8);
			const selected = [...parsed.values()].filter((f) => readRole(f.name) !== "past_exam").slice(0, 3);
			return (await Promise.all(selected.map((file) => readFileExcerpt(file, 0)))).filter(Boolean);
		},
		async readCourseware(limit = 2) {
			return (await Promise.all([...parsed.values()].slice(0, limit).map((file) => readFileExcerpt(file, 0)))).filter(
				Boolean,
			);
		},
		coverage: () =>
			[
				!windows.length && "本节缺少可读转写",
				parsed.size < (files ?? []).length && "部分课件尚未解析",
				pictures.length &&
					"截图按需识读 " + [...inspected.values()].filter(Boolean).length + " / " + pictures.length + " 张",
				failed && "部分资料读取失败",
			]
				.filter(Boolean)
				.join("。"),
	};
}
