import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { duplicateIndex } from "./architecture/duplicates.mjs";
import { orphanIndex } from "./architecture/orphans.mjs";
import { scanSource } from "./architecture/source.mjs";

function visit(index, file, text) {
  index.visit(file, scanSource(text, file.split(".").at(-1)));
}

test("agent roots, renamed re-exports, dynamic namespaces and test-only exports", () => {
  const index = orphanIndex();
  visit(
    index,
    "agent/src/host.mjs",
    `
    import { exposed as start } from "./bridge.mjs";
    const { useful } = await import("./lazy.mjs?generation=1");
    const more = await import("./other.mjs");
    more.live();
    new URL("./child.mjs", import.meta.url);
    // import "./unused.mjs"
    const text = 'import { old } from "./src.mjs"';
  `,
  );
  visit(index, "agent/src/cli.mjs", 'import "./bridge.mjs";');
  visit(index, "agent/src/bridge.mjs", 'export { work as exposed } from "./src.mjs";');
  visit(index, "agent/src/src.mjs", "export function work() {}\nexport const old = 1;");
  visit(index, "agent/src/child.mjs", "");
  visit(index, "agent/src/lazy.mjs", "export class useful {}\nexport async function unused() {}");
  visit(index, "agent/src/other.mjs", "export const live = 1;\nexport const dead = 2;");
  visit(index, "agent/src/unused.mjs", "export const sample = 3;");
  visit(index, "agent/src/src.test.mjs", 'import { sample } from "./unused.mjs";');
  for (const root of ["ios", "scripts"]) {
    visit(index, "agent/" + root + "/entry.mjs", 'import { root } from "../src/' + root + '.mjs";');
    visit(index, "agent/src/" + root + ".mjs", "export const root = true;");
  }
  const { modules, exports } = index.report();
  assert.deepEqual(modules, [{ file: "agent/src/unused.mjs", refsInProd: 0, refsInTests: 1 }]);
  assert.deepEqual(
    exports.map((s) => [s.name, s.line, s.refsInTests]),
    [
      ["old", 2, 0],
      ["unused", 2, 0],
      ["dead", 2, 0],
      ["sample", 1, 1],
    ],
  );
});

test("Dart references include main, parts and same-file uses but exclude constructors and comments", () => {
  const index = orphanIndex();
  visit(index, "app/lib/main.dart", "import 'package:coursive/ui.dart'; void main() { run(View()); }");
  visit(
    index,
    "app/lib/ui.dart",
    `export 'view.dart' show View, Unused;
    part 'helper.dart';
    void run(View v) { helper(); }
    void helper() {}
    // Unused();
    final label = 'unusedFn()';
  `,
  );
  visit(
    index,
    "app/lib/view.dart",
    `class View { void method() {} }
    class Unused { const Unused(); }
    T unusedFn<T>(T value) => value;`,
  );
  visit(index, "app/lib/helper.dart", "part of 'ui.dart'; void _private() {}");
  visit(index, "app/lib/fixture.dart", "void setup() {}");
  visit(index, "app/test/a_test.dart", "import 'package:coursive/fixture.dart'; void main() { setup(); }");
  const { modules, exports } = index.report();
  assert.deepEqual(
    modules.map((item) => item.file),
    ["app/lib/fixture.dart"],
  );
  assert.deepEqual(
    exports.map((s) => [s.name, s.refsInTests]),
    [
      ["Unused", 0],
      ["unusedFn", 0],
      ["setup", 1],
    ],
  );
});

test("overlapping 25-line windows yield one maximal span with original line numbers", () => {
  const index = duplicateIndex();
  const statements = Array.from({ length: 28 }, (_, i) => "step(" + i + ");");
  const body = statements.join("\n");
  visit(index, "a.dart", "{\n" + body + "\n}\nother();\n" + body);
  visit(index, "b.mjs", 'import "./init.mjs"\n' + statements.map((s) => "  " + s + " // next").join("\n\n"));
  visit(index, "c.go", statements.slice(0, 24).join("\n"));
  assert.deepEqual(index.report(), [
    {
      lines: 28,
      locations: [
        { file: "a.dart", startLine: 2, endLine: 29 },
        { file: "a.dart", startLine: 32, endLine: 59 },
        { file: "b.mjs", startLine: 2, endLine: 56 },
      ],
    },
  ]);
});

test("repeated identical lines do not generate nested duplicate reports", () => {
  const index = duplicateIndex();
  for (const file of ["a.mjs", "b.mjs"]) visit(index, file, "step();\n".repeat(30));
  assert.deepEqual(
    index.report().map((b) => b.lines),
    [30],
  );
});

test("CLI uses actual Go syntax, ignores generated Dart and ratchets each language independently", (t) => {
  const cwd = mkdtempSync(join(tmpdir(), "coursive-entropy-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  function write(name, text) {
    const file = join(cwd, name);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, text);
  }
  const cli = fileURLToPath(new URL("./check-entropy.mjs", import.meta.url));
  function run(...args) {
    const result = spawnSync(process.execPath, [cli, ...args], { cwd, encoding: "utf8" });
    assert.equal(result.stderr, "");
    return result;
  }
  write(
    "daemon/internal/sample/a.go",
    `package sample
    func Used() {}
    func onlyTest() {}
    func dead() {}
    func init() {}
    type S struct {}
    func (S) String() string { return "map[string]any" }
    var a map[string]any
    var b map [string] interface { /* empty */ }
    var c map[string]interface { Write() }
    // map[string]any
  `,
  );
  write("daemon/internal/sample/a_test.go", "package sample\nfunc TestIt(){ onlyTest() }\nvar z map[string]any");
  write("daemon/internal/testdata/bad.go", "invalid");
  write("daemon/cmd/main.go", 'package main\nimport alias "example/internal/sample"\nvar callback = alias.Used');
  write(
    "app/lib/main.dart",
    `// Map<String, dynamic>
    final text = r'Map<String, dynamic>';
    Map<String, /* comment */ dynamic> data = {};
  `,
  );
  write("app/lib/generated.g.dart", "Map<String, dynamic> data = {};");
  write("app/lib/l10n/messages.dart", "Map<String, dynamic> data = {};");
  write("agent/src/host.mjs", "");
  const baseline = "scripts/architecture/entropy-baseline.json";
  write(baseline, '{"go":1,"dart":2}');
  const result = run("--json");
  assert.equal(result.status, 0);
  const report = JSON.parse(result.stdout);
  assert.deepEqual(
    report.goCandidates.map((s) => [s.name, s.line, s.refsInTests]),
    [
      ["onlyTest", 3, 1],
      ["dead", 4, 0],
    ],
  );
  assert.equal(report.weakTypes.go.current, 2);
  assert.equal(report.weakTypes.dart.current, 1);
  const failed = run("--check");
  assert.equal(failed.status, 1);
  assert.match(failed.stdout, /lower baseline to 1/);
  write(baseline, '{"go":2,"dart":0}');
  assert.equal(run("--check").status, 1);
  write(baseline, '{"go":2,"dart":1}');
  assert.equal(run("--check").status, 0);
});
