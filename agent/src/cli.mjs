#!/usr/bin/env node
// The coursive command: the external tools of this device, for assistants that
// run commands (docs/specs/0061-capability-gateway.md#client-surfaces). It pairs
// like the MCP server and never receives the application's owner token.
import { readFile, rename, rm, writeFile } from "node:fs/promises";
import { realpathSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { appDeskClient, appDeskDirectory } from "./desk-app.mjs";
import { policy, publicTools } from "./tool-registry/index.mjs";
import { toolFailure, validateArguments } from "./desk-guidance.mjs";

const HELP = `coursive <command>

  status                      Whether Coursive runs, and the open views
  find [words]                What Coursive can do and how
  describe <capability>       The arguments of a capability
  call <name> [arguments]     Run a capability or a tool
  tools [name]                The tools, or the arguments of one
  wait <request>              Wait for a pending request
  ui [--epoch <epoch>]        What the learner is looking at
  undo <receipt>              Undo a change

Arguments are key=value pairs, where a value may be JSON, or one JSON object.
  --request <id>   Repeat a call safely: the same ID never runs twice
  --epoch <epoch>  Refuse when the learner's view has changed since
  --image <file>   Save the page or region that a tool renders

Output is JSON. Exit codes: 0 done, 1 failed, 2 wrong usage, 3 refused,
4 pending, 5 stale, 6 unknown (check ui before trying again).`;

const EXIT = { refused: 3, rejected: 3, expired: 3, pending: 4, stale: 5, unknown: 6, failed: 1 };

export class UsageError extends Error {}

/** key=value pairs or one JSON object. */
export function readArguments(words) {
	if (words.length === 1 && words[0].startsWith("{")) {
		try {
			return JSON.parse(words[0]);
		} catch {
			throw new UsageError("The arguments are not valid JSON");
		}
	}
	return Object.fromEntries(
		words.map((word) => {
			const at = word.indexOf("=");
			if (at < 1) throw new UsageError(`Write arguments as key=value, not ${word}`);
			const value = word.slice(at + 1);
			try {
				return [word.slice(0, at), JSON.parse(value)];
			} catch {
				return [word.slice(0, at), value];
			}
		}),
	);
}

/** The options may stand anywhere after the command. */
export function readOptions(words) {
	const options = {},
		rest = [];
	for (let i = 0; i < words.length; i++) {
		if (!["--request", "--epoch", "--image"].includes(words[i])) rest.push(words[i]);
		else if (!words[i + 1]) throw new UsageError(`${words[i]} needs a value`);
		else options[words[i++].slice(2)] = words[i];
	}
	return { options, rest };
}

// The session only reaches what the pairing file beside it already allows.
export function sessionFile(directory) {
	const file = join(directory, "cli-session.json");
	return {
		read: async () => JSON.parse(await readFile(file, "utf8").catch(() => "null")),
		write: async (session) => {
			const staged = `${file}.${process.pid}`;
			await writeFile(staged, JSON.stringify(session), { mode: 0o600 });
			await rename(staged, file);
		},
		clear: () => rm(file, { force: true }),
	};
}

/** @returns {Promise<{output: any, code: number}>} */
export async function run(words, directory = appDeskDirectory()) {
	const [command, ...tail] = words;
	if (!command || ["help", "--help", "-h"].includes(command)) return { output: HELP, code: 0 };
	const { options, rest } = readOptions(tail);
	const sessions = sessionFile(directory);
	const invoke = async (name, args) => {
		const tool = publicTools.find((t) => t.name === name);
		if (!tool) throw new UsageError(`No tool is called ${name}`);
		validateArguments(tool.inputSchema, args);
		const attempt = async () => {
			const [first, image] = await appDeskClient(directory, sessions)(name, args);
			if (image && options.image) await writeFile(options.image, Buffer.from(image.data, "base64"));
			return JSON.parse(first.text);
		};
		try {
			return await attempt();
		} catch (error) {
			if (error.status !== 401) throw error;
			await sessions.clear();
			// An expired session is refused before anything runs. A tracked write
			// asks for its receipt instead, so it is never sent again from here.
			if (policy[name].receipt) throw error;
			return attempt();
		}
	};
	const one = (what) => {
		if (rest.length !== 1) throw new UsageError(`${command} needs one ${what}`);
		return rest[0];
	};
	let output;
	switch (command) {
		case "status":
		case "ui":
			output = await invoke("ui_snapshot", options.epoch ? { expected_epoch: options.epoch } : {});
			break;
		case "find":
			output = await invoke("find_capabilities", { query: rest.join(" ") });
			break;
		case "describe":
			output = await invoke("describe_capability", { id: one("capability") });
			break;
		case "tools":
			output = rest.length
				? publicTools.find((t) => t.name === one("name"))
				: publicTools.map(({ name, description }) => ({ name, description }));
			if (!output) throw new UsageError(`No tool is called ${rest[0]}`);
			break;
		case "call": {
			const [name, ...words] = rest;
			if (!name) throw new UsageError("call needs a capability or a tool");
			const args = readArguments(words);
			output = name.includes(".")
				? await invoke("call_capability", {
						id: name,
						args,
						...(options.request && { request_id: options.request }),
						...(options.epoch && { expected_epoch: options.epoch }),
					})
				: await invoke(name, { ...args, ...(options.request && { request_id: options.request }) });
			break;
		}
		case "wait": {
			const id = one("request");
			for (let i = 0; ; i++) {
				output = await invoke("get_action_status", { request_id: id });
				if (output.state !== "pending" || i === 60) break;
				await delay(1000);
			}
			break;
		}
		case "undo":
			output = await invoke("undo_action", { receipt_id: one("receipt") });
			break;
		default:
			throw new UsageError(`Unknown command ${command}. Run coursive help`);
	}
	return { output, code: EXIT[output.state] ?? 0 };
}

// The command may be started through a link.
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	try {
		const { output, code } = await run(process.argv.slice(2));
		console.log(typeof output === "string" ? output : JSON.stringify(output, null, 2));
		process.exitCode = code;
	} catch (error) {
		console.error(JSON.stringify({ state: "failed", ...toolFailure(error) }, null, 2));
		process.exitCode = error instanceof UsageError ? 2 : 1;
	}
}
