#!/usr/bin/env node
// Repository-local evidence only. Only the dictionary counts can fail --check.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { generatedDart, scanSource } from "./architecture/source.mjs";
import { duplicateIndex } from "./architecture/duplicates.mjs";
import { orphanIndex } from "./architecture/orphans.mjs";

function files(root, extension) {
  return readdirSync(root, { recursive: true })
    .sort()
    .filter((file) => extension.test(file))
    .map((file) => root + "/" + file.replaceAll("\\", "/"));
}

function probe(checkOnly) {
  const helper = fileURLToPath(new URL("./architecture/entropy.go", import.meta.url));
  const go = JSON.parse(execFileSync("go", ["run", helper], { encoding: "utf8" }));
  const orphans = orphanIndex();
  const duplicates = duplicateIndex();
  let dart = 0;
  for (const file of files("app/lib", /\.dart$/)) {
    if (generatedDart(file)) continue;
    const view = scanSource(readFileSync(file, "utf8"), "dart");
    dart += [...view.code.matchAll(/\bMap\s*<\s*String\s*,\s*dynamic\s*>/g)].length;
    if (!checkOnly) {
      orphans.visit(file, view);
      duplicates.visit(file, view);
    }
  }

  if (!checkOnly) {
    for (const file of files("daemon/internal", /\.go$/)) {
      if (/_test\.go$|\/(testdata|testfixture|vendor)\//.test(file)) continue;
      const source = readFileSync(file, "utf8");
      if (!/^\/\/ Code generated .* DO NOT EDIT\./m.test(source)) duplicates.visit(file, scanSource(source, "go"));
    }
    for (const root of ["agent/src", "agent/ios", "agent/scripts"]) {
      if (!existsSync(root) && root !== "agent/src") continue;
      for (const file of files(root, /\.m?js$/)) {
        const source = readFileSync(file, "utf8");
        const view = scanSource(source, "mjs");
        orphans.visit(file, view);
        if (
          root === "agent/src" &&
          file.endsWith(".mjs") &&
          !file.endsWith(".test.mjs") &&
          !/^\/\/ .*generated .*DO NOT EDIT/im.test(source)
        )
          duplicates.visit(file, view);
      }
    }
    if (existsSync("app/test")) {
      for (const file of files("app/test", /\.dart$/)) {
        orphans.visit(file, scanSource(readFileSync(file, "utf8"), "dart"));
      }
    }
  }

  const baseline = JSON.parse(readFileSync("scripts/architecture/entropy-baseline.json", "utf8"));
  const weakTypes = {};
  for (const [key, current] of Object.entries({ go: go.weakMaps, dart })) {
    if (!Number.isSafeInteger(baseline[key]) || baseline[key] < 0) throw Error("Invalid entropy baseline for " + key);
    weakTypes[key] = { current, baseline: baseline[key], delta: current - baseline[key] };
  }
  return { goCandidates: go.candidates, orphans: orphans.report(), duplicates: duplicates.report(), weakTypes };
}

function printCandidates(title, items) {
  console.log(title + " (" + items.length + ")");
  for (const { file, line, name, package: pkg, refsInTests } of items) {
    const symbol = name ? ":" + line + " " + (pkg ? pkg + "." : "") + name : "";
    const absent = file.startsWith("agent/") ? "no imports" : "unreferenced";
    console.log("  " + file + symbol + (refsInTests ? " [test-only: " + refsInTests + "]" : " [" + absent + "]"));
  }
}

function printReport(report, checkOnly) {
  if (!checkOnly) {
    printCandidates("1. Daemon Go dead-code candidates", report.goCandidates);
    console.log("\n2. Agent & App orphan modules and exports");
    console.log("Agent exports count imports. The defining module may still use the symbol locally.");
    printCandidates("Modules", report.orphans.modules);
    printCandidates("Exports", report.orphans.exports);
    console.log("\n3. Cross-file and within-file duplicates (>= 25 normalized lines): " + report.duplicates.length);
    for (const block of report.duplicates) {
      const places = block.locations.map((item) => item.file + ":" + item.startLine + "-" + item.endLine);
      console.log("  " + block.lines + " lines  " + places.join("  "));
    }
    console.log("");
  }
  console.log("4. Weak-type ratchet (current / baseline)");
  const labels = { go: "Go map[string]any or interface{}", dart: "Dart Map<String, dynamic>" };
  for (const [key, { current, baseline, delta }] of Object.entries(report.weakTypes)) {
    const hint = delta > 0 ? "  REGRESSION +" + delta : delta < 0 ? "  lower baseline to " + current : "";
    console.log("  " + labels[key] + "  " + current + " / " + baseline + hint);
  }
}

const check = process.argv.includes("--check");
const json = process.argv.includes("--json");
const report = probe(check && !json);
if (json) console.log(JSON.stringify(report, null, 2));
else printReport(report, check);
if (check && Object.values(report.weakTypes).some(({ delta }) => delta > 0)) process.exitCode = 1;
