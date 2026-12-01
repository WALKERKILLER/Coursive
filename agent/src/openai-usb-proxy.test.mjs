import assert from "node:assert/strict";
import { createServer } from "node:net";
import { once } from "node:events";
import test from "node:test";
import { enableOpenAIUSBProxy } from "./openai-usb-proxy.mjs";

test("USB transport only dispatches matching HTTPS requests while attached", async (t) => {
	const listener = createServer((socket) => socket.end());
	listener.listen(0, "127.0.0.1");
	await once(listener, "listening");
	t.after(() => { if (listener.listening) listener.close(); });
	const stub = t.mock.method(globalThis, "fetch", async (_input, init) => init?.dispatcher);
	await enableOpenAIUSBProxy(listener.address().port);
	const target = new Request("https://api.openai.com/example");
	const dispatcher = await fetch(target);
	assert.ok(dispatcher);
	assert.equal(stub.mock.calls[0].arguments[0], target);
	assert.equal(await fetch("https://example.org"), undefined);
	assert.equal(await fetch("http://auth.openai.com"), undefined);
	const explicit = {};
	assert.equal(await fetch(target, { dispatcher: explicit }), explicit);
	await new Promise((resolve) => listener.close(resolve));
	assert.equal(await fetch(target), undefined);
	await dispatcher.close();
});
