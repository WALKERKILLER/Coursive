import assert from "node:assert/strict";
import test from "node:test";
import { sourceViolations } from "./invariants.mjs";

test("TypeScript suppressions are forbidden even in tests, JS and declarations", () => {
  for (const name of ["host.mjs", "nested/mock.test.mjs", "legacy.js", "types.d.ts"]) {
    const errors = sourceViolations("agent/src/" + name, "// @ts-ignore\n// @ts-nocheck\n/* @ts-expect-error */");
    assert.equal(errors.length, 3);
    assert.match(errors[0], /:1:.*@ts-ignore/);
  }
});

test("three code semicolons require more than 200 physical characters", () => {
  const line = "a(); b(); c();".padEnd(200);
  for (const file of ["agent/src/a.mjs", "daemon/internal/a.go", "app/lib/a.dart"]) {
    assert.deepEqual(sourceViolations(file, line), []);
    assert.equal(sourceViolations(file, line + " ").length, 1);
    assert.deepEqual(sourceViolations(file, "a(); b();".padEnd(201)), []);
  }
  assert.deepEqual(sourceViolations("agent/src/a.test.mjs", line + " "), []);
});

test("literal contents and comments do not add code semicolons or corners", () => {
  const padding = ";".repeat(210);
  const radius = "BorderRadius.circular(12)";
  const examples = [
    ["daemon/internal/a.go", "x := `\n" + padding + "\n`; y := ';'"],
    ["agent/src/a.mjs", "const re = /[\\/" + padding + "]/; f(`a` + '" + padding + "'); // ;;;"],
    ["app/lib/a.dart", "x = r'''\n" + padding + radius + "\n'''; /* /* ; */ " + radius + " */"],
    ["app/lib/a.dart", 'x = """' + padding + radius + '"""; y = r\'' + radius + "';"],
  ];
  for (const [file, source] of examples) assert.deepEqual(sourceViolations(file, source), []);
});

test("multiline templates keep line numbers after interpolation and regexes can follow comments", () => {
  const source = [
    "const label = `first ${value}",
    "second`;",
    "const re = /* separator */ /" + ";".repeat(205) + "/;",
    "a(); b(); c();".padEnd(201),
  ].join("\n");
  const errors = sourceViolations("agent/src/template.mjs", source);
  assert.equal(errors.length, 1);
  assert.match(errors[0], /template\.mjs:4:/);
});

test("bare radii span lines and comments while tokens and exemptions pass", () => {
  const source = "BorderRadius.circular(12);\nBorderRadius.circular(/* dp */\n4.5);";
  const file = "app/lib/view.dart";
  assert.equal(sourceViolations(file, source).length, 2);
  assert.deepEqual(sourceViolations(file, "BorderRadius.circular(Corners.md)"), []);
  for (const name of ["theme/tokens.dart", "features/study_canvas/study_toolbar_ui.dart", "a.g.dart", "l10n/a.dart"]) {
    assert.deepEqual(sourceViolations("app/lib/" + name, source), []);
  }
});
