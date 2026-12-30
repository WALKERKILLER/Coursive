import { execFile } from "node:child_process";
import { access, readFile, writeFile } from "node:fs/promises";
import { constants } from "node:fs";
import { homedir } from "node:os";
import { delimiter, join } from "node:path";
import { promisify } from "node:util";
import { parseDocument } from "yaml";

const exec = promisify(execFile);

// Keep the runtime and account services. ACP mounts the four Coursive tools
// for this session. Other tool providers, including future plugins, stay off.
const services = new Set(
	`
  llm deepseek-llm-api-extensions session session-title agent agent-default-model
  authorization deepseek-account-platform credentials-local llm-pi-ai llm-retry
  session-persistence-jsonl session-query-sqlite session-projection session-projection-cache
  working-directory storage storage-json storage-domain jobs-local subprocess-local
  sandbox-local sandbox-policy user-approval permission-presets commands token-meter
  compaction-basic session-checkpoint-policy tool-call-timeout-policy tools
  tool-executor-native system-prompt agent-loop llm-deepseek-api-key llm-deepseek-account
  acp-app acp`
		.trim()
		.split(/\s+/)
		.map((name) => "@deepseek-ai/dsh-" + name),
);
services.add("@deepseek-ai/cordis-plugin-timer");

export async function deepSeekLauncher() {
	const candidates = [];
	if (process.platform === "darwin") {
		for (const root of ["/Applications", join(homedir(), "Applications")]) {
			candidates.push({
				command: join(root, "DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"),
				prefix: [],
			});
		}
	} else if (process.platform === "win32") {
		for (const root of /** @type {string[]} */ (
			[process.env.LOCALAPPDATA && join(process.env.LOCALAPPDATA, "Programs"), process.env.ProgramFiles].filter(Boolean)
		)) {
			const app = join(root, "DeepSeek Harness");
			candidates.push({
				command: join(app, "DeepSeek Harness.exe"),
				electron: true,
				prefix: [
					"--expose-internals",
					join(
						app,
						"resources",
						"app.asar",
						"dsh",
						"node_modules",
						"@deepseek-ai",
						"dsh-desktop-host",
						"lib",
						"cli.js",
					),
				],
			});
		}
	}
	for (const folder of (process.env.PATH ?? "").split(delimiter).filter(Boolean)) {
		candidates.push({ command: join(folder, process.platform === "win32" ? "dsh.exe" : "dsh"), prefix: [] });
	}
	for (const launcher of candidates) {
		try {
			await access(launcher.command, constants.X_OK);
			return launcher;
		} catch {
			/* Try the next installed launcher. */
		}
	}
	return null;
}

async function profile(launcher, name, cwd, env) {
	// Read the effective profile through the CLI. YAML loader expressions are
	// parsed as data and never evaluated by Coursive.
	const { stdout } = await exec(launcher.command, [...launcher.prefix, name, "--dump-config"], {
		cwd,
		env,
		timeout: 8000,
		maxBuffer: 768 * 1024,
		windowsHide: true,
	});
	const doc = parseDocument(stdout, { logLevel: "silent" });
	const rows = doc.toJS();
	if (doc.errors.length || !Array.isArray(rows)) throw new Error("无法读取 Harness 的助手配置");
	return rows;
}

export function deepSeekDeskPatch(rows, model) {
	if (
		!["deepseek-account", "deepseek-official"].includes(model?.provider) ||
		typeof model?.model !== "string" ||
		!/^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,79}$/.test(model?.model ?? "")
	) {
		throw new Error("当前 Harness 模型来源尚未接入画布");
	}
	if (!rows.some((r) => r.name === "@deepseek-ai/dsh-acp" && r.id === "acp")) {
		throw new Error("本机 Harness 缺少 ACP 模式");
	}
	const patch = [];
	for (const row of rows) {
		if (typeof row.id !== "string" || typeof row.name !== "string") throw new Error("无法确认 Harness 的插件范围");
		if (!services.has(row.name)) patch.push({ id: row.id, disabled: true });
	}
	patch.push({ id: "acp", config: model }, { id: "agent-default-model", config: model });
	return patch;
}

export async function prepareDeepSeek(cwd, baseEnv) {
	const launcher = await deepSeekLauncher();
	if (!launcher) throw new Error("本机未找到 DeepSeek Harness");
	const env = { ...baseEnv, DSH_PERMISSION_MODE: "read-only" };
	if (launcher.electron) env.ELECTRON_RUN_AS_NODE = "1";
	let rows;
	try {
		rows = await profile(launcher, "acp", cwd, env);
	} catch {
		throw new Error("无法读取 DeepSeek Harness 的 ACP 配置");
	}
	let selected = rows.find((row) => row.id === "acp")?.config;
	// Desktop owns its profile and does not expose it through --dump-config.
	// Read only the model selection from its documented personal overrides.
	const settings = join(env.DSH_HOME || join(homedir(), ".dsh"), "profiles", "desktop", "cordis.patch.yml");
	try {
		const document = parseDocument(await readFile(settings, "utf8"), { logLevel: "silent" });
		if (document.errors.length) throw new Error("无法读取 Harness 的桌面模型选择");
		const overrides = document.toJS();
		const choice = Array.isArray(overrides) && overrides.findLast((row) => row.id === "agent-default-model")?.config;
		if (choice) selected = { ...selected, ...choice };
	} catch (e) {
		if (e.code !== "ENOENT") throw new Error("无法读取 Harness 的桌面模型选择");
	}
	const patch = deepSeekDeskPatch(rows, { provider: selected?.provider, model: selected?.model });
	const file = join(cwd, "coursive-profile.json");
	await writeFile(file, JSON.stringify(patch), { mode: 0o600 });
	return { command: launcher.command, args: [...launcher.prefix, "acp", "--patch", file], env };
}
