// Minimal client for the daemon daemon API (the agent's only data source).
import { AsyncLocalStorage } from "node:async_hooks";

const BASE = process.env.COURSIVE_URL ?? "http://127.0.0.1:0";
const TOKEN = process.env.COURSIVE_TOKEN ?? "";
const sessionIndexKey = process.env.COURSIVE_SESSION_INDEX_KEY ?? "";
delete process.env.COURSIVE_SESSION_INDEX_KEY; // Child tools inherit no index credential.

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

export async function api(method, path, body) {
	const res = await fetch(BASE + path, {
		method,
		headers: { Authorization: `Bearer ${requestToken()}`, "Content-Type": "application/json" },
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
export const readStudyConversation = (lecture,id) => get(`${studyCanvasPath(lecture)}/conversations/${encodeURIComponent(id)}`);
export const saveStudyConversation = (lecture,id,data) => api('PUT',`${studyCanvasPath(lecture)}/conversations/${encodeURIComponent(id)}`,data);
export const importStudyMaterial = (lecture,path) => api('POST',`${studyCanvasPath(lecture)}/material`,{path});
// The human UI saves documents; scoped canvas tools only read bound sources (spec 0021).
export const studyCanvasPath = (id) => `/api/lectures/${encodeURIComponent(id)}/study-canvas`;
export const readStudyCanvas = (lecture) => readCanvasDocument(`lec:${lecture}`);
export const readStudyContext = (id, selection) => api('POST',`${studyCanvasPath(id)}/context`,selection);
// Dedicated, selection-scoped canvas runs; these helpers do not extend general chat tools.
export function isCanvasRunTask(task = "answer") {
	return task === "answer" || task === "propose_draft";
}
export const canvasRunPath = (id = '') => `/agent/canvas/runs${id ? `/${encodeURIComponent(id)}` : ''}`;
// Pass through version-4 objects[].quarter_turns, sources and page-bound ink;
// the daemon validates transforms and format-8 position locks and rejects downgrades.
export const saveStudyCanvas = (id, document) => saveCanvasDocument(`lec:${id}`, document);
export const importStudyCourseware = (id, path) => api('POST', `${studyCanvasPath(id)}/assets?path=${encodeURIComponent(path)}`, {});
export async function importStudyAsset(id, name, bytes) {
	return uploadAssetAt(studyCanvasPath(id),name,bytes);
}
async function uploadAssetAt(base,name,bytes) {
	const response = await fetch(`${BASE}${base}/assets?name=${encodeURIComponent(name)}`, {
		method: 'POST', headers: { Authorization: `Bearer ${requestToken()}`, 'Content-Type': 'application/octet-stream' }, body: bytes, signal: AbortSignal.timeout(180_000),
	});
	await requireSuccess(response);
	return response.json();
}
export const transcriptReviewPath = (id) => `/api/lectures/${encodeURIComponent(id)}/transcript-review`;
export const readTranscriptReview = (id) => get(transcriptReviewPath(id));
export const saveTranscriptReview = (id, review) => api('PUT',transcriptReviewPath(id),review);
export const dismissTranscriptSuggestion = (id, suggestionId) => api('PATCH',transcriptReviewPath(id),{suggestion_id:suggestionId});

export const readStudyPDFPage = (id,source,page) => get(`${studyCanvasPath(id)}/pdf-page?source=${encodeURIComponent(source)}&page=${page}`);

export const prepareStudyMedia = (id,query) => api('POST',`${studyCanvasPath(id)}/media`,query);
export const readStudyMediaTask = (id,task) => get(`${studyCanvasPath(id)}/media/${encodeURIComponent(task)}`);
export const cancelStudyMediaTask = (id,task) => api('DELETE',`${studyCanvasPath(id)}/media/${encodeURIComponent(task)}`);

export const studyMediaFilePath = (id,object) => `${studyCanvasPath(id)}/media-file/${encodeURIComponent(object)}`;

// Folder sync configuration is user-operated; assistant access is read-only.
export async function folderSyncStatus() { return api("GET", "/api/sync"); }

// Version-2 snapshots and course-only evidence. No general assistant permission change.
export const readStudyAttachment = (lecture,id) => get(`${studyCanvasPath(lecture)}/attachments/${encodeURIComponent(id)}`);
export const searchStudySources = (lecture,query) => api('POST',`${studyCanvasPath(lecture)}/sources/search`,{query});
export const readStudySource = (lecture,source,offset=0,limit=12000) => api('POST',`${studyCanvasPath(lecture)}/sources/read`,{source,offset,limit});
export const resolveStudySource = (lecture,source) => api('POST',`${studyCanvasPath(lecture)}/sources/resolve`,{source});
export async function uploadStudyAttachment(lecture,bytes,selection){
 return uploadAttachmentAt(studyCanvasPath(lecture),bytes,selection);
}
async function uploadAttachmentAt(base,bytes,selection) {
 const form=new FormData();form.append('image',new Blob([bytes],{type:'image/png'}),'selection.png');form.append('selection',JSON.stringify(selection));
 const response=await fetch(`${BASE}${base}/attachments`,{method:'POST',headers:{Authorization:`Bearer ${requestToken()}`},body:form,signal:AbortSignal.timeout(60000)});
 await requireSuccess(response);
 return response.json();
}

// Human-created notebooks are independent of lecture workspaces.
export const listNotebooks = (courseId = '') => get('/api/notebooks?course_id=' + encodeURIComponent(courseId));
export const createNotebook = (title, course_id = '') => api('POST', '/api/notebooks', { title, course_id });
export const readNotebookCanvas = (id) => get('/api/notebooks/' + encodeURIComponent(id) + '/canvas');
export const saveNotebookCanvas = (id, document) => api('PUT', '/api/notebooks/' + encodeURIComponent(id) + '/canvas', document);
export const notebookPDFPage = (id, source, page) => get(`/api/notebooks/${encodeURIComponent(id)}/pdf-page?${new URLSearchParams({source, page:String(page)})}`);
export async function importNotebookAsset(id, name, bytes) {
 const response = await fetch(`${BASE}/api/notebooks/${encodeURIComponent(id)}/assets?name=${encodeURIComponent(name)}`, {method:'POST',headers:{Authorization:`Bearer ${requestToken()}`,'Content-Type':'application/octet-stream'},body:bytes, signal:AbortSignal.timeout(180_000)});
 await requireSuccess(response);
 return response.json();
}

// Keep object metadata such as content_scale and position_locked when
// forwarding the complete canvas document.

export function isCanvasId(id) {
  if (typeof id !== 'string') return false;
  if (/^nb:[a-f0-9]{32}$/.test(id)) return true;
  if (!id.startsWith('lec:')) return false;
  const lecture = id.slice(4);
  return lecture.trim().length > 0 && Buffer.byteLength(lecture) <= 100 &&
    !['.', '..'].includes(lecture) && !/[\/\\\u0000-\u001f\u007f]/u.test(lecture);
}

export const canvasPath = (id) => `/api/canvases/${encodeURIComponent(id)}`;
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
export const readCanvasDocument = (id) => get(`${canvasPath(id)}/document`);
// A placed aside carries conversation_id. The conversation sidecar owns its history.
export const saveCanvasDocument = (id, document) => api('PUT', `${canvasPath(id)}/document`, document);
export const readCanvasViewport = (id) => get(`${canvasPath(id)}/viewport`);
export const saveCanvasViewport = (id, viewport) => api('PUT', `${canvasPath(id)}/viewport`, viewport);
// Imported text and Office documents yield Markdown cards. The original stays in source.
// A PDF import returns one pdf card. Its page_only views reference the same source.
export const importCanvasAsset = (id,name,bytes) => uploadAssetAt(canvasPath(id),name,bytes);
export const attachCanvasLecture = (id,pack,lecture) => api('POST',`${canvasPath(id)}/materials/attach`,{pack_id:pack,lecture_id:lecture});
export const attachCanvasMaterial = (id,pack,path) => api('POST',`${canvasPath(id)}/materials/attach`,{pack_id:pack,path});
export const importCanvasMaterial = (id,path) => api('POST',`${canvasPath(id)}/material`,{path});
export const readCanvasPDFPage = (id,source,page) => get(`${canvasPath(id)}/pdf-page?${new URLSearchParams({source,page})}`);
// The daemon validates the full selection (24 sources including grouped ink).
export const readCanvasContext = (id,selection) => api('POST',`${canvasPath(id)}/context`,selection);
export const canvasConversation = (id,conversation) => get(`${canvasPath(id)}/conversations/${encodeURIComponent(conversation)}`);
export const saveCanvasConversation = (id,conversation,data) => api('PUT',`${canvasPath(id)}/conversations/${encodeURIComponent(conversation)}`,data);
export const uploadCanvasAttachment = (id,bytes,selection) => uploadAttachmentAt(canvasPath(id),bytes,selection);
export const readCanvasAttachment = (id,attachment) => get(`${canvasPath(id)}/attachments/${encodeURIComponent(attachment)}`);
export const canvasAttachmentImagePath = (id,attachment) => `${canvasPath(id)}/attachments/${encodeURIComponent(attachment)}/image`;
export const searchCanvasSources = (id,query) => api('POST',`${canvasPath(id)}/sources/search`,{query});
export const readCanvasSource = (id,source,offset=0,limit=12000) => api('POST',`${canvasPath(id)}/sources/read`,{source,offset,limit});
export const resolveCanvasSource = (id,source) => api('POST',`${canvasPath(id)}/sources/resolve`,{source});

export const prepareCanvasMedia = (id,request) => api('POST',`${canvasPath(id)}/media`,request);
export const canvasMediaTask = (id,task) => get(`${canvasPath(id)}/media/${encodeURIComponent(task)}`);
export const cancelCanvasMedia = (id,task) => api('DELETE',`${canvasPath(id)}/media/${encodeURIComponent(task)}`);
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
