import files from "./fs.mjs";

export function createRequire() {
	function require(id) {
		if (id === "fs" || id === "node:fs") return files;
		throw Object.assign(new Error("Module unavailable in bundled host: " + id), { code: "MODULE_NOT_FOUND" });
	}
	require.resolve = (id) => {
		if (id === "quickjs-wasi/quickjs.wasm") return "/bundled/quickjs.wasm";
		throw Object.assign(new Error("Module unavailable in bundled host: " + id), { code: "MODULE_NOT_FOUND" });
	};
	return require;
}
export default { createRequire };
