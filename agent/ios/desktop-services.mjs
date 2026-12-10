const unavailable = () => {
	throw Object.assign(new Error("iPadOS 不支持桌面命令行服务"), { status: 501 });
};
export const AGY_PROVIDER_ID = "antigravity-cli";
export const registerAntigravityCliProvider = async () => false;
export const runDeskCodex = unavailable,
	runDeskDeepSeek = unavailable;
export function chatGPTLogin() {
	return { start: unavailable, status: () => ({ status: "unavailable" }) };
}
export const createJiti = unavailable;
export default unavailable;
