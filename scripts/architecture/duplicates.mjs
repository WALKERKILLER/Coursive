const minimum = 25;

function normalize(file, { code, uncommented }) {
  const lines = [];
  const text = uncommented.split("\n");
  const go = file.endsWith(".go");
  const js = file.endsWith(".mjs");
  let importBlock = false;
  for (const [i, masked] of code.split("\n").entries()) {
    const tokens = masked.trim();
    if (importBlock || /^import\b(?!\s*[.(])/.test(tokens) || (go && /^import\s*\(/.test(tokens))) {
      if (go) importBlock = (importBlock || tokens.includes("(")) && !tokens.includes(")");
      else importBlock = !tokens.includes(";") && !(js && tokens.includes("\0"));
      continue;
    }
    const value = text[i].trim().replace(/\s+/g, " ");
    if (value && value !== "{" && value !== "}") lines.push({ value, line: i + 1 });
  }
  return lines;
}

export function duplicateIndex() {
  const dictionary = new Map();
  const windows = new Map();
  const matches = new Map();

  function visit(file, view) {
    const lines = normalize(file, view);
    const ids = lines.map(({ value }) => {
      if (!dictionary.has(value)) dictionary.set(value, dictionary.size);
      return dictionary.get(value);
    });
    const unit = { file, ids, lines };
    for (let i = 0; i <= ids.length - minimum; i++) {
      const key = ids.slice(i, i + minimum).join(",");
      const earlier = windows.get(key) ?? [];
      for (const { unit: other, start } of earlier) {
        const limit = unit === other ? Math.min(i - start, ids.length - i) : ids.length - i;
        if (limit < minimum) continue;
        // Only the leftmost window of a pair may start a maximal match.
        if (i && start && ids[i - 1] === other.ids[start - 1]) continue;
        let length = minimum;
        while (length < limit && ids[i + length] === other.ids[start + length]) length++;
        const block = ids.slice(i, i + length).join(",");
        const locations = matches.get(block) ?? new Map();
        for (const [source, pos] of [
          [other, start],
          [unit, i],
        ]) {
          const startLine = source.lines[pos].line;
          const endLine = source.lines[pos + length - 1].line;
          locations.set(source.file + ":" + startLine, { file: source.file, startLine, endLine });
        }
        matches.set(block, locations);
      }
      earlier.push({ unit, start: i });
      windows.set(key, earlier);
    }
  }

  function report() {
    const ranked = [...matches]
      .map(([key, locations]) => ({
        lines: key.split(",").length,
        locations: [...locations.values()],
      }))
      .sort((a, b) => b.lines - a.lines);
    // Repeated lines can align at several offsets within the same two copies.
    const maximal = [];
    for (const block of ranked) {
      const covered = maximal.some((larger) =>
        block.locations.every((part) =>
          larger.locations.some(
            (whole) => whole.file === part.file && whole.startLine <= part.startLine && whole.endLine >= part.endLine,
          ),
        ),
      );
      if (!covered) maximal.push(block);
    }
    return maximal;
  }
  return { visit, report };
}
