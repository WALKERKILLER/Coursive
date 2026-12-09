import * as socratic from "../plugins/socratic/index.mjs";

export function loadPluginModule(path) {
	if (path === "/bundled/plugins/socratic/index.mjs") return socratic;
	throw new Error("iPadOS 仅可加载随应用签入的助手插件代码");
}
