import assert from "node:assert/strict";
import {mkdtemp,rm,writeFile} from "node:fs/promises";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {appDeskClient,appTools} from "./desk-app.mjs";
import {deskTools,literalOrigin} from "./desk-tools.mjs";

test("app and view grants stay private, status polling is read-only", async t=>{
 const dir=await mkdtemp(join(tmpdir(),"coursive-app-test-"));
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const seen=[];
 const srv=createServer((req,res)=>{
  seen.push([req.url,req.headers.authorization]);
  const data=req.url.endsWith("/attach")?{key:"catalog-grant",expires_at:Date.now()/1000+60}:
   req.url.endsWith("/get_action_status")?{state:"accepted",receipt:{base:"base"},binding:{canvas_id:"nb:fixture",key:"view-grant"}}:
   req.url.endsWith("/create_canvas")?{request_id:"r",state:"pending"}:{text:"passage"};
  res.setHeader("content-type","application/json");res.end(JSON.stringify(data));
 });
 await new Promise(r=>srv.listen(0,"127.0.0.1",r));t.after(()=>new Promise(r=>srv.close(r)));
 const url="http://127.0.0.1:"+srv.address().port;
 await writeFile(join(dir,"app-desk.json"),JSON.stringify({url,pair:"pair-only"}));
 const call=appDeskClient(dir);
 const created=await call("create_canvas",{title:"Example"});
 assert.equal(JSON.parse(created[0].text).state,"accepted");
 assert.equal(JSON.parse(created[0].text).binding.key,undefined);
 const returned=await call("get_action_status",{request_id:"r"});
 assert.deepEqual(JSON.parse(returned[0].text).binding,{canvas_id:"nb:fixture",base:"base"});
 await call("read_material_passage",{canvas_id:"nb:fixture",path:"a.md"});
 assert.deepEqual(seen.map(x=>x[1]),["Bearer pair-only","Bearer catalog-grant","Bearer catalog-grant","Bearer catalog-grant","Bearer view-grant"]);
 await call("list_schedule",{});
 assert.deepEqual(seen.at(-1),["/desk/app/tool/list_schedule","Bearer view-grant"]);
 assert.deepEqual(deskTools.map(t=>t.name),["canvas_map","source_slice","locate","propose"]);
 assert.ok(appTools.some(t=>t.name==="get_action_status"));
});

test("discovery requires literal loopback and refuses redirects before sending a grant elsewhere",async t=>{
 for(const address of ["http://localhost:1","http://127.1:1","http://127.0.0.1:1/path","https://127.0.0.1","http://user@127.0.0.1"])
  assert.throws(()=>literalOrigin(address));
 assert.equal(literalOrigin("http://[::1]:123"),"http://[::1]:123");
 let redirected=false;
 const s=createServer((req,res)=>{if(req.url==="/other")redirected=true;res.writeHead(302,{location:"/other"});res.end()});
 await new Promise(r=>s.listen(0,"127.0.0.1",r));t.after(()=>new Promise(r=>s.close(r)));
 const dir=await mkdtemp(join(tmpdir(),"coursive-redirect-"));t.after(()=>rm(dir,{recursive:true,force:true}));
 await writeFile(join(dir,"app-desk.json"),JSON.stringify({url:"http://127.0.0.1:"+s.address().port,pair:"fixture"}));
 await assert.rejects(appDeskClient(dir)("list_courses",{}));assert.equal(redirected,false);
});

test("external preparation stages work and never exposes an owner consent action",async()=>{
 const call=appDeskClient();
 for (const name of ["consent","accept","upload"]) await assert.rejects(call(name,{}),/未知/);
 const schema=appTools.find(t=>t.name==="request_material_prepare").inputSchema;
 assert.deepEqual(schema.properties.action.enum,["asr_clip","asr_full","mineru"]);
 assert.equal(schema.additionalProperties,false);
 assert.equal(schema.properties.challenge,undefined);
});
