import { readFile, readdir } from "node:fs/promises";
import { join } from "node:path";

const rules = [
  [/^daemon\/internal\/(store|jobs)\//, /VerifyLegacyParse|verify_legacy_parse/, "obsolete parse queue field"],
  [/^app\/lib\/features\/export\//, /_exportRecovery\b|\.canvas["']/, "recovery or JSON Canvas in clean export"],
  [/^agent\/src\/tool-registry\//, /\bpropose_outline\b/, "private outline pipeline in registry"],
  [/^daemon\/internal\/upgrade\//, /\btime\.Now\(|\buuid\.New\(/, "non-deterministic migration"],
];

for (const [root, extension] of [["daemon/internal", ".go"], ["agent/src", ".mjs"], ["app/lib", ".dart"]]) {
  for (const entry of await readdir(root, { recursive: true })) {
    const file = join(root, entry).replaceAll("\\", "/");
    if (!(entry.endsWith(extension) || entry.endsWith(".sql")) || /(_test\.go|\.test\.mjs)$|\/(testdata|testfixture)\//.test(file)) continue;
    for (const [scope, forbidden, message] of rules) {
      if (scope.test(file) && forbidden.test(await readFile(file, "utf8"))) {
        throw new Error(file + ": " + message);
      }
    }
  }
}
