import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

for (const dir of ["src", "scripts"]) {
	for (const file of readdirSync(dir, { recursive: true }).sort()) {
		if (!file.endsWith(".mjs")) continue;
		if (dir === "src" && readFileSync(join(dir, file), "utf8").includes("@ts-nocheck")) {
			console.error(`${file} skips the type checker. Fix its types and remove @ts-nocheck.`);
			process.exit(1);
		}
		const result = spawnSync(process.execPath, ["--check", join(dir, file)], { stdio: "inherit" });
		if (result.status !== 0) process.exit(result.status ?? 1);
	}
}
