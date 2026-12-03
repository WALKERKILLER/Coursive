// Inspect the production registration tables and direct, literal HTTP calls.
// Parameterized adapters are also exercised on the wire by the three-client
// fixture in daemon/internal/server/testdata/canvas-library.
import { execFileSync } from 'node:child_process';
import { readdir, readFile } from 'node:fs/promises';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
async function sources(dir, include) {
  const base = join(root, dir);
  const entries = await readdir(base, { recursive: true, withFileTypes: true });
  const files = entries.filter(e => e.isFile() && include(e.name));
  return Promise.all(files.map(async e => {
    const path = join(e.parentPath, e.name);
    return {path: relative(root, path), code: await readFile(path, 'utf8')};
  }));
}

const [server, app, agent] = await Promise.all([
  sources('daemon/internal/server', n => n.endsWith('.go') && !n.endsWith('_test.go')),
  sources('app/lib', n => n.endsWith('.dart') && !n.startsWith('app_localizations')),
  sources('agent/src', n => n.endsWith('.mjs') && !n.endsWith('.test.mjs')),
]);
const host = agent.find(f => f.path.endsWith('host.mjs')).code;
const controller = app.find(f => f.path.endsWith('assistant_controller.dart')).code;
const routes = [];
function add(method, path, pattern) {
  routes.push({method, path, matcher: new RegExp('^' + pattern + '$')});
}
for (const {code} of server) {
  for (const [, method, path] of code.matchAll(/^\s*(?:h|mux\.HandleFunc)\(\s*"(GET|POST|PUT|PATCH|DELETE) ([^"]+)"/gm)) {
    const pattern = path.split('/').map(part => {
      if (/^\{\w+\.\.\.\}$/.test(part)) return '.+';
      if (/^\{\w+\}$/.test(part)) return '[^/]+';
      return part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    }).join('/');
    add(method, path, pattern);
  }
}
for (const [, method, path] of host.matchAll(/^route\(\s*"(\w+)"\s*,\s*"([^"]+)"/gm)) {
  add(method, '/agent' + path, '/agent' + path);
}

const errors = [];
const mirrorPath = '/api/sources/market/mirrors';
for (const [method, path] of [
  ['GET', mirrorPath], ['PUT', mirrorPath], ['POST', mirrorPath + '/test'],
  ['GET', '/api/plugins/index'], ['POST', '/api/plugins/index/{plugin}/stage'],
  ['DELETE', '/api/plugins/index/staged/{token}'],
]) {
  if (!routes.some(route => route.method === method && route.path === path)) {
    errors.push(`missing plugin marketplace operation: ${method} ${path}`);
  }
}
for (const {method, path} of routes) {
  if (/^\/api\/(notebooks(?:\/|$)|lectures\/[^/]+\/study-canvas(?:\/|$))/.test(path)) {
    errors.push(`retired canvas route registered: ${method} ${path}`);
  }
}
// Both client suites execute each named operation against a loopback server.
// Comparing with the registration table also detects a newly uncovered route.
const canvasFixture = JSON.parse(await readFile(
  join(root, 'daemon/internal/server/testdata/canvas-library/routes.json'), 'utf8',
));
const coveredCanvas = new Set(Object.values(canvasFixture.routes));
const registeredCanvas = new Set(routes
  .filter(r => r.path === '/api/canvases' || r.path.startsWith('/api/canvases/') || ['/api/courses/{id}/review-drafts','/api/courses/{id}/canvas-home'].includes(r.path))
  .map(r => r.method + ' ' + r.path));
