// Run with node --experimental-vm-modules. Parse static imports and exports
// without loading the host, opening the library or starting plugins.
import { readdir, readFile } from 'node:fs/promises';
import { dirname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SourceTextModule } from 'node:vm';

const source = fileURLToPath(new URL('../agent/src/', import.meta.url));
const entries = await readdir(source, { recursive: true, withFileTypes: true });
const graph = new Map();
for (const entry of entries) {
  if (!entry.isFile() || !entry.name.endsWith('.mjs') || entry.name.endsWith('.test.mjs')) continue;
  const path = join(entry.parentPath, entry.name);
  const mod = new SourceTextModule(await readFile(path, 'utf8'), { identifier: path });
  const requests = mod.moduleRequests?.map(r => r.specifier) ?? mod.dependencySpecifiers;
  graph.set(path, requests.filter(s => s.startsWith('.')).map(s => resolve(dirname(path), s)));
}

const visited = new Set();
const active = [];
function visit(path) {
  if (visited.has(path)) return;
  const at = active.indexOf(path);
  if (at >= 0) {
    const cycle = [...active.slice(at), path].map(p => relative(source, p));
    throw new Error('Agent import cycle: ' + cycle.join(' -> '));
  }
  active.push(path);
  for (const dep of graph.get(path)) {
    if (!graph.has(dep)) {
      throw new Error(`${relative(source, path)} imports outside runtime modules: ${relative(source, dep).split(sep).join('/')}`);
    }
    visit(dep);
  }
  active.pop();
  visited.add(path);
}
for (const path of graph.keys()) visit(path);
console.log(`check-agent-imports: OK (${visited.size} runtime modules)`);
