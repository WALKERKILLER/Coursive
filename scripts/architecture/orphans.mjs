import { posix as path } from "node:path";
import { lineAt } from "./source.mjs";

function local(file, uri) {
  if (uri.startsWith("package:coursive/")) return uri.replace("package:coursive/", "app/lib/");
  return path.join(path.dirname(file), uri.split(/[?#]/)[0]);
}

function bindings(list) {
  return list.split(",").flatMap((item) => {
    const [name, alias = name] = item.trim().split(/\s+as\s+/);
    return name ? [{ name, alias }] : [];
  });
}

function namespaceMembers(code, variable) {
  const name = variable.replaceAll("$", "\\$");
  const usage = new RegExp("(?<![\\w$])" + name + "\\s*(?:\\?\\.|\\.)\\s*([\\w$]+)", "g");
  const members = new Set([...code.matchAll(usage)].map((m) => m[1]));
  const computed = new RegExp("\\.\\.\\." + name + "\\b|\\b" + name + "\\s*\\[");
  return members.size && !computed.test(code) ? [...members] : ["*"];
}

function dynamicNames(code, offset) {
  const before = code.slice(0, offset);
  const binding = /(\{[^{};]*\}|[\w$]+)\s*=\s*(?:await\s*)?$/.exec(before)?.[1];
  if (!binding || binding.includes("...")) return ["*"];
  if (!binding.startsWith("{")) {
    const nextBinding = new RegExp("\\b" + binding.replaceAll("$", "\\$") + "\\s*=\\s*await\\s+import\\b");
    return namespaceMembers(code.slice(offset).split(nextBinding, 1)[0], binding);
  }
  return binding
    .slice(1, -1)
    .split(",")
    .map((item) => item.split(":")[0].trim())
    .filter(Boolean);
}

function agentModule(file, { code, strings }, index) {
  function dependency(offset, names) {
    const uri = strings.get(offset);
    if (uri?.startsWith(".")) index.imported(local(file, uri), names);
  }

  const declaration = /\bexport\s+(?:(default)\s+|(?:async\s+)?(?:function\s*\*?|class|const|let|var)\s+([\w$]+))/g;
  for (const m of code.matchAll(declaration)) {
    index.declared(file, m[1] ?? m[2], lineAt(code, m.index));
  }

  // Keep imported and exported names distinct on both sides of a re-export.
  for (const m of code.matchAll(/\bexport\s*\{([^}]*)\}(?:\s*from\s*\0)?/g)) {
    const items = bindings(m[1]);
    let offset = m.index + m[0].indexOf("{") + 1;
    for (const { name, alias } of items) {
      offset = code.indexOf(name, offset);
      index.declared(file, alias, lineAt(code, offset));
      offset += name.length;
    }
    if (m[0].endsWith("\0"))
      dependency(
        m.index + m[0].length - 1,
        items.map((item) => item.name),
      );
  }

  const clause = /\b(import|export)\s*(?:(?:([\w$]+)\s*,?\s*)?(\*(?:\s+as\s+\w+)?|\{[^}]*\})?\s*from\s*)?\0/g;
  for (const m of code.matchAll(clause)) {
    if (m[1] === "export" && m[3]?.startsWith("{")) continue;
    const names = m[2] ? ["default"] : [];
    if (m[3]?.startsWith("*")) {
      const namespace = m[3].split(/\s+as\s+/)[1];
      if (m[1] === "export" && namespace) index.declared(file, namespace, lineAt(code, m.index));
      names.push(...(m[1] === "import" ? namespaceMembers(code, namespace) : ["*"]));
    } else if (m[3]) names.push(...bindings(m[3].slice(1, -1)).map((item) => item.name));
    dependency(m.index + m[0].length - 1, names);
  }

  // A computed namespace may expose any export. Include alternate literal
  // paths in conditional imports and the script URLs passed to subprocesses.
  for (const m of code.matchAll(/\b(import|new\s+URL)\s*\(([^;]*?)\)(?=\s*[,;.)\]]|\s*$)/gm)) {
    if (m[1] !== "import" && !/import\s*\.\s*meta\s*\.\s*url/.test(m[2])) continue;
    const start = m.index + m[0].length - m[2].length - 1;
    const names = m[1] === "import" ? dynamicNames(code, m.index) : [];
    for (const literal of m[2].matchAll(/\0/g)) dependency(start + literal.index, names);
  }
}

