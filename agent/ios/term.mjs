// The headless SDK defines terminal renderers during import. No terminal or
// keyboard is available inside the application-owned worker.
export class KeybindingsManager {}
export class Container {}
export class Box extends Container {}
export class Text extends Container {}
export class Spacer extends Container {}
export const TUI_KEYBINDINGS = {};
export const detectCapabilities = () => ({});
export const getCapabilities = detectCapabilities;
export const getTerminalColorMode = () => "none";
export const hyperlink = (_url, text) => text;
export const imageFallback = () => "";
export const setImageTranscoder = () => {};
export const getImageDimensions = () => undefined;
export * from "coursive-tui-colors";
export { oklabToOkhslLightness } from "coursive-tui-oklab";
export function getKeybindings() {
	throw new Error("Terminal input unavailable");
}
export function truncateToWidth(s, w) {
	return s.slice(0, w);
}
