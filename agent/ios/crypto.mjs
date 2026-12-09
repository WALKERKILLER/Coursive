import { Buffer } from "buffer";
import { sha1 } from "@noble/hashes/legacy.js";
import { sha256, sha384, sha512 } from "@noble/hashes/sha2.js";
import { hmac } from "@noble/hashes/hmac.js";

const hashes = { sha1, sha256, sha384, sha512 };
function digest(accumulator) {
	return {
		update(data, encoding) {
			accumulator.update(Buffer.from(data, encoding));
			return this;
		},
		digest(encoding) {
			const result = Buffer.from(accumulator.digest());
			return encoding ? result.toString(encoding) : result;
		},
	};
}
export const webcrypto = globalThis.crypto;
export const subtle = webcrypto.subtle;
export const randomUUID = () => webcrypto.randomUUID();
export const getRandomValues = webcrypto.getRandomValues.bind(webcrypto);
export function randomBytes(n) {
	return Buffer.from(getRandomValues(new Uint8Array(n)));
}
export function createHash(name) {
	return digest(hashes[name].create());
}
export function createHmac(name, key) {
	return digest(hmac.create(hashes[name], Buffer.from(key)));
}
export function timingSafeEqual(a, b) {
	if (a.length !== b.length) throw new RangeError("Length mismatch");
	let n = 0;
	for (let i = 0; i < a.length; i++) n |= a[i] ^ b[i];
	return n === 0;
}
export default {
	webcrypto,
	subtle,
	randomUUID,
	getRandomValues,
	randomBytes,
	createHash,
	createHmac,
	timingSafeEqual,
};
