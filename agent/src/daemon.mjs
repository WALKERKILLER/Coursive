// Minimal client for the daemon daemon API (the agent's only data source).
import { AsyncLocalStorage } from "node:async_hooks";

const BASE = process.env.COURSIVE_URL ?? "http://127.0.0.1:0";
const TOKEN = process.env.COURSIVE_TOKEN ?? "";
const sessionIndexKey = process.env.COURSIVE_SESSION_INDEX_KEY ?? "";
delete process.env.COURSIVE_SESSION_INDEX_KEY; // Child tools inherit no index credential.

const hostKey = process.env.COURSIVE_HOST_KEY ?? "";
delete process.env.COURSIVE_HOST_KEY; // Child tools do not inherit the staging credential.

const scheduledToken = process.env.COURSIVE_SCHEDULED_TOKEN;
delete process.env.COURSIVE_SCHEDULED_TOKEN;
const scheduledAccess = new AsyncLocalStorage();

export function withScheduledAccess(run) {
	return scheduledAccess.run(true, run);
}

function requestToken() {
	if (!scheduledAccess.getStore()) return TOKEN;
	if (!scheduledToken) throw new Error("Scheduled daemon credential unavailable");
	return scheduledToken;
}

export async function editSessionIndex(id, entry) {
	const response = await fetch(BASE + "/api/agent/session-index/" + encodeURIComponent(id), {
		method: entry === null ? "DELETE" : "PUT",
		headers: { Authorization: `Bearer ${requestToken()}`, "X-Coursive-Session-Index": sessionIndexKey, "Content-Type": "application/json" },
		body: entry === null ? undefined : JSON.stringify(entry),
		redirect: "error",
		signal: AbortSignal.timeout(60_000),
	});
	await requireSuccess(response);
}

// Only the error envelope is common. Successful binary responses stay streamed.
async function requireSuccess(response, fallback = `HTTP ${response.status}`) {
	if (response.ok) return;
	let message = fallback;
	try {
		const chunks = [];
		let size = 0;
		for await (const chunk of response.body) {
			size += chunk.length;
			if (size > 64 * 1024) break;
			chunks.push(chunk);
		}
		if (size <= 64 * 1024) {
			const error = JSON.parse(Buffer.concat(chunks).toString())?.error;
			if (typeof error === "string" && error.length) message = error;
		}
	} catch {
		// Proxies can return an empty, interrupted or non-JSON body.
	}
	throw Object.assign(new Error(message), { status: response.status });
}

export const api = (method, path, body) => request(method, path, body);
export const hostApi = (method, path, body) => request(method, path, body, true);

async function request(method, path, body, hostOnly = false) {
	const res = await fetch(BASE + path, {
		method,
		headers: { Authorization: `Bearer ${requestToken()}`, "Content-Type": "application/json",
			...(hostOnly ? { "X-Coursive-Host-Key": hostKey } : {}) },
		...(hostOnly ? { redirect: "error" } : {}),
		body: body === undefined ? undefined : JSON.stringify(body),
		signal: AbortSignal.timeout(60_000),
	});
	await requireSuccess(res, `daemon ${method} ${path}: HTTP ${res.status}`);
	const text = await res.text();
	let data;
	try {
		data = text ? JSON.parse(text) : null;
	} catch {
		data = text;
	}
	return data;
}

export const get = (path) => api("GET", path);

/** Fetch binary content (an image) from daemon. */
export async function fetchBytes(path, { maxBytes = Infinity, signal } = {}) {
	const res = await fetch(BASE + path, { headers: { Authorization: `Bearer ${requestToken()}` }, signal: AbortSignal.any([signal ?? new AbortController().signal, AbortSignal.timeout(60_000)]) });
	await requireSuccess(res);
	const chunks = [];
	let size = 0;
	for await (const chunk of res.body) {
		size += chunk.length;
		if (size > maxBytes) throw new Error("选中图像超过大小限制，请缩小选区");
		chunks.push(chunk);
	}
	return { bytes: Buffer.concat(chunks, size), mimeType: (res.headers.get("content-type") ?? "image/jpeg").split(";")[0] };
}


