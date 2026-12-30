import { readFile, readdir } from "node:fs/promises";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { generatedDart, lineAt, scanSource } from "./source.mjs";

const runtime = /^(?!daemon\/internal\/upgrade\/)(daemon\/internal|app\/lib|agent\/src)\//;
const rules = [
  [runtime, /["'](?:data\/)?agent\/sessions(?:["']|\/)|["']agent["'],\s*["']sessions["']\s*[,)]/, "retired device transcript directory"],
  [/^agent\/src\//, /\bSessionManager\.(?:open|create|listAll|findById)\s*\(/, "assistant transcripts must use native conversations"],
  [runtime, /\b(?:prepare_course_review|review-handout|outline_proposal|propose_outline|assembleOutline|validStudyOutline|handout_picker)\b/, "retired outline or handout pipeline"],
  [runtime, /\b(?:manifestV1|engineSatisfied)\b|PLUGIN_API_VERSION\s*=\s*["']1\./, "obsolete plugin contract"],
  [runtime, /(?:split|match|RegExp|replace|substringAfter|Cut|MustCompile)\([^\n)]{0,100}["'\`^](?:lec|nb|course):|\^\((?:\?:)?(?:lec|nb|course)(?:\|(?:lec|nb|course))+\):/, "opaque id parser"],
  [runtime, /(?:Cut|Split|SplitN)\(\s*[\w.]*[iI][dD]\s*,\s*["']:["']|\b(?:id|canvasId|spaceId|cardId|conversationId)\.(?:split|indexOf)\(["']:["']/, "do not split an opaque identity"],
  [runtime, /legacyStudyFile|study-canvas\.json|WithNotebook\b|VerifyLegacyParse|RepairTranscripts|OpenLegacyFolderMaterial/, "retired v4 reader"],
  [runtime, /(?:HasPrefix|TrimPrefix|CutPrefix|startsWith|indexOf)\([^\n)]{0,128}["'`](?:nb|lec|course):|\(\?:?lec\|nb\):/, "logical IDs must remain opaque"],
  [runtime, /\/api\/notebooks\b|\/api\/lectures\/[^\s"']+\/study-canvas/, "split canvas routes"],
  [/^daemon\/internal\/canvasfiles\/repack\.go$/, /\btime\.Now\(|\buuid\.New\(/, "non-deterministic history repack"],
  [/^daemon\/internal\/(store|jobs)\//, /VerifyLegacyParse|verify_legacy_parse/, "obsolete parse queue field"],
  [/^app\/lib\/features\/export\//, /_exportRecovery\b|\.canvas["']/, "recovery or JSON Canvas in clean export"],
  [/^agent\/src\/tool-registry\//, /\bpropose_outline\b/, "private outline pipeline in registry"],
  [/^daemon\/internal\/upgrade\//, /\btime\.Now\(|\buuid\.New\(/, "non-deterministic migration"],
];

const agentSource = /^agent\/src\/.*\.(?:m?js|d\.ts)$/;
const testOrFixture = /(_test\.go|\.test\.mjs)$|\/(testdata|testfixture)\//;
const cornerExemptions = new Set([
  "app/lib/theme/tokens.dart",
  "app/lib/features/study_canvas/selection/study_pen_palette.dart",
  "app/lib/features/study_canvas/study_toolbar_ui.dart",
  "app/lib/features/study_canvas/model/study_theme.dart",
]);

export function sourceViolations(file, source) {
  const errors = [];
  if (agentSource.test(file)) {
    for (const match of source.matchAll(/@ts-(?:nocheck|ignore|expect-error)\b/g)) {
      errors.push(file + ":" + lineAt(source, match.index) + ": forbidden TypeScript suppression " + match[0]);
    }
  }
  const dart = file.startsWith("app/lib/") && file.endsWith(".dart");
  if (generatedDart(file) || (!dart && (testOrFixture.test(file) || !/\.(go|mjs)$/.test(file)))) return errors;
  const { code } = scanSource(source, file.split(".").at(-1));
  const lines = source.split(/\r?\n/);
  for (const [i, text] of code.split(/\r?\n/).entries()) {
    if (lines[i].length <= 200) continue;
    if (/;(?:[^;]*;){2}/.test(text) && [...lines[i]].length > 200) {
      errors.push(file + ":" + (i + 1) + ": split statements on lines longer than 200 characters");
    }
  }
  if (dart && !cornerExemptions.has(file)) {
    for (const match of code.matchAll(/\bBorderRadius\s*\.\s*circular\s*\(\s*\d/g)) {
      errors.push(file + ":" + lineAt(source, match.index) + ": use Corners tokens for BorderRadius.circular");
    }
  }
  return errors;
}

async function verifySources() {
  const errors = [];
  for (const [root, extension] of [["daemon/internal", ".go"], ["agent/src", ".mjs"], ["app/lib", ".dart"]]) {
    for (const entry of await readdir(root, { recursive: true })) {
      const file = join(root, entry).replaceAll("\\", "/");
      const runtimeFile = (entry.endsWith(extension) || entry.endsWith(".sql")) && !testOrFixture.test(file);
      if (!runtimeFile && !agentSource.test(file) && !(root === "app/lib" && file.endsWith(".dart"))) continue;
      const source = await readFile(file, "utf8");
      errors.push(...sourceViolations(file, source));
      if (!runtimeFile) continue;
      for (const [scope, forbidden, message] of rules) {
        if (scope.test(file) && forbidden.test(source)) errors.push(file + ": " + message);
      }
    }
  }
  if (errors.length) throw new Error(errors.join("\n"));
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  await verifySources();

  // Search must not offer replaced contracts next to current ones.
  const frozen = [];
  for (const directory of ["docs/decisions", "docs/specs"]) {
    for (const name of await readdir(directory)) {
      if (!/^\d{4}-.*\.md$/.test(name)) continue;
      const status = /^(?:## Status\n+|Status: )(.+)$/m.exec(await readFile(join(directory, name), "utf8"))?.[1];
      if (/^(?:Superseded by|Deprecated)/.test(status ?? "")) frozen.push(`/${directory}/${name}`);
    }
  }
  const ignored = (await readFile(".ignore", "utf8")).split("\n").filter((line) => line.startsWith("/docs/"));
  if (frozen.sort().join("\n") !== ignored.sort().join("\n")) {
    throw new Error(".ignore must list exactly the superseded and deprecated records:\n" + frozen.join("\n"));
  }

  // Exercise both projections, including the generated daemon receipt policy.
  const { execFileSync } = await import("node:child_process");
  execFileSync(process.execPath, ["--test", "agent/src/go-tool-contract-parity.test.mjs"], { stdio: "inherit" });
  execFileSync("go", ["-C", "daemon", "test", "./internal/server", "-run", "^TestSchemaParity$"], { stdio: "inherit" });
}
