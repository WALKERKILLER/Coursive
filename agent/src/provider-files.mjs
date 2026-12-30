import { unlink } from "node:fs/promises";
import { replaceFile } from "./atomic-file.mjs";
import { parseStoredJSON, readStoredBytes } from "./stored-json.mjs";

function sameBytes(a, b) {
	return a === null || b === null ? a === b : a.equals(b);
}

export function providerEntries(file) {
	const entries = file.providers ?? {};
	if (typeof entries !== "object" || Array.isArray(entries)) throw new Error("models.json 中的 providers 格式无效");
	return entries;
}

// These three Pi configuration documents have independent consumers and modes.
// Keep originals in memory during the edit so an ordinary publication failure
// restores the exact bytes already replaced, without creating credential backups.
export async function editProviderFiles(paths, edit, afterPublish) {
	const values = {};
	const files = [];
	for (const [name, path] of Object.entries(paths)) {
		const before = await readStoredBytes(path);
		const value = Object.assign(Object.create(null), parseStoredJSON(path, before, {}));
		if (name === "models") value.providers = providerEntries(value);
		values[name] = value;
		files.push({ path, before, value, initial: JSON.stringify(value), mode: name === "links" ? 0o644 : 0o600 });
	}
	const result = await edit(values);
	const applied = [];
	try {
		for (const file of files) {
			if (JSON.stringify(file.value) === file.initial) continue;
			const latest = await readStoredBytes(file.path);
			if (!sameBytes(latest, file.before)) {
				throw new Error("模型配置在编辑期间已被其他程序修改，请重试");
			}
			file.published = Buffer.from(JSON.stringify(file.value, null, 2) + "\n");
			await replaceFile(file.path, file.published, file.mode);
			applied.push(file);
		}
		await afterPublish?.();
	} catch (error) {
		const failures = [];
		for (const file of applied.reverse()) {
			try {
				const current = await readStoredBytes(file.path);
				if (!current?.equals(file.published)) throw new Error("模型配置已被其他程序修改，已保留其更改");
				if (file.before === null) await unlink(file.path);
				else await replaceFile(file.path, file.before, file.mode);
			} catch (failure) {
				failures.push(failure);
			}
		}
		if (failures.length)
			throw new AggregateError([error, ...failures], "模型配置保存失败，部分文件未能还原，请检查后重试");
		throw error;
	}
	return result;
}
