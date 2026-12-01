// The evidence host issues citation markers. Literal marker text in a source
// is still readable, but the model cannot replay it as an issued marker.
export function neutralize(value) {
	return typeof value === "string" ? value.replace(/\[\[(?=\s*(?:e|next)\s*:)/gi, "[ [") : value;
}

const TERMINAL = new Set(["。", "！", "？", "!", "?", "；", ";", "\n"]);

/** Sentence passages with UTF-16 offsets into the unmodified source. */
export function documentPassages(text, limit = 40) {
	const sentences = [];
	function addSentence(start, end) {
		while (start < end && /\s/.test(text[start])) start++;
		while (end > start && /\s/.test(text[end - 1])) end--;
		if (start < end) sentences.push([start, end]);
	}
	let start = 0;
	for (let i = 0; i < text.length; i++) {
		const ch = text[i];
		if (TERMINAL.has(ch) || (ch === "." && (i + 1 === text.length || /\s/.test(text[i + 1])))) {
			addSentence(start, i + 1);
			start = i + 1;
		}
	}
	addSentence(start, text.length);

	const pieces = [];
	for (let [from, end] of sentences) {
		while (end - from > 600) {
			let cut = from + 600;
			if (/[\ud800-\udbff]/.test(text[cut - 1])) cut--;
			pieces.push([from, cut]);
			from = cut;
		}
		pieces.push([from, end]);
	}

	const target = Math.max(8, Math.ceil(text.length / limit));
	const ranges = [];
	for (const [from, end] of pieces) {
		const last = ranges.at(-1);
		if (last && last[1] - last[0] < target && end - last[0] <= 600) last[1] = end;
		else ranges.push([from, end]);
	}
	return ranges.map(([start, end]) => ({start, end, text: text.slice(start, end)}));
}
