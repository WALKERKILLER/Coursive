// Project-owned checks discovered by run-gates through the repository manifest.
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
for (const args of [
  ['scripts/check-api-contracts.mjs'],
  ['--test', 'agent/src/canvas-routes.test.mjs'],
  ['--experimental-vm-modules', 'scripts/check-agent-imports.mjs'],
]) {
  const result = spawnSync(process.execPath, args, { cwd: root, stdio: 'inherit' });
  if (result.status !== 0) {
    console.error(`verify-product-contracts: ${args.at(-1)} failed (${result.error?.message ?? result.signal ?? result.status})`);
    process.exitCode = 1;
  }
}
