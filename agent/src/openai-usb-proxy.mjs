// Optional USB route in local Android builds. ADB exposes the Mac's HTTP
// proxy on device loopback while attached. Check before dispatch so removing
// the cable returns the next request to the tablet's own network.
import { connect } from "node:net";

async function available(port) {
	return new Promise((resolve) => {
		const socket = connect({ host: "127.0.0.1", port });
		const finish = (result) => { socket.destroy(); resolve(result); };
		socket.once("connect", () => finish(true));
		socket.once("error", () => finish(false));
		socket.setTimeout(300, () => finish(false));
	});
}

export async function enableOpenAIUSBProxy(port) {
	if (!Number.isInteger(port) || port < 1 || port > 65535) return;
	const { ProxyAgent } = await import("undici");
	const proxy = new ProxyAgent("http://127.0.0.1:" + port);
	const direct = globalThis.fetch;
	const hosts = new Set(["auth.openai.com", "api.openai.com"]);
	globalThis.fetch = async (input, init) => {
		const url = new URL(typeof input === "string" || input instanceof URL ? input : input.url);
		if (url.protocol === "https:" && hosts.has(url.hostname) && !init?.dispatcher && await available(port)) {
			return direct(input, { ...init, dispatcher: proxy });
		}
		return direct(input, init);
	};
}