for (const route of registeredCanvas) {
  if (!coveredCanvas.has(route)) errors.push(`canvas route missing from client fixture: ${route}`);
}
for (const route of coveredCanvas) {
  if (!registeredCanvas.has(route)) errors.push(`unregistered canvas route in client fixture: ${route}`);
}
const residentChat = JSON.parse(await readFile(
  join(root, 'daemon/internal/server/testdata/canvas-library/resident-chat.json'), 'utf8',
));
if (!routes.some(r => r.method === residentChat.method && r.path === residentChat.route)) {
  errors.push('resident canvas chat fixture has no registered host route');
}
if (residentChat.start_intent?.task !== 'propose_draft' || residentChat.start_intent?.context_scope !== 'course') {
  errors.push('resident canvas start fixture must request a pending draft from mounted materials');
}
// Keep original-file reads scoped to a stored object, including for encoded IDs.
if (canvasFixture.routes.readCanvasOriginal !== 'GET /api/canvases/{id}/cards/{card}/original') {
  errors.push('original file lookup must use the owning canvas and card');
}
// Folder browsing, raw file streaming and explicit placement have separate
// contracts. A batch upload must never double as a canvas document write.
for (const [operation, route] of Object.entries({
  uploadCanvasFile: 'POST /api/canvases/{id}/folder/file',
  readCanvasFile: 'GET /api/canvases/{id}/folder/file',
  parseFolderPDF: 'POST /api/canvases/{id}/folder/parse',
  placeCanvasFile: 'POST /api/canvases/{id}/folder/place',
})) {
  if (canvasFixture.routes[operation] !== route) errors.push(`invalid folder route for ${operation}`);
}
const calls = new Set();
for (const {code, path: file} of [...app, ...agent]) {
  // Skip computed paths: a literal prefix by itself is not a request.
  const direct = /\b(get|put|post|patch|delete|api|call)\(\s*(?:["'](GET|DELETE|POST|PATCH|PUT)["']\s*,\s*)?["'`](\/(?:api|agent)\/[\w/-]+)(?:\?[^"'`]*)?["'`]\s*[,)]/g;
  for (const match of code.matchAll(direct)) {
    const method = (match[2] || match[1]).toUpperCase();
    const path = match[3];
    calls.add(method + ' ' + path);
    if (!routes.some(r => r.method === method && r.matcher.test(path))) {
      errors.push(`${file}: unregistered ${method} ${path}`);
    }
  }
}

const events = [...new Set([...host.matchAll(/\bemit\("([a-z_]+)"/g)].map(m => m[1]))].sort();
const consumer = controller.match(/switch\s*\(e\['type'\]\)\s*\{([\s\S]*?)\n    \}/)?.[1];
const handled = new Set([...(consumer ?? '').matchAll(/case '([a-z_]+)'\s*:/g)].map(m => m[1]));
if (!routes.length || !calls.size || !events.length || !handled.size) errors.push('registration or consumer table missing');
for (const type of events) if (!handled.has(type)) errors.push(`chat event without Flutter handler: ${type}`);
for (const type of handled) if (!events.includes(type)) errors.push(`Flutter handles unissued chat event: ${type}`);

// The daemon relays only admitted Agent events to /api/events. Each admitted
// kind has a concrete host publisher and a Flutter subscription.
const relay = server.find(f => f.path.endsWith('/agent_event.go'))?.code ?? '';
const admission = relay.match(/var agentEvents\s*=\s*map\[string\]bool\s*\{([^}]*)\}/)?.[1] ?? '';
const admitted = new Set([...admission.matchAll(/"([a-z_]+)"\s*:\s*true/g)].map(m => m[1]));
const published = new Set([...host.matchAll(/api\(\s*["']POST["']\s*,\s*["']\/api\/agent\/event["']\s*,\s*\{\s*type:\s*["']([a-z_]+)["']/g)].map(m => m[1]));
const subscriptions = new Set(app.flatMap(({code}) =>
  [...code.matchAll(/\[['"]type['"]\]\s*(?:==|!=)\s*['"]([a-z_]+)['"]/g)].map(m => m[1])
));
if (!admitted.size || !published.size) errors.push('Agent event relay registration or publisher missing');
for (const kind of published) if (!admitted.has(kind)) errors.push(`Agent event rejected by daemon: ${kind}`);
for (const kind of admitted) {
  if (!published.has(kind)) errors.push(`admitted Agent event without publisher: ${kind}`);
  if (!subscriptions.has(kind)) errors.push(`admitted Agent event without Flutter subscriber: ${kind}`);
}

if (process.argv.includes('--inventory')) {
  const goWire = JSON.parse(execFileSync('go', ['run', './daemon/cmd/coursive-contracts/main.go'], {
    cwd: root, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
  }));
  const appState = app.find(f => f.path.endsWith('/core/app_state.dart')).code;
  const dispatch = appState.match(/void _onEvent\([^]*?switch\s*\(e\['type'\]\)\s*\{([^]*?)\n    \}/)?.[1] ?? '';
  const coreSubscriptions = [...dispatch.matchAll(/case '([a-z_]+)'\s*:/g)].map(m => m[1]).sort();
  if (!coreSubscriptions.length) errors.push('core Flutter event dispatch missing');
  const emitted = new Set(goWire.eventPublications.filter(s => s.type === 'literal').map(s => s.name));
  for (const kind of coreSubscriptions) {
    if (!emitted.has(kind) && !admitted.has(kind)) errors.push(`core Flutter subscription without daemon publisher: ${kind}`);
  }
  console.log(JSON.stringify({
    coreSubscriptions,
    canvasOperations: canvasFixture.routes,
    routes: routes.map(r => r.method + ' ' + r.path).sort(),
    directCalls: [...calls].sort(),
    goWire,
    chatEvents: events,
    relayedAgentEvents: [...admitted].sort(),
  }, null, 2));
}
if (errors.length) {
  console.error(errors.join('\n'));
  process.exitCode = 1;
} else if (!process.argv.includes('--inventory')) {
  console.log(`check-api-contracts: OK (${routes.length} routes, ${calls.size} literal requests, ${events.length} chat events, ${admitted.size} relayed Agent events)`);
}
