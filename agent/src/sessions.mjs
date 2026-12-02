// Conversations sync between devices (daemon's data sync carries
// agent/sessions), and each device keeps its library at another path. Pi's
// SessionManager filters a custom session folder by the cwd recorded in each
// file, which hides a conversation started on another device ("会话不存在").
// These helpers find sessions whatever cwd they recorded and run them in this
// device's library.
import {constants} from "node:fs";
import {lstat, open, readdir} from "node:fs/promises";
import {join} from "node:path";
import { buildContextEntries, parseSessionEntries, SessionManager } from "@earendil-works/pi-coding-agent";

export class Sessions {
	/** @param {string} dir the session folder; @param {string} cwd this device's library */
	constructor(dir, cwd) {
		this.dir = dir;
		this.cwd = cwd;
	}

	/** Every conversation in the folder, from any device. */
	list() {
		return SessionManager.listAll(this.dir);
	}

	/** Discover recent course files without building previews of unrelated chats. */
	async recentCourseFiles(ids, since) {
		const files = [];
		for (const entry of await readdir(this.dir, {withFileTypes:true})) {
			if (!entry.isFile() || !entry.name.endsWith(".jsonl")) continue;
			const stem = entry.name.slice(0, -6);
			const id = ids.has(stem) ? stem : stem.slice(stem.indexOf("_") + 1);
			if (!ids.has(id)) continue;
			const path = join(this.dir, entry.name);
			const info = await lstat(path).catch(error => { if (error.code !== "ENOENT") throw error; });
			if (info?.isFile() && info.mtimeMs >= since) files.push({id, path, modified:info.mtimeMs});
		}
		return files.sort((a,b) => b.modified - a.modified).slice(0,20);
	}

	/** Read the same file handle after checking its Pi header and size. */
	async reviewBranch({id, path}) {
		const file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
		try {
			const info = await file.stat();
			if (!info.isFile() || info.size < 2 || info.size > 16 * 1024 * 1024) return [];
			const prefix = Buffer.alloc(4096);
			const {bytesRead} = await file.read(prefix, 0, prefix.length, 0);
			const headerEnd = prefix.subarray(0,bytesRead).indexOf(10);
			if (headerEnd < 0) return [];
			let header;
			try { header = JSON.parse(prefix.toString("utf8", 0, headerEnd)); } catch { return []; }
			if (header?.type !== "session" || header.id !== id) return [];
			const chunks = [];
			for await (const chunk of file.createReadStream({start:0,end:info.size-1,autoClose:false})) chunks.push(chunk);
			const entries = parseSessionEntries(Buffer.concat(chunks).toString()).slice(1);
			const seen = new Set();
			for (const entry of entries) {
				if (!entry?.id || seen.has(entry.id) || (entry.parentId && !seen.has(entry.parentId))) return [];
				seen.add(entry.id);
			}
			return buildContextEntries(entries, entries.at(-1)?.id);
		} finally {
			await file.close();
		}
	}

	/** The file of conversation id, or undefined. */
	async find(id) {
		// Header-only lookup for this device's own conversations; a full scan for synced ones.
		return SessionManager.findById(this.cwd, id, this.dir) ?? (await this.list()).find((s) => s.id === id)?.path;
	}

	/** Opens a conversation file to continue in this device's library. */
	open(path) {
		return SessionManager.open(path, this.dir, this.cwd);
	}

	create() {
		return SessionManager.create(this.cwd, this.dir);
	}
}
