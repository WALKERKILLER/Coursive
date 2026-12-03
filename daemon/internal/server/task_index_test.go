package server

import (
	"bytes"
	"path/filepath"
	"testing"
)

func TestNodeTaskIndexRejectsStaleEditsAndAdmissionsAfterBackupRestore(t *testing.T) {
	exchange := t.TempDir()
	source := folderIntegratedServer(t, exchange)
	receiver := folderIntegratedServer(t, exchange)
	node := startAgentProcessTest(t, receiver, `
import assert from "node:assert/strict";
import { createInterface } from "node:readline";
import { commitTaskIndex } from "./src/daemon.mjs";
import { TaskScheduler } from "./src/tasks.mjs";

const input = createInterface({input: process.stdin});
const replies = input[Symbol.asyncIterator]();
let now = new Date("2026-10-14T08:00");
let pause = null;
const runs = [];
const scheduler = new TaskScheduler(process.argv[1], task => {
  runs.push(task.name);
  return {};
}, {
  now: () => now,
  commit: async (version, text) => {
    if (pause !== null) {
      process.stdout.write(pause + "\n");
      pause = null;
      assert.equal((await replies.next()).value, "continue");
    }
    return commitTaskIndex(version, text);
  },
});
const task = {prompt: "review", schedule: {type: "daily", time: "21:30"}};
await scheduler.create({...task, name: "original"});
pause = "stale-edit";
await assert.rejects(scheduler.create({...task, name: "new task"}), {status: 409});
await scheduler.create({...task, name: "new task"});
assert.deepEqual(scheduler.list().map(task => task.name), ["from backup", "new task"]);

now = new Date("2026-10-14T21:31");
pause = "stale-admission";
await assert.rejects(scheduler.tick(), {status: 409});
assert.deepEqual(runs, []);
await scheduler.tick();
assert.deepEqual(runs, []);
assert.deepEqual(scheduler.list().map(task => [task.name, task.enabled]), [["paused from backup", false]]);
input.close();
process.stdin.pause();
`)
	restore := func(snapshot string) {
		t.Helper()
		putFolderIntegration(t, source.Data.Roots.Data, "agent/tasks.json", snapshot)
		var zip bytes.Buffer
		if err := source.Data.Export(node.ctx, &zip, false); err != nil {
			t.Fatal(err)
		}
		preview, err := receiver.Data.Receive(node.ctx, &zip)
		if err != nil {
			t.Fatal(err)
		}
		res, err := receiver.Data.Restore(node.ctx, preview.ID, "overwrite")
		if err != nil || !res.Data {
			t.Fatalf("restore task index: %+v, %v", res, err)
		}
	}
	node.expect("stale-edit")
	// A historical object with a tasks array and no schema marker remains readable.
	restore(`{"tasks":[{"id":"backup","name":"from backup","prompt":"review","schedule":{"type":"daily","time":"21:30"},"enabled":true}]}`)
	node.resume()
	node.expect("stale-admission")
	const paused = `{"schema":"coursive/tasks@1","tasks":[{"id":"backup","name":"paused from backup","prompt":"review","schedule":{"type":"daily","time":"21:30"},"enabled":false}],"extension":42}`
	restore(paused)
	node.resume()
	node.wait()
	assertIntegrationBytes(t, receiver.Data.Roots.Data, filepath.Join("agent", "tasks.json"), paused)
}
