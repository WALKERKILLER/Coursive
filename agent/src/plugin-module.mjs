import { pathToFileURL } from "node:url";

export function loadPluginModule(filename, generation) {
	return import(`${pathToFileURL(filename).href}?g=${generation}`);
}
