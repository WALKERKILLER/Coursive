// Keep physical offsets in both views. A NUL marks a literal in code so that
// adjacent tokens never join and import scanners can recover the original URI.
export function scanSource(source, language) {
  const dart = language === "dart";
  const js = language === "mjs" || language === "js";
  const strings = new Map();
  const code = [];
  const uncommented = [];
  let cursor = 0;
  let beforeComment = "";

  function mask(start, end, comment = false) {
    const before = source.slice(cursor, start);
    const text = source.slice(start, end);
    const blank = text.replace(/[^\r\n]/g, " ");
    // A continuation after interpolation may start directly with a newline.
    code.push(before, comment ? blank : blank.replace(/^ /, "\0"));
    if (js && comment) beforeComment = before.trimEnd() || beforeComment;
    else beforeComment = "";
    uncommented.push(before, comment ? blank : text);
    cursor = end;
  }

  function blockEnd(start) {
    let depth = 1;
    const delimiter = /\/\*|\*\//g;
    delimiter.lastIndex = start + 2;
    for (let match; (match = delimiter.exec(source));) {
      if (match[0] === "*/" && --depth === 0) return delimiter.lastIndex;
      if (dart && match[0] === "/*") depth++;
    }
    return source.length;
  }

  function quoted(start, quote) {
    const raw = dart ? source[start - 1] === "r" && !/[\w$]/.test(source[start - 2] ?? "") : !js && quote === "`";
    const close = dart && source.startsWith(quote.repeat(3), start) ? quote.repeat(3) : quote;
    const interpolate = !raw && (dart || quote === "`");
    let chunk = start;
    let i = start + close.length;
    while (i < source.length) {
      if (!raw && source[i] === "\\") {
        i += 2;
      } else if (source.startsWith(close, i)) {
        if (chunk === start) strings.set(start, source.slice(start + close.length, i));
        i += close.length;
        break;
      } else if (interpolate && source.startsWith("${", i)) {
        mask(chunk, i + 1);
        chunk = i = scan(i + 2, 1);
      } else {
        i++;
      }
    }
    if (chunk < i) mask(chunk, i);
    return i;
  }

  // Regex literals start where an expression can begin. Consume character
  // classes and escapes before looking for the terminating slash.
  const regex = /\/(?:\\[^\r\n]|\[(?:\\[^\r\n]|[^\]\\\r\n])*\]|[^/\\[\r\n])+\/[a-z]*/y;
  function scan(start, depth) {
    const special = depth ? /[{}"'`/]/g : /["'`/]/g;
    special.lastIndex = start;
    for (let match; (match = special.exec(source));) {
      const i = match.index;
      const ch = match[0];
      if (ch === "{") depth++;
      else if (ch === "}") {
        if (--depth === 0) return i + 1;
      } else if (ch !== "/") {
        if (!dart || ch !== "`") special.lastIndex = quoted(i, ch);
      } else if (source[i + 1] === "/" || source[i + 1] === "*") {
        const end = source[i + 1] === "/" ? source.indexOf("\n", i) : blockEnd(i);
        special.lastIndex = end < 0 ? source.length : end;
        mask(i, special.lastIndex, true);
      } else if (js) {
        const before = source.slice(cursor, i).trimEnd() || beforeComment;
        if (!before || /[({[,:;=!?&|~%^*<>+-]$|\b(?:return|yield|throw|case|typeof|void|await)$/.test(before)) {
          regex.lastIndex = i;
          if (regex.test(source)) {
            special.lastIndex = regex.lastIndex;
            mask(i, special.lastIndex);
          }
        }
      }
    }
    return source.length;
  }

  scan(0, 0);
  const rest = source.slice(cursor);
  return { code: code.join("") + rest, uncommented: uncommented.join("") + rest, strings };
}

export function lineAt(source, offset) {
  return source.slice(0, offset).split("\n").length;
}

export function generatedDart(file) {
  return file.endsWith(".g.dart") || file.startsWith("app/lib/l10n/");
}