// Library catalog and non-destructive transcript review sidecars (including
// completed/total checkpoints and a rejected-candidate count).
// A catalog row with canvas_id identifies a board, not a file for placement.
export const libraryCatalog = (courseId) => get('/api/library/catalog'+(courseId ? '?course_id='+encodeURIComponent(courseId) : ''));
// Human UI operations; intentionally absent from general assistant tools.
export const createLocalCourse = (title, teacher = '') => api('POST', '/api/local-courses', {title, teacher});
export async function importLocalVideo(course, name, bytes) {
	const response = await fetch(`${BASE}/api/courses/${encodeURIComponent(course)}/local-videos?name=${encodeURIComponent(name)}`, {
		method: 'POST', headers: {Authorization: `Bearer ${requestToken()}`, 'Content-Type': 'application/octet-stream'}, body: bytes, signal: AbortSignal.timeout(600_000),
	});
	await requireSuccess(response);
	return response.json();
}
export const settingsPath = "/api/settings";
// Dedicated, selection-scoped canvas runs; these helpers do not extend general chat tools.
export function isCanvasRunTask(task = "answer") {
	return task === "answer" || task === "propose_draft";
}
export const canvasRunPath = (id = '') => `/agent/canvas/runs${id ? `/${encodeURIComponent(id)}` : ''}`;
async function uploadAssetAt(base,name,bytes) {
	const response = await fetch(`${BASE}${base}/assets?name=${encodeURIComponent(name)}`, {
		method: 'POST', headers: { Authorization: `Bearer ${requestToken()}`, 'Content-Type': 'application/octet-stream' }, body: bytes, signal: AbortSignal.timeout(180_000),
	});
	await requireSuccess(response);
	return response.json();
}
export const transcriptReviewPath = (id) => `/api/lectures/${encodeURIComponent(id)}/transcript-review`;
export const readTranscriptReview = (id) => get(transcriptReviewPath(id));

// Sync status exposes a password presence flag. The daemon scopes reuse to its saved account.
export async function folderSyncStatus() { return api("GET", "/api/sync"); }

async function uploadAttachmentAt(base,bytes,selection) {
 const form=new FormData();form.append('image',new Blob([bytes],{type:'image/png'}),'selection.png');form.append('selection',JSON.stringify(selection));
 const response=await fetch(`${BASE}${base}/attachments`,{method:'POST',headers:{Authorization:`Bearer ${requestToken()}`},body:form,signal:AbortSignal.timeout(60000)});
 await requireSuccess(response);
 return response.json();
}

export function isCanvasId(id) {
  if (typeof id !== 'string') return false;
  if (/^nb:[a-f0-9]{32}$/.test(id)) return true;
  if (!id.startsWith('lec:')) return false;
  const lecture = id.slice(4);
  return lecture.trim().length > 0 && Buffer.byteLength(lecture) <= 100 &&
    !['.', '..'].includes(lecture) && !/[\/\\\u0000-\u001f\u007f]/u.test(lecture);
}

export const canvasPath = (canonicalId) => `/api/canvases/${encodeURIComponent(canonicalId)}`;
// Primary course notebooks carry home_course_id in their summaries.
export const listCanvases = (filters = {}) => get(`/api/canvases?${new URLSearchParams(filters)}`);
export const createCanvas = (options = {}) => api('POST', '/api/canvases', options);
export const patchCanvas = (id, changes) => api('PATCH', canvasPath(id), changes);
export const deleteCanvas = (id, {onlyEmpty=false}={}) => api('DELETE', canvasPath(id)+(onlyEmpty?'?only_empty=1':''));
const cardNotePath = (id, card) => `${canvasPath(id)}/cards/${encodeURIComponent(card)}/note`;
export const readCanvasOriginal = (id, card) => get(`${canvasPath(id)}/cards/${encodeURIComponent(card)}/original`);
export const readCanvasCardNote = (id, card) => get(cardNotePath(id, card));
export const saveCanvasCardNote = (id, card, noteId, baseBody, body) =>
  api('PUT', cardNotePath(id, card), {note_id: noteId, base_body: baseBody, body});
