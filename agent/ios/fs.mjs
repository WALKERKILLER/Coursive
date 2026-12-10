import { Buffer } from "buffer";
import * as storage from "./storage.mjs";
import promises from "./fs-promises.mjs";
export { promises };
export const constants = { F_OK: 0, R_OK: 4, W_OK: 2, X_OK: 1 };
export function readFileSync(path, options) {
	return storage.fromBytes(storage.cached(path) ?? storage.sync("read", path), options);
}
export function writeFileSync(path, data, options) {
	if (typeof path === "number") {
		const file = descriptors.get(path);
		if (!file?.chunks) throw new Error("Descriptor is not open for writing");
		file.chunks.push(Buffer.from(data, typeof options === "string" ? options : options?.encoding));
		return;
	}
	storage.forget(path);
	storage.sync("write", path, {
		bytes: storage.bytes(data, options),
		exclusive: options?.flag?.includes("x"),
	});
}
export function appendFileSync(path, data, options) {
	storage.forget(path);
	storage.sync("append", path, { bytes: storage.bytes(data, options) });
}
export function statSync(path) {
	return storage.entry(storage.sync("stat", path));
}
export const lstatSync = statSync;
export function accessSync(path) {
	statSync(path);
}
export function existsSync(path) {
	try {
		accessSync(path);
		return true;
	} catch {
		return false;
	}
}
export function realpathSync(path) {
	if (statSync(path).isSymbolicLink()) throw new Error("Symbolic links are not supported");
	return path;
}
realpathSync.native = realpathSync;
export function mkdirSync(path, options) {
	if (path !== "/agent" || !options?.recursive)
		storage.sync("mkdir", path, { recursive: options?.recursive });
}
export function readdirSync(path, options) {
	return storage.sync("list", path).map((e) => (options?.withFileTypes ? storage.entry(e) : e.name));
}
export function unlinkSync(path) {
	storage.forget(path);
	storage.sync("remove", path);
}
export const rmdirSync = unlinkSync;
export function renameSync(from, to) {
	storage.forget(from);
	storage.forget(to);
	storage.sync("rename", from, { to });
}
const descriptors = new Map();
let next = 0;
export function openSync(path, flags) {
	const fd = ++next;
	if (flags === "w" || flags === "wx") {
		descriptors.set(fd, { path, flags, chunks: [] });
	} else if (flags === "r") {
		accessSync(path);
		descriptors.set(fd, { path, offset: 0 });
	} else throw new Error("Unsupported open mode");
	return fd;
}
export function readSync(fd, buf, offset, length, position) {
	const file = descriptors.get(fd);
	if (!file) throw new Error("Invalid descriptor");
	const data = Buffer.from(
		storage.sync("read", file.path, { offset: position ?? file.offset, length }),
		"base64",
	);
	data.copy(buf, offset);
	if (position == null) file.offset += data.length;
	return data.length;
}
export function closeSync(fd) {
	const file = descriptors.get(fd);
	if (!file) throw new Error("Invalid descriptor");
	descriptors.delete(fd);
	if (file.chunks) writeFileSync(file.path, Buffer.concat(file.chunks), { flag: file.flags });
}
export function createReadStream(path, options = {}) {
	let closed = false;
	return {
		destroy() {
			closed = true;
		},
		async *[Symbol.asyncIterator]() {
			const size = Math.min((await promises.stat(path)).size, (options.end ?? Infinity) + 1);
			const decode = options.encoding ? new TextDecoder(options.encoding) : undefined;
			for (let offset = options.start ?? 0; !closed && offset < size; offset += 65536) {
				options.signal?.throwIfAborted();
				const value = await storage.call("read", path, { offset, length: Math.min(65536, size - offset) });
				const bytes = storage.fromBytes(value);
				yield decode ? decode.decode(bytes, { stream: true }) : bytes;
			}
			if (decode && !closed) {
				const tail = decode.decode();
				if (tail) yield tail;
			}
		},
	};
}
export function watchFile() {
	throw new Error("File watching requires the daemon");
}
export function unwatchFile() {}
function callback(fn) {
	return (...args) => {
		const done = args.pop();
		fn(...args).then((v) => done(null, v), done);
	};
}
export const readFile = callback(promises.readFile),
	stat = callback(promises.stat),
	readdir = callback(promises.readdir);
export default {
	promises,
	constants,
	readFileSync,
	writeFileSync,
	appendFileSync,
	statSync,
	lstatSync,
	accessSync,
	existsSync,
	realpathSync,
	mkdirSync,
	readdirSync,
	unlinkSync,
	rmdirSync,
	renameSync,
	openSync,
	readSync,
	closeSync,
	createReadStream,
	watchFile,
	unwatchFile,
	readFile,
	stat,
	readdir,
};
export function chmodSync(path) {
	accessSync(path);
}
export function copyFileSync(from, to) {
	writeFileSync(to, readFileSync(from));
}
export function rmSync(path, options) {
	try {
		storage.sync("remove", path, { recursive: options?.recursive });
	} catch (e) {
		if (!options?.force || e.code !== "ENOENT") throw e;
	}
}
export function watch() {
	throw new Error("Filesystem watching unavailable");
}
export function createWriteStream() {
	throw new Error("Shell output streams unavailable");
}
export function globSync() {
	throw new Error("Desktop package discovery unavailable");
}
