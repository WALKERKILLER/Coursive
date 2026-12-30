import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

// Modules the type checker still skips. Remove a name when its errors are fixed; never add one.
const unchecked = ["antigravity-cli", "canvas-agent", "host", "models", "operate", "plugins/host", "tools"];

const skipped = [];
for (const dir of ["src", "scripts"]) {
	for (const file of readdirSync(dir, {recursive: true}).sort()) {
		if (!file.endsWith(".mjs")) continue;
		if (dir === "src" && readFileSync(join(dir, file), "utf8").includes("@ts-nocheck")) skipped.push(file.replaceAll("\\", "/").slice(0, -4));
		const result = spawnSync(process.execPath, ["--check", join(dir, file)], {stdio: "inherit"});
		if (result.status !== 0) process.exit(result.status ?? 1);
	}
}
if (String(skipped.sort()) !== String(unchecked)) {
	console.error(`@ts-nocheck belongs only in ${unchecked.join(", ")}; found it in ${skipped.join(", ") || "none"}.`);
	process.exit(1);
}
