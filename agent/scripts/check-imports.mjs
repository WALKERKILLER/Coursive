// Check static production ESM dependencies without executing the assistant host.
import { readdir, readFile } from "node:fs/promises";
import { resolve, relative, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { SourceTextModule } from "node:vm";

const root = fileURLToPath(new URL("../src/", import.meta.url));
const graph = new Map();
for (const name of await readdir(root, { recursive: true })) {
	if (!name.endsWith(".mjs") || name.endsWith(".test.mjs")) continue;
	const path = resolve(root, name);
	const source = new SourceTextModule(await readFile(path, "utf8"), { identifier: path });
	const dependencies = source.dependencySpecifiers
		.filter((specifier) => specifier.startsWith("."))
		.map((specifier) => fileURLToPath(new URL(specifier, pathToFileURL(path))));
	graph.set(path, dependencies);
}

const visited = new Set();
const stack = [];
function check(path) {
	const start = stack.indexOf(path);
	if (start >= 0) {
		const cycle = [...stack.slice(start), path].map((p) => relative(root, p)).join(" -> ");
		throw new Error("Assistant import cycle: " + cycle);
	}
	if (visited.has(path)) return;
	visited.add(path);
	stack.push(path);
	for (const dependency of graph.get(path)) {
		if (graph.has(dependency)) check(dependency);
		else if (dependency.startsWith(resolve(root) + sep) && dependency.endsWith(".mjs")) {
			throw new Error("Missing production module: " + dependency);
		}
	}
	stack.pop();
}
for (const path of graph.keys()) check(path);
console.log("Checked static imports of " + graph.size + " assistant modules.");
