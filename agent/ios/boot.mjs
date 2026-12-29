import "./polyfills.mjs";
import "zone.js";
import { Buffer } from "buffer";
import { configure } from "./connection.mjs";
import { installProviderFetch } from "./fetch.mjs";
import { preload } from "./storage.mjs";

self.onmessage = async (event) => {
	self.onmessage = null;
	const config = event.data;
	configure(config);
	installProviderFetch(config);
	globalThis.Buffer = Buffer;
	globalThis.global = globalThis;
	const env = {
		COURSIVE_URL: config.origin,
		COURSIVE_TOKEN: config.token,
		COURSIVE_HOST_KEY: config.hostKey,
		COURSIVE_SCHEDULED_TOKEN: config.scheduledToken,
		AGENT_DATA_DIR: "/agent",
		LIBRARY_ROOT: "/library",
		HOME: "/agent",
		PI_PACKAGE_DIR: "/bundled",
		PI_CODING_AGENT_DIR: "/agent/plugins/pi",
	};
	globalThis.process = {
		env,
		platform: "ios",
		arch: "arm64",
		versions: {},
		features: { sea: false },
		argv: [],
		execArgv: [],
		execPath: "/bundled/host",
		pid: 1,
		ppid: 0,
		getBuiltinModule: (name) => (name === "node:sea" ? { isSea: () => false } : undefined),
		cwd: () => "/library",
		stdout: { write: () => true, isTTY: false },
		stderr: { write: () => true },
		on() {
			return this;
		},
		once() {
			return this;
		},
		off() {
			return this;
		},
		nextTick: (fn, ...args) => queueMicrotask(() => fn(...args)),
	};
	try {
		await preload();
		await import("../src/host.mjs");
	} catch (error) {
		// Only transmit a generic status to the supervisor. Provider errors
		// can include user-supplied URL parameters.
		self.postMessage({
			failed: true,
			diagnostic: COURSIVE_TEST_BUNDLE ? String(error) + "\n" + String(error.stack ?? "") : undefined,
		});
		throw error;
	}
};
