// Only the signed application supplies the initial credentials to this worker.
let config;
export function configure(value) {
	if (config || new URL(value.origin).origin !== location.origin) throw new Error("Invalid assistant origin");
	config = Object.freeze(value);
}
export function connection() {
	if (!config) throw new Error("Assistant not connected");
	return config;
}
