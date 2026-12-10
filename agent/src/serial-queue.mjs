// Each owner has its own queue. Failure rejects that operation's caller;
// later work still runs, and the idle queue retains no previous result.
export function createSerialQueue() {
	let tail = Promise.resolve();
	return (operation) => {
		const next = tail.then(operation);
		tail = next.then(() => {}, () => {});
		return next;
	};
}
