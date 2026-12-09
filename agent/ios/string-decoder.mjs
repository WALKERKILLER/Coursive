// Pi reads UTF-8 JSONL headers using short positional reads.
export class StringDecoder {
	constructor(encoding = "utf8") {
		this.decoder = new TextDecoder(encoding);
	}
	write(bytes) {
		return this.decoder.decode(bytes, { stream: true });
	}
	end(bytes) {
		return this.decoder.decode(bytes);
	}
}
export default { StringDecoder };
