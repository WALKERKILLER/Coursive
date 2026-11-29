import { readFile } from "node:fs/promises";
import { basename } from "node:path";

// Only a missing file can stand in for an empty store.
export async function readStoredBytes(path) {
	try {
		return await readFile(path);
	} catch (e) {
		if (e.code === "ENOENT") return null;
		throw e;
	}
}

export function parseStoredJSON(path, bytes, fallback) {
	if (bytes === null) return fallback;
	const invalid = () => new Error(`助手状态文件格式无效：${basename(path)}`);
	let value;
	try {
		value = JSON.parse(bytes.toString("utf8"));
	} catch {
		throw invalid();
	}
	if (!value || typeof value !== "object" || Array.isArray(value) !== Array.isArray(fallback)) throw invalid();
	return value;
}

export async function readStoredJSON(path, fallback) {
	return parseStoredJSON(path, await readStoredBytes(path), fallback);
}
