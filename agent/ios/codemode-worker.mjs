import "./polyfills.mjs";
import { initializeWorker } from "./worker-threads.mjs";
self.onmessage = async (event) => {
	initializeWorker(event.data.init);
	await import("@earendil-works/pi-codemode/worker");
};
