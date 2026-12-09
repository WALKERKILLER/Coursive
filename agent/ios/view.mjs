const config = globalThis.__coursiveBoot;
delete globalThis.__coursiveBoot;
if (config) {
	let worker;
	let delay = 500;
	function start() {
		worker?.terminate();
		worker = new Worker("./ios-host.bundle.js", { type: "module" });
		let recovering = false;
		function recover() {
			if (recovering) return;
			recovering = true;
			worker.terminate();
			setTimeout(start, delay);
			delay = Math.min(delay * 2, 15000);
		}
		worker.onmessage = (event) => {
			if (event.data?.failed || event.data?.restart) recover();
		};
		worker.onerror = recover;
		worker.postMessage(config);
	}
	start();
}
