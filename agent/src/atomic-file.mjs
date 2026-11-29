import { randomUUID } from "node:crypto";
import { open, rename, rm } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";

const pending = new Map();

// Publish a complete file. Submissions to one path keep their order in this host.
export async function replaceFile(path, contents, mode = 0o600) {
	const target = resolve(path);
	const previous = pending.get(target);
	const write = async () => {
		const temp = join(dirname(target), ".coursive-" + randomUUID() + ".tmp");
		const file = await open(temp, "wx", mode);
		try {
			try {
				await file.writeFile(contents);
				await file.chmod(mode);
			} finally {
				await file.close();
			}
			await rename(temp, target);
		} catch (error) {
			await rm(temp, { force: true });
			throw error;
		}
	};
	const next = previous ? previous.then(write, write) : write();
	pending.set(target, next);
	try {
		await next;
	} finally {
		if (pending.get(target) === next) pending.delete(target);
	}
}
