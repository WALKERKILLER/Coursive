import { EventEmitter } from "node:events";

export let workerData;
export const parentPort = new EventEmitter();
parentPort.postMessage = (data) => globalThis.postMessage(data);
export function initializeWorker(data) {
	workerData = data;
	globalThis.onmessage = (event) => parentPort.emit("message", event.data);
}
export class Worker extends EventEmitter {
	constructor(_specifier, options) {
		super();
		this.worker = new globalThis.Worker(new URL("codemode-worker.js", location.href), { type: "module" });
		this.worker.onmessage = (event) => this.emit("message", event.data);
		this.worker.onerror = (event) => this.emit("error", new Error(event.message));
		this.worker.postMessage({ init: options.workerData });
	}
	postMessage(value) {
		this.worker.postMessage(value);
	}
	async terminate() {
		this.worker.terminate();
		this.emit("exit", 0);
		return 0;
	}
}