// Let the daemon pick the course home for the installed document format.
export const courseCanvasHome = id => api("POST", `/api/courses/${encodeURIComponent(id)}/canvas-home`, {});
export const canvasTabs = id => get(`${canvasPath(id)}/tabs`);
export const createCanvasTab = (id, title) => api("POST", `${canvasPath(id)}/tabs`, {title});
export const listCanvasFolder = (id, path = "", q = "") => get(`${canvasPath(id)}/folder?${new URLSearchParams(q ? {path, q} : {path})}`);
export const createCanvasFolder = (id, path) => api("POST", `${canvasPath(id)}/folder`, {path});
export const moveCanvasFile = (id, path, to) => api("PATCH", `${canvasPath(id)}/folder`, {path, to});
export const parseFolderPDF = (id, path) => api("POST", `${canvasPath(id)}/folder/parse`, {path});
export const placeCanvasFile = (id, path) => api("POST", `${canvasPath(id)}/folder/place`, {path});

const folderFilePath = (id, path) => `${canvasPath(id)}/folder/file?${new URLSearchParams({path})}`;
export async function readCanvasFile(id, path) {
	const response = await fetch(BASE + folderFilePath(id, path), {
		headers: {Authorization: `Bearer ${requestToken()}`}, redirect: "error",
	});
	await requireSuccess(response);
	return response.body;
}
export async function uploadCanvasFile(id, path, bytes) {
	const response = await fetch(BASE + folderFilePath(id, path), {
		method: "POST", headers: {Authorization: `Bearer ${requestToken()}`, "Content-Type": "application/octet-stream"},
		body: bytes, duplex: "half", redirect: "error",
	});
	await requireSuccess(response);
	return response.json();
}
// Canvas documents use format 10. The daemon rejects other formats before any write.
// An unsupported stored format rejects with status 422; callers may still read the original lecture.
export const readCanvasDocument = (id) => get(`${canvasPath(id)}/document`);
// A placed aside carries conversation_id. The conversation sidecar owns its history.
export const saveCanvasRecoveryCopy = (id, document) => api('POST', `${canvasPath(id)}/recovery-copy`, document);
export const listCanvasMaterials = (id) => get(`${canvasPath(id)}/material`);
export const saveCanvasDocument = (id, document) => api('PUT', `${canvasPath(id)}/document`, document);
export const readCanvasViewport = (id) => get(`${canvasPath(id)}/viewport`);
export const saveCanvasViewport = (id, viewport) => api('PUT', `${canvasPath(id)}/viewport`, viewport);
// Imported text and Office documents yield Markdown cards. The original stays in source.
// A PDF import returns one pdf card. Its page_only views reference the same source.
export const importCanvasAsset = (id,name,bytes) => uploadAssetAt(canvasPath(id),name,bytes);
// A recorded lecture is placed as a video card.
export const attachCanvasLecture = (id,pack,lecture) => api('POST',`${canvasPath(id)}/materials/attach`,{pack_id:pack,lecture_id:lecture});
export const attachCanvasMaterial = (id,pack,path) => api('POST',`${canvasPath(id)}/materials/attach`,{pack_id:pack,path});
export const importCanvasMaterial = (id,path) => api('POST',`${canvasPath(id)}/material`,{path});
// Read a one-based page from the PDF source imported into this canvas.
export const readCanvasPDFPage = (id,source,page) => get(`${canvasPath(id)}/pdf-page?${new URLSearchParams({source,page})}`);
// The daemon validates the full selection (24 sources including grouped ink).
// The result scopes source reads and selected object IDs to their owning canvas.
// Selection scope is explicit. A position or range describes one selected video card.
export function validateCanvasSelection(selection) {
	if (!selection || typeof selection !== 'object' || Array.isArray(selection)) throw new Error("缺少已审阅的画布选择");
	if (['include_video', 'video_ms', 'from_ms', 'to_ms'].some(key => Object.hasOwn(selection, key))) {
		throw new Error("请重新选择录像卡和时间范围");
	}
	const objects = selection.objects ?? [];
	if (!Array.isArray(objects) || objects.length + (selection.selection?.stroke_ids?.length ? 1 : 0) > 24) {
		throw new Error("一次最多引用 24 个画布来源，请缩小选区");
	}
}

