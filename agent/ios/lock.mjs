// All browser-side credential read/modify/write calls share this one host.
// Operations that span awaits use a separate lock from the WebKit event loop.
const held = new Set();
export function lockSync(path, options = {}) {
	const key = options.lockfilePath ?? path;
	if (held.has(key)) throw Object.assign(new Error("Credential file busy"), { code: "ELOCKED" });
	held.add(key);
	return () => held.delete(key);
}
export async function lock(path, options) {
	return lockSync(path, options);
}
export default { lockSync, lock };
