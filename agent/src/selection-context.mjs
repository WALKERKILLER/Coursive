// The closed SelectionContext wire shape in spec 0042. Source authorization
// and quotation verification stay with the library.
const ref = (v) => typeof v === "string" && /^[A-Za-z0-9_.:-]{1,256}$/.test(v);
const offset = (v) => Number.isSafeInteger(v) && v >= 0;

function box(r) {
	if (!Array.isArray(r) || r.length !== 4 || !r.every(Number.isFinite)) return false;
	const [x, y, w, h] = r;
	return x >= 0 && y >= 0 && w > 0 && h > 0 && x + w <= 1 && y + h <= 1;
}

export function validSelection(s) {
	if (!s || typeof s !== "object" || Array.isArray(s)) return false;
	const { kind, card_id, quote, utf16_range: range, rects } = s;
	if (!ref(card_id) || typeof quote !== "string" || !quote.trim() || quote.length > 8192) return false;
	const only = (...keys) => Object.keys(s).every((k) => ["kind", "card_id", "quote", ...keys].includes(k));
	if (kind === "subtitle") {
		return (
			only("media_ref", "start_ms", "end_ms", "sentence") &&
			ref(s.media_ref) &&
			offset(s.start_ms) &&
			offset(s.end_ms) &&
			s.start_ms < s.end_ms &&
			(!Object.hasOwn(s, "sentence") ||
				(typeof s.sentence === "string" && s.sentence.length <= 8192 && s.sentence.includes(quote)))
		);
	}
	if (!Array.isArray(range) || range.length !== 2 || !range.every(offset) || range[1] - range[0] !== quote.length)
		return false;
	if (kind === "markdown") return only("utf16_range");
	return (
		kind === "pdf" &&
		only("utf16_range", "page", "rects") &&
		offset(s.page) &&
		s.page > 0 &&
		Array.isArray(rects) &&
		rects.length >= 1 &&
		rects.length <= 1024 &&
		rects.every(box)
	);
}
