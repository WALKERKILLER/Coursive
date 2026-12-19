import { spawn } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import assert from "node:assert/strict";
import test from "node:test";
import { packageAntigravity } from "./package-antigravity.mjs";
import { toolFailure } from "../src/desk-guidance.mjs";

test("portable stdio initializes offline and recovers from invalid input and cancellation", {timeout:20000}, async t=>{
 const home=await mkdtemp(join(tmpdir(),"coursive-plugin-"));
 t.after(()=>rm(home,{recursive:true,force:true}));
 const root=join(home,"plugin");
 await packageAntigravity(root);
 const read=path=>readFile(join(root,path),"utf8");
 const config=JSON.parse(await read("mcp_config.json")).mcpServers.desk;
 assert.equal(config.command,"node");
 assert.ok((await read("rules/AGENTS.md")).trim().split("\n").length<=10);
 for(const name of ["coursive-canvas","coursive-4layer-review"]){
  assert.ok((await read("skills/"+name+"/SKILL.md")).startsWith("---\nname: "+name+"\n"));
 }
 const script=config.args[0].replace("$"+"{PLUGIN_ROOT}",root);
 const proc=spawn(process.execPath,[script],{cwd:home,env:{HOME:home,USERPROFILE:home,XDG_DATA_HOME:home,SystemRoot:process.env.SystemRoot}});
 t.after(()=>proc.kill());
 const lines=createInterface({input:proc.stdout})[Symbol.asyncIterator]();
 let id=0;
 const send=data=>proc.stdin.write(JSON.stringify({jsonrpc:"2.0",...data})+"\n");
 async function request(method,params,cancel=false){
  send({id:++id,method,params});
  if(cancel)send({method:"notifications/cancelled",params:{requestId:id}});
  const msg=JSON.parse((await lines.next()).value);
  assert.equal(msg.id,id);
  return msg.result;
 }
 const hello=await request("initialize",{protocolVersion:"2025-06-18"});
 assert.match(hello.instructions,/link_anchor/);
 const {tools}=await request("tools/list");
 assert.equal(tools.length,37);
 const bad=await request("tools/call",{name:"bind_canvas_course",arguments:{course_id:12}});
 assert.deepEqual(bad.structuredContent.missing_fields,["canvas_id"]);
 assert.deepEqual(bad.structuredContent.invalid_fields,["course_id"]);
 const offline=await request("tools/call",{name:"list_canvases",arguments:{}},true);
 assert.equal(offline.isError,true);
 assert.deepEqual(await request("ping"),{});
 assert.equal((await request("tools/call",{name:"get_canvas",arguments:{}})).isError,true);
 const denied=toolFailure({status:403,message:"denied"},"front");
 assert.equal(denied.next_action,"open_canvas");
 assert.equal(denied.foreground_canvas,"front");
 proc.stdin.end();
});
