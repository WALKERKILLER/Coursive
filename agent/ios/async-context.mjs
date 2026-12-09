let serial = 0;
// The build lowers async functions to promise continuations so scheduled
// daemon credentials and plugin abort scopes follow their own Zone.
export class AsyncLocalStorage {
	#key = "coursive.scope." + ++serial;
	getStore() {
		return globalThis.Zone.current.get(this.#key);
	}
	run(value, func, ...args) {
		return globalThis.Zone.current
			.fork({ name: this.#key, properties: { [this.#key]: value } })
			.run(func, undefined, args);
	}
}
export class AsyncResource {
	zone = globalThis.Zone.current;
	runInAsyncScope(fn, receiver, ...args) {
		return this.zone.run(fn, receiver, args);
	}
	emitDestroy() {
		return this;
	}
}
