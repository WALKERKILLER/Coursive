// Run against a freshly built daemon. Both application roots are temporary.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { randomBytes } from "node:crypto";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";

function handout() {
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << >> /Contents 4 0 R >>",
    "<< /Length 0 >>\nstream\n\nendstream",
  ];
  let pdf = "%PDF-1.4\n";
  const offsets = [];
  for (const [i, content] of objects.entries()) {
    offsets.push(String(pdf.length).padStart(10, "0"));
    pdf += `${i + 1} 0 obj\n${content}\nendobj\n`;
  }
  const xref = pdf.length;
  pdf += `xref\n0 5\n0000000000 65535 f \n${offsets.map(n => n + " 00000 n \n").join("")}`;
  return Buffer.from(pdf + `trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`);
}

const args = process.argv.slice(2);
if (args[0] !== "--daemon" || !args[1]) throw Error("expected --daemon <binary>");
const root = await mkdtemp(join(tmpdir(), "coursive-folder-e2e-"));
const token = randomBytes(24).toString("hex");
const child = spawn(resolve(args[1]), ["-data",join(root,"data"),"-library",join(root,"library")], {
  env:{...process.env, COURSIVE_TOKEN: token, XDG_DATA_HOME: join(root,"xdg")},
  stdio:["ignore","pipe","inherit"],
});
const exited = once(child, "exit");
const lines = createInterface({ input: child.stdout });
try {
  const timeout = setTimeout(() => child.kill("SIGINT"), 60_000);
  let base;
  try {
    for await (const line of lines) {
      if (line.startsWith("COURSIVE_READY ")) {
        base = "http://127.0.0.1:" + JSON.parse(line.slice(15)).port;
        break;
      }
    }
    assert.ok(base, "daemon started with isolated roots");
  } finally { clearTimeout(timeout); }
  const request = async (method, path, body, binary = false) => {
    const raw = Buffer.isBuffer(body);
    const res = await fetch(base + path, { method, headers:{
      authorization: "Bearer " + token,
      "content-type": raw ? "application/octet-stream" : "application/json",
    }, body: raw ? body : JSON.stringify(body), signal: AbortSignal.timeout(30_000) });
    if (!res.ok) throw Error(`${method} ${path} ${res.status}: ${await res.text()}`);
    return binary ? Buffer.from(await res.arrayBuffer()) : res.json();
  };
  const main = await request("POST", "/api/canvases", {title:"Review"});
  const board = "/api/canvases/" + encodeURIComponent(main.id);
  const before = await request("GET", board + "/document");
  for (const path of ["week", "week/sources"]) await request("POST", board + "/folder", {path});
  const files = new Map([
    ["outline.md", Buffer.from("# Draft\nAddress translation")],
    ["slides.pdf", handout()],
    ["lecture.mp4", await readFile(new URL("../daemon/internal/server/testdata/canvas-library/clip.mp4", import.meta.url))],
    ["paging.py", Buffer.from("pages = 4\n")],
  ]);
  const fileUrl = (board, path) => board + "/folder/file?path=" + encodeURIComponent(path);
  for (const [name, bytes] of files) {
    await request("POST", fileUrl(board,"week/sources/" + name), bytes);
  }
  assert.deepEqual(await request("GET",board + "/document"),before);
  const listing = await request("GET",board + "/folder?path=week%2Fsources");
  assert.equal(listing.items.length,4);
  const physical = join(root,"library",listing.library_dir);
  for (const [name, bytes] of files) assert.deepEqual(await readFile(join(physical,"week","sources",name)),bytes);
  console.log("✓ Four original files streamed into nested directories without changing the canvas");
  const matches = await request("GET",board + "/folder?q=TRANSLATION");
  assert.deepEqual(matches.items.map(f=>f.path),["week/sources/outline.md"]);
  const objects = [];
  for (const name of files.keys()) {
    const placed = await request("POST",board + "/folder/place", {path:"week/sources/" + name});
    objects.push(...placed.objects);
  }
  assert.deepEqual(objects.map(o=>o.type), ["text","pdfdoc","video","text"]);
  assert.equal(objects[3].generation,"file-original");
  const saved = await request("PUT",board + "/document",{...before,objects});
  assert.equal(saved.objects.length,4);
  const tab = await request("POST",board + "/tabs",{title:"Midterm"});
  const page = "/api/canvases/" + encodeURIComponent(tab.id);
  const empty = await request("GET",page + "/document");
  assert.equal(empty.objects.length,0);
  assert.deepEqual((await request("GET",page + "/tabs")).tabs.map(t=>t.id),[main.id,tab.id]);
  await request("PATCH",page + "/folder",{path:"week/sources",to:"week/revision"});
  assert.equal((await request("GET",board + "/folder?path=week%2Frevision")).items.length,4);
  assert.deepEqual(await request("GET",board + "/document"),saved);
  const removed = await request("PUT",board + "/document",{...saved,objects:[]});
  assert.equal(removed.objects.length,0);
  for (const [name,bytes] of files) {
    assert.deepEqual(await request("GET",fileUrl(page,"week/revision/"+name),undefined,true),bytes);
    assert.equal((await stat(join(physical,"week","revision",name))).size,bytes.length);
  }
  console.log("✓ Explicit placement, text search, page isolation, folder moves and original preservation");
} finally {
  lines.close();
  if (child.exitCode === null && child.signalCode === null) child.kill("SIGINT");
  await exited;
  await rm(root, {recursive:true,force:true});
}
