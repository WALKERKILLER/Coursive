import { Buffer } from "buffer";
import { connection } from "./connection.mjs";

const initial = new Map();
function payload(op, path, options) {
	if (typeof path !== "string") throw new TypeError("Expected file path");
	return JSON.stringify({ op, path, ...options });
}
function decode(status, text) {
	const response = JSON.parse(text);
	if (status !== 200)
		throw Object.assign(new Error("Assistant storage: " + response.code), { code: response.code });
	return response;
}
export function sync(op, path, options) {
	const cfg = connection();
	const request = new XMLHttpRequest();
	request.open("POST", cfg.origin + "/_ipad/fs", false);
	request.setRequestHeader("Content-Type", "application/json");
	request.setRequestHeader("X-Coursive-Host-Key", cfg.hostKey);
	request.send(payload(op, path, options));
	return decode(request.status, request.responseText);
}
export async function call(op, path, options) {
	const cfg = connection();
	const response = await fetch(cfg.origin + "/_ipad/fs", {
		method: "POST",
		headers: { "Content-Type": "application/json", "X-Coursive-Host-Key": cfg.hostKey },
		body: payload(op, path, options),
	});
	return decode(response.status, await response.text());
}
export async function preload() {
	// Consume each prefetched value once during initialization. Later reads
	// observe edits published by library sync and confirmed daemon operations.
	await Promise.all(
		["assistant.json", "models.json", "keys.json"].map(async (name) => {
			const path = "/agent/" + name;
			try {
				initial.set(path, await call("read", path));
			} catch (err) {
				if (err.code !== "ENOENT") throw err;
			}
		}),
	);
}
export function forget(path) {
	initial.delete(path);
}
export function cached(path) {
	const value = initial.get(path);
	initial.delete(path);
	return value;
}
export function bytes(data, options) {
	return Buffer.from(data, typeof options === "string" ? options : options?.encoding).toString("base64");
}
export function fromBytes(value, options) {
	const data = Buffer.from(value, "base64");
	const encoding = typeof options === "string" ? options : options?.encoding;
	return encoding ? data.toString(encoding) : data;
}
export function entry(value) {
	return {
		...value,
		mtime: new Date(value.mtimeMs),
		isFile: () => value.file,
		isDirectory: () => value.dir,
		isSymbolicLink: () => value.link,
	};
}
