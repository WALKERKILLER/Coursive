const markerStart = /\[\[(?=\s*(?:(?:e|next)\s*:|e\d+\s*\]\]))/gi;
const sentenceEnd = new Set(["。", "！", "？", "!", "?", "；", ";", "\n"]);
const maxPassageLength = 600;

// Source material can contain strings that resemble this run's evidence markers.
export function neutralize(value) {
	return typeof value === "string" ? value.replace(markerStart, "[ [") : value;
}

/** Return passages with UTF-16 offsets into the original, unmodified text. */
export function documentPassages(text, limit = 40) {
	const passages = [];
	const targetLength = Math.max(8, Math.ceil(text.length / limit));

	function addRange(start, end) {
		const last = passages.at(-1);
		if (last && last.end - last.start < targetLength && end - last.start <= maxPassageLength) {
			last.end = end;
		} else {
			passages.push({ start, end });
		}
	}

	function addSentence(start, end) {
		while (start < end && /\s/.test(text[start])) start++;
		while (end > start && /\s/.test(text[end - 1])) end--;
		while (end - start > maxPassageLength) {
			let cut = start + maxPassageLength;
			if (/[\ud800-\udbff]/.test(text[cut - 1])) cut--;
			addRange(start, cut);
			start = cut;
		}
		if (start < end) addRange(start, end);
	}

	let start = 0;
	for (let i = 0; i < text.length; i++) {
		const period = text[i] === "." && (i + 1 === text.length || /\s/.test(text[i + 1]));
		if (period || sentenceEnd.has(text[i])) {
			addSentence(start, i + 1);
			start = i + 1;
		}
	}
	addSentence(start, text.length);
	return passages.map(({ start, end }) => ({ start, end, text: text.slice(start, end) }));
}

/** Timestamped lines as written by the daemon in the form "[start–end ms] text". */
export function transcriptLines(text) {
	const lines = [];
	for (const line of text.split("\n")) {
		const match = /^\[(\d+)[–-](\d+) ms\]\s*(.*)$/.exec(line.trim());
		if (match && match[3].trim()) {
			lines.push({ from: Number(match[1]), to: Number(match[2]), text: match[3].trim() });
		}
	}
	return lines;
}
