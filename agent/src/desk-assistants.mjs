import { execFile } from "node:child_process";
import { constants } from "node:fs";
import { access } from "node:fs/promises";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import { promisify } from "node:util";

import { deepSeekLauncher } from "./desk-deepseek.mjs";

const exec = promisify(execFile);
const windows = process.platform === "win32";

function directories() {
  const system = windows
    ? [process.env.APPDATA && join(process.env.APPDATA, "npm")]
    : ["/opt/homebrew/bin", "/usr/local/bin"];
  return /** @type {string[]} */ ([...new Set([
    ...(process.env.PATH ?? "").split(delimiter),
    join(homedir(), ".local", "bin"),
    ...system,
  ].filter(Boolean))]);
}

/** @param {(string | undefined)[]} paths */
async function executable(paths) {
  for (const path of paths) {
    if (!path) continue;
    try {
      await access(path, windows ? constants.F_OK : constants.X_OK);
      return path;
    } catch {
      // The next location may contain a usable installation.
    }
  }
  return null;
}

export async function installedCodex() {
  const dirs = directories();
  const bundled = process.platform === "darwin" ? [
    "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
    "/Applications/Codex.app/Contents/Resources/codex",
  ] : [];
  const [runtime, adapter] = await Promise.all([
    executable([process.env.CODEX_PATH, ...dirs.map(d => join(d, windows ? "codex.exe" : "codex")), ...bundled]),
    executable(dirs.map(d => windows
      ? join(d, "node_modules", "@agentclientprotocol", "codex-acp", "dist", "index.js")
      : join(d, "codex-acp"))),
  ]);
  return runtime && adapter ? { runtime, adapter } : null;
}

export function providerEnv(names, source = process.env) {
  const allowed = new Set([
    "HOME", "USERPROFILE", "PATH", "LOCALAPPDATA", "APPDATA", "SYSTEMROOT",
    "SystemRoot", "TMP", "TEMP", "TMPDIR", "LANG", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY",
    ...names,
  ]);
  return Object.fromEntries(Object.entries(source).filter(([name]) => allowed.has(name)));
}

export const codexEnv = () => providerEnv(["CODEX_HOME", "OPENAI_API_KEY", "CODEX_API_KEY"]);
const loginProbe = { timeout: 3500, maxBuffer: 16384, windowsHide: true };

async function codexStatus() {
  const local = await installedCodex();
  if (!local) return null;
  try {
    await exec(local.runtime, ["login", "status"], { ...loginProbe, env: codexEnv() });
    return {};
  } catch { return null; }
}

export const deepSeekEnv = () => providerEnv(["DSH_HOME", "DEEPSEEK_API_KEY", "DEEPSEEK_BASE_URL"]);
const registry = new Map([
  ["pi", { label: "小 C", check: async () => ({}) }],
  ["codex", { label: "本机 Codex", check: codexStatus }],
  ["deepseek-harness", { label: "DeepSeek Harness", check: async () => await deepSeekLauncher() ? {} : null }],
]);

export async function deskAssistant(id) {
  const provider = registry.get(id);
  if (!provider) return null;
  const state = await provider.check();
  return state && { id, label: provider.label, ...state };
}

export async function deskAssistants() {
  const assistants = await Promise.all([...registry.keys()].map(deskAssistant));
  return { assistants: assistants.filter(Boolean) };
}
