import { readFile } from "node:fs/promises";
import { basename } from "node:path";

// Missing files use their declared empty shape. Damaged existing state must
// never be mistaken for an empty object or array during read-modify-write.
export async function readStoredJSON(path, fallback) {
	try {
		const value = JSON.parse(await readFile(path, "utf8"));
		if (!value || typeof value !== "object" || Array.isArray(value) !== Array.isArray(fallback)) {
			throw new Error(`助手状态文件格式无效：${basename(path)}`);
		}
		return value;
	} catch (e) {
		if (e.code === "ENOENT") return fallback;
		if (e instanceof SyntaxError) throw new Error(`助手状态文件格式无效：${basename(path)}`, { cause: e });
		throw e;
	}
}