export function readCanvasContext(id, selection) {
	validateCanvasSelection(selection);
	return api('POST', `${canvasPath(id)}/context`, selection);
}
export const canvasConversation = (id,conversation) => get(`${canvasPath(id)}/conversations/${encodeURIComponent(conversation)}`);
export const saveCanvasConversation = (id,conversation,data) => api('PUT',`${canvasPath(id)}/conversations/${encodeURIComponent(conversation)}`,data);
export const uploadCanvasAttachment = (id,bytes,selection) => uploadAttachmentAt(canvasPath(id),bytes,selection);
export const readCanvasAttachment = (id,attachment) => get(`${canvasPath(id)}/attachments/${encodeURIComponent(attachment)}`);
export const canvasAttachmentImagePath = (id,attachment) => `${canvasPath(id)}/attachments/${encodeURIComponent(attachment)}/image`;
export const searchCanvasSources = (id,query) => api('POST',`${canvasPath(id)}/sources/search`,{query});
export const readCanvasSource = (id,source,offset=0,limit=12000) => api('POST',`${canvasPath(id)}/sources/read`,{source,offset,limit});
export const resolveCanvasSource = (id,source) => api('POST',`${canvasPath(id)}/sources/resolve`,{source});

export const prepareCanvasMedia = (id,request) => api('POST',`${canvasPath(id)}/media`,request);
const mediaTaskPath = (canvas, task) => `${canvasPath(canvas)}/media/${encodeURIComponent(task)}`;
export const canvasMediaTask = (canvas, task) => get(mediaTaskPath(canvas, task));
// A task that has already finished returns the same terminal state and result.
export const cancelCanvasMedia = (canvas, task) => api('DELETE', mediaTaskPath(canvas, task));
export const canvasMediaFilePath = (id,object) => `${canvasPath(id)}/media-file/${encodeURIComponent(object)}`;

export const applyCanvasDraft = (id,draft,ids) => api('POST',canvasPath(id)+'/drafts/'+encodeURIComponent(draft)+'/apply',{accept_op_ids:ids});
export const listCanvasCommits = id => get(canvasPath(id)+'/commits');
export const revertCanvasCommit = (id,commit) => api('POST',canvasPath(id)+'/commits/'+encodeURIComponent(commit)+'/revert',{});
export const listCanvasSidebarThreads = id => get(canvasPath(id)+'/conversations');
export const exportCanvasBundle = (id,withMedia=false) => fetchBytes(canvasPath(id)+'/bundle?media='+(withMedia?'1':'0'),{maxBytes:1024**3});
export async function importCanvasBundle(bytes){
 const res=await fetch(BASE+'/api/canvases/import-bundle',{method:'POST',headers:{Authorization:'Bearer '+requestToken(),'Content-Type':'application/octet-stream'},body:bytes,signal:AbortSignal.timeout(600000)});
 await requireSuccess(res);
 return res.json();
}
const courseReviewPath = course => '/api/courses/' + encodeURIComponent(course) + '/review-drafts';
export const courseReviewTarget = course => get(courseReviewPath(course));
export const stageCourseReview = (course, proposal) => api('POST', courseReviewPath(course), proposal);
export const listCanvasDrafts = id => get(canvasPath(id)+'/drafts');
export const createCanvasDraft = (id, draft, baseHash) =>
  api('POST', canvasPath(id)+'/drafts', baseHash === undefined ? draft : {...draft, base_hash:baseHash});
export const rejectCanvasDraft = (id,draft,ids) => api('POST',canvasPath(id)+'/drafts/'+encodeURIComponent(draft)+'/reject',{reject_op_ids:ids});
export const reportCanvasTrace = (id,event) => api('POST',canvasPath(id)+'/trace',event);
export const unifiedSearch = (q,filters={}) => get('/api/unified-search?' + new URLSearchParams({q,...filters}));
export const readCanvasMemory = (id) => get(canvasPath(id)+'/memory');
export const saveCanvasMemory = (id,data) => api('PUT',canvasPath(id)+'/memory',data);
export const patchCardMemory = (id,card,data) => api('PATCH',canvasPath(id)+'/memory/cards/'+encodeURIComponent(card),data);
export const forkCard = (id,request) => api('POST',canvasPath(id)+'/fork-card',request);