function dartModule(file, { code, strings }, index) {
  // Exclude directive combinators (show/hide) from use counts. Conditional
  // imports and part files are real edges, including those from main.dart.
  const body = code.replace(/\b(?:import|export|part)\s+r?\0[^;]*;/g, (text, offset) => {
    for (const literal of text.matchAll(/\0/g)) {
      const uri = strings.get(offset + literal.index);
      if (uri?.endsWith(".dart")) index.imported(local(file, uri), []);
    }
    return text.replace(/[^\n]/g, " ");
  });

  const tokens = [...body.matchAll(/[a-zA-Z_$][\w$]*|=>|[{}()[\];=<>@.]/g)];
  const word = (i) => tokens[i]?.[0];
  let depth = 0;
  let className;
  let assigned = false;
  for (let i = 0; i < tokens.length; i++) {
    const name = word(i);
    if ("({[".includes(name)) depth++;
    if (")}]".includes(name)) depth--;
    if (!depth && (name === ";" || name === "}")) {
      className = undefined;
      assigned = false;
    }
    if (!depth && (name === "=" || name === "=>")) assigned = true;
    if (!/^[a-zA-Z$]/.test(name)) continue;
    if (!depth && word(i - 1) === "class") {
      className = name;
      index.declared(file, name, lineAt(body, tokens[i].index));
      continue;
    }
    // A named or unnamed constructor does not by itself make its class live.
    if (depth === 1 && name === className && ["(", "."].includes(word(i + 1))) continue;
    if (!depth && !assigned && word(i - 1) !== "@" && isFunction(word, i)) {
      index.declared(file, name, lineAt(body, tokens[i].index));
    } else {
      index.used(name);
    }
  }
}

function isFunction(word, i) {
  if (word(i - 1) === "get") return true;
  let j = i + 1;
  if (word(j) === "<") {
    let angle = 1;
    while (angle && word(++j)) {
      if (word(j) === "<") angle++;
      if (word(j) === ">") angle--;
    }
    j++;
  }
  if (word(j) !== "(") return false;
  let depth = 1;
  while (depth && word(++j)) {
    if (word(j) === "(") depth++;
    if (word(j) === ")") depth--;
  }
  return ["async", "sync", "{", "=>"].includes(word(j + 1));
}

// JS exports are scoped to a module. For Dart, count public identifiers
// conservatively across the library, including same-file uses and tear-offs.
export function orphanIndex() {
  const modules = [];
  const symbols = [];
  const prod = new Map();
  const tests = new Map();

  function visit(file, view) {
    const js = file.endsWith(".mjs") || file.endsWith(".js");
    const test = file.endsWith(".test.mjs") || file.startsWith("app/test/");
    const refs = test ? tests : prod;
    const candidate = !test && (js ? file.startsWith("agent/src/") : file !== "app/lib/main.dart");
    if (candidate && !["agent/src/host.mjs", "agent/src/cli.mjs"].includes(file)) modules.push({ file });
    function used(key) {
      refs.set(key, (refs.get(key) ?? 0) + 1);
    }
    const index = {
      imported(target, names) {
        used(target);
        for (const name of names) used(target + "#" + name);
      },
      declared(file, name, line) {
        if (candidate) symbols.push({ file, name, line });
      },
      used,
    };
    if (js) agentModule(file, view, index);
    else dartModule(file, view, index);
  }

  function count({ file, name }, refs) {
    if (!name) return refs.get(file) ?? 0;
    if (file.endsWith(".dart")) return refs.get(name) ?? 0;
    return (refs.get(file + "#" + name) ?? 0) + (refs.get(file + "#*") ?? 0);
  }

  function orphans(items) {
    return items
      .filter((item) => !count(item, prod))
      .map((item) => ({
        ...item,
        refsInProd: 0,
        refsInTests: count(item, tests),
      }));
  }
  return { visit, report: () => ({ modules: orphans(modules), exports: orphans(symbols) }) };
}
