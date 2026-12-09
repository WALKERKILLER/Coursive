import { Buffer } from "buffer";

export function installProviderFetch(config) {
	const network = globalThis.fetch.bind(globalThis);
	globalThis.fetch = async function (input, options) {
		const request = new Request(input, options);
		const url = new URL(request.url);
		if (url.origin === config.origin || !["https:", "http:"].includes(url.protocol)) return network(request);
		// Use one request per model operation. The Go relay streams the original
		// response and accepts only configured provider origins.
		const body = request.body ? Buffer.from(await request.arrayBuffer()).toString("base64") : undefined;
		return network(config.origin + "/_ipad/provider", {
			method: "POST",
			signal: request.signal,
			headers: { "Content-Type": "application/json", "X-Coursive-Host-Key": config.hostKey },
			body: JSON.stringify({
				url: url.href,
				method: request.method,
				headers: Object.fromEntries(request.headers),
				body,
			}),
		});
	};
}
