export function createInterface({ input }) {
	let closed = false;

	async function* lines() {
		const decoder = new TextDecoder();
		let text = "";
		for await (const chunk of input) {
			if (closed) break;
			text += typeof chunk === "string" ? chunk : decoder.decode(chunk, { stream: true });
			let index;
			while (!closed && (index = text.indexOf("\n")) !== -1) {
				yield text.slice(0, index).replace(/\r$/, "");
				text = text.slice(index + 1);
			}
		}
		text += decoder.decode();
		if (!closed && text) yield text;
	}
	const result = {
		close() {
			closed = true;
			input.destroy?.();
		},
		[Symbol.asyncIterator]: lines,
	};
	return result;
}
export default { createInterface };
