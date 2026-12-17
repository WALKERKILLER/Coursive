import { readFile, readdir } from "node:fs/promises";
import { join } from "node:path";

const runtime = /^(?!daemon\/internal\/upgrade\/)(daemon\/internal|app\/lib|agent\/src)\//;
const rules = [
  [runtime, /\b(?:prepare_course_review|review-handout|outline_proposal|propose_outline|assembleOutline|validStudyOutline|handout_picker)\b/, "retired outline or handout pipeline"],
  [runtime, /\b(?:manifestV1|engineSatisfied)\b|PLUGIN_API_VERSION\s*=\s*["']1\./, "obsolete plugin contract"],
  [runtime, /(?:split|match|RegExp|replace|substringAfter|Cut|MustCompile)\([^\n)]{0,100}["'\`^](?:lec|nb|course):|\^\((?:\?:)?(?:lec|nb|course)(?:\|(?:lec|nb|course))+\):/, "opaque id parser"],
  [runtime, /legacyStudyFile|study-canvas\.json|WithNotebook\b|VerifyLegacyParse|RepairTranscripts|OpenLegacyFolderMaterial/, "retired v4 reader"],
  [runtime, /(?:HasPrefix|TrimPrefix|CutPrefix|startsWith|indexOf)\([^\n)]{0,128}["'`](?:nb|lec|course):|\(\?:?lec\|nb\):/, "logical IDs must remain opaque"],
  [runtime, /\/api\/notebooks\b|\/api\/lectures\/[^\s"']+\/study-canvas/, "split canvas routes"],
  [/^daemon\/internal\/canvasfiles\/repack\.go$/, /\btime\.Now\(|\buuid\.New\(/, "non-deterministic history repack"],
  [/^daemon\/internal\/(store|jobs)\//, /VerifyLegacyParse|verify_legacy_parse/, "obsolete parse queue field"],
  [/^app\/lib\/features\/export\//, /_exportRecovery\b|\.canvas["']/, "recovery or JSON Canvas in clean export"],
  [/^agent\/src\/tool-registry\//, /\bpropose_outline\b/, "private outline pipeline in registry"],
  [/^daemon\/internal\/upgrade\//, /\btime\.Now\(|\buuid\.New\(/, "non-deterministic migration"],
];

for (const [root, extension] of [["daemon/internal", ".go"], ["agent/src", ".mjs"], ["app/lib", ".dart"]]) {
  for (const entry of await readdir(root, { recursive: true })) {
    const file = join(root, entry).replaceAll("\\", "/");
    if (!(entry.endsWith(extension) || entry.endsWith(".sql")) || /(_test\.go|\.test\.mjs)$|\/(testdata|testfixture)\//.test(file)) continue;
    const source = await readFile(file, "utf8");
    for (const [scope, forbidden, message] of rules) {
      if (scope.test(file) && forbidden.test(source)) {
        throw new Error(file + ": " + message);
      }
    }
  }
}

// Exercise both projections, including the generated daemon receipt policy.
const { execFileSync } = await import("node:child_process");
execFileSync(process.execPath, ["--test", "agent/src/go-tool-contract-parity.test.mjs"], { stdio: "inherit" });
execFileSync("go", ["-C", "daemon", "test", "./internal/server", "-run", "^Test(PublicToolSnapshot|SchemaParity)$"], { stdio: "inherit" });
