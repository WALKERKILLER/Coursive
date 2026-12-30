import { fileURLToPath } from "node:url";
export { SLOT_TARGETS } from "./plugin-manifest.mjs";
export { daemonRoute } from "./plugins/policy.mjs";
export { applySettings, validateManifest } from "./plugins/manifest.mjs";
export { PluginHost } from "./plugins/host.mjs";
export const bundledPluginsDir = fileURLToPath(new URL("../plugins/", import.meta.url));
