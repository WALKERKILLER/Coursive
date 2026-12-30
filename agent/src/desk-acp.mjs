import { spawn } from "node:child_process";
import { mkdtemp, mkdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";

import { codexEnv, deepSeekEnv, installedCodex } from "./desk-assistants.mjs";

import { prepareDeepSeek } from "./desk-deepseek.mjs";

const bridge = fileURLToPath(new URL("./desk-mcp.mjs", import.meta.url));
export const runDeskCodex = (options) => runDeskAcp("codex", options);
export const runDeskDeepSeek = (options) => runDeskAcp("deepseek-harness", options);

async function runDeskAcp(provider, options) {
	const sessionDir = await mkdtemp(join(tmpdir(), "coursive-desk-"));
	const cwd = join(sessionDir, "workspace");
	try {
		await mkdir(cwd, { mode: 0o700 });
		let launch;
		if (provider === "deepseek-harness") {
			launch = await prepareDeepSeek(cwd, deepSeekEnv());
		} else {
			const local = await installedCodex();
			if (!local) throw new Error("本机未找到 Codex 和对应的 ACP 适配器");
			/** @type {Record<string, string>} */
			const env = { ...codexEnv(), CODEX_PATH: local.runtime, INITIAL_AGENT_MODE: "read-only", NO_BROWSER: "1" };
			env.CODEX_CONFIG = JSON.stringify({
				sandbox_mode: "read-only",
				approval_policy: "never",
				web_search: "disabled",
				features: {
					shell_tool: false,
					unified_exec: false,
					view_image: false,
					image_generation: false,
					apps: false,
					plugins: false,
					multi_agent: false,
					skill_search: false,
				},
			});
			launch = { command: process.execPath, args: [local.adapter], env };
		}
		// Only the bridge reads this short-lived capability. ACP sessions may be
		// recorded by their host, so the protocol carries the path, never the key.
		const grant = join(sessionDir, "session-grant.json");
		await writeFile(grant, JSON.stringify({ url: options.url, key: options.key }), { mode: 0o600 });
		options.signal?.throwIfAborted();
		const child = spawn(launch.command, launch.args, {
			cwd,
			env: launch.env,
			stdio: ["pipe", "pipe", "pipe"],
			windowsHide: true,
		});
		return await driveSession(child, cwd, grant, provider, options);
	} finally {
		await rm(sessionDir, { recursive: true, force: true, maxRetries: 3 });
	}
}

/** @param {any} child @param {string} cwd @param {any} grant @param {string} provider @param {{prompt: string, signal?: AbortSignal, onUpdate?: (text: string) => void}} options */
async function driveSession(child, cwd, grant, provider, { prompt, signal, onUpdate = () => {} }) {
	const label = provider === "codex" ? "Codex" : "DeepSeek Harness";
	const lines = createInterface({ input: child.stdout, crlfDelay: Infinity });
	child.stderr.resume();
	const calls = new Set();
	const scopedNames = new Set(["canvas_map", "source_slice", "locate", "propose"]);
	const pending = new Map();
	let seq = 0,
		session = "",
		closed = false;
	const send = (msg) => {
		if (!closed) child.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...msg }) + "\n");
	};
	function request(method, params) {
		if (closed) return Promise.reject(new Error(label + " 会话已关闭"));
		const id = ++seq;
		return new Promise((resolve, reject) => {
			pending.set(id, { resolve, reject });
			send({ id, method, params });
		});
	}
	function stop(reason) {
		if (closed) return;
		closed = true;
		for (const p of pending.values()) p.reject(reason);
		pending.clear();
		child.stdin.end();
		child.kill();
	}
	const abort = () => stop(new Error("已取消画布整理"));
	child.on("error", stop);
	child.stdin.on("error", stop);
	/** @type {Promise<void>} */
	const exited = new Promise((resolve) =>
		child.once("close", () => {
			stop(new Error(label + " 连接已结束"));
			resolve();
		}),
	);
	lines.on("line", (line) => {
		let msg;
		try {
			msg = JSON.parse(line);
		} catch {
			return;
		}
		if (msg.id != null && !msg.method) {
			const p = pending.get(msg.id);
			if (!p) return;
			pending.delete(msg.id);
			if (msg.error) p.reject(new Error(msg.error.message ?? label + " 请求失败"));
			else p.resolve(msg.result);
		} else if (msg.method === "session/request_permission") {
			// The four named MCP tools are checked again in Go. No shell, filesystem,
			// terminal, session setting or persistent approval is provided by this client.
			const tool = msg.params?.toolCall;
			const scoped =
				msg.params?.sessionId === session &&
				msg.params?._meta?.is_mcp_tool_approval === true &&
				calls.has(tool?.toolCallId);
			const option = scoped ? msg.params?.options?.find((x) => x.kind === "allow_once") : null;
			send({
				id: msg.id,
				result: { outcome: option ? { outcome: "selected", optionId: option.optionId } : { outcome: "cancelled" } },
			});
		} else if (msg.method === "session/update") {
			const u = msg.params?.update;
			if (msg.params?.sessionId !== session) return;
			if (
				u?.sessionUpdate === "tool_call" &&
				u.rawInput?.server === "coursive" &&
				scopedNames.has(u.rawInput.tool) &&
				u.title === "mcp.coursive." + u.rawInput.tool
			)
				calls.add(u.toolCallId);
			if (u?.status === "completed" || u?.status === "failed") calls.delete(u.toolCallId);
			if (u?.sessionUpdate === "agent_message_chunk" && u.content?.type === "text") onUpdate(u.content.text);
		} else if (msg.id != null) {
			send({ id: msg.id, error: { code: -32601, message: "Client capability unavailable" } });
		}
	});
	signal?.addEventListener("abort", abort, { once: true });
	const timeout = setTimeout(() => stop(new Error(label + " 本轮整理超时")), 10 * 60_000);
	timeout.unref();
	try {
		signal?.throwIfAborted();
		await request("initialize", {
			protocolVersion: 1,
			clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false },
			clientInfo: { name: "coursive", version: "1" },
		});
		const opened = await request("session/new", {
			cwd,
			mcpServers: [{ name: "coursive", command: process.execPath, args: [bridge, grant], env: [] }],
		});
		session = opened.sessionId;
		if (provider === "codex" && opened.modes?.currentModeId !== "read-only")
			await request("session/set_mode", { sessionId: session, modeId: "read-only" });
		return await request("session/prompt", { sessionId: session, prompt: [{ type: "text", text: prompt }] });
	} finally {
		clearTimeout(timeout);
		signal?.removeEventListener("abort", abort);
		stop(new Error("画布会话已结束"));
		lines.close();
		// Wait for the adapter to release its working directory on Windows.
		await Promise.race([
			exited,
			new Promise((r) => {
				const t = setTimeout(r, 1500);
				t.unref();
			}),
		]);
	}
}
