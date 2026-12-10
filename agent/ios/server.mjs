import { EventEmitter } from "node:events";
import { Buffer } from "buffer";
import { connection } from "./connection.mjs";

// Adapt Node's request/response event interface to authenticated, multiplexed
// loopback messages. The ordinary host route table remains the sole handler.
export function createServer(handle) {
	const cfg = connection();
	let socket,
		closed = false;
	const active = new Map();
	function connect() {
		if (closed) return;
		const peer = new WebSocket(cfg.origin.replace("http:", "ws:") + "/_ipad/connect");
		socket = peer;
		peer.onopen = () => peer.send(JSON.stringify({ kind: "ready", key: cfg.hostKey }));
		peer.onclose = () => {
			for (const response of active.values()) response.emit("close");
			active.clear();
			if (!closed) self.postMessage({ restart: true });
		};
		peer.onmessage = async ({ data }) => {
			const frame = JSON.parse(data);
			if (frame.kind === "cancel") {
				active.get(frame.id)?.emit("close");
				return;
			}
			if (frame.kind !== "request") return;
			const req = new EventEmitter(),
				res = new EventEmitter();
			const send = (kind, detail = {}) => {
				if (peer.readyState === WebSocket.OPEN) peer.send(JSON.stringify({ id: frame.id, kind, ...detail }));
			};
			const content = Buffer.from(frame.body ?? "", "base64");
			req.url = frame.path;
			req.method = frame.method;
			req.headers = { authorization: "Bearer " + cfg.token, "content-length": String(content.length) };
			req.once("newListener", function beginReading(event) {
				if (event !== "data" && event !== "end") {
					req.once("newListener", beginReading);
					return;
				}
				queueMicrotask(() => {
					if (content.length) req.emit("data", content);
					req.emit("end");
				});
			});
			req.pause = () => {};
			req.destroy = () => res.emit("close");
			res.headersSent = false;
			res.writableFinished = false;
			res.writeHead = (status, headers = {}) => {
				if (res.headersSent) return;
				res.headersSent = true;
				send("headers", { status, type: new Headers(headers).get("content-type") ?? "application/json" });
			};
			res.write = (chunk) => {
				if (!res.headersSent) res.writeHead(200);
				const raw = Buffer.from(chunk);
				for (let offset = 0; offset < raw.length; offset += 65536)
					send("data", { body: raw.subarray(offset, offset + 65536).toString("base64") });
				return true;
			};
			res.end = (chunk) => {
				if (res.writableFinished) return;
				if (!res.headersSent) res.writeHead(200);
				if (chunk != null) res.write(chunk);
				res.writableFinished = true;
				send("end");
				active.delete(frame.id);
				res.emit("finish");
				res.emit("close");
			};
			active.set(frame.id, res);
			try {
				await handle(req, res);
			} catch {
				if (!res.headersSent) res.writeHead(500);
				res.end(JSON.stringify({ error: "Assistant request failed" }));
			}
		};
	}
	return {
		listen(_port, _host, ready) {
			connect();
			ready?.();
		},
		address() {
			return { port: Number(new URL(cfg.origin).port) };
		},
		close() {
			closed = true;
			socket?.close();
		},
	};
}
export default { createServer };
