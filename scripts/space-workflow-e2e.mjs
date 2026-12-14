// Local integration fixture. Run against a freshly built daemon with its
// native PDF renderer. Only the model endpoint is simulated.
import assert from "node:assert/strict";
import {spawn} from "node:child_process";
import {randomUUID} from "node:crypto";
import {once} from "node:events";
import {mkdtemp,readFile,mkdir,writeFile,readdir,rm} from "node:fs/promises";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {join,resolve} from "node:path";
import {setTimeout as wait} from "node:timers/promises";
import {fileURLToPath} from "node:url";

const binary=process.argv[2];
if(!binary)throw Error("Pass the daemon executable as the only argument");
const root=await mkdtemp(join(tmpdir(),"space-e2e-"));
const token=randomUUID(),calls=[],children=new Set();
const model=createServer(async(req,res)=>{
 let body="";
 for await(const chunk of req)body+=chunk;
 const input=JSON.parse(body);
 calls.push(input.messages);
 res.writeHead(200,{"Content-Type":"text/event-stream"});
 for(const delta of [{role:"assistant",content:"reading "},{content:"response "+calls.length},{}]){
  res.write("data: "+JSON.stringify({id:"turn-"+calls.length,object:"chat.completion.chunk",model:"demo",created:1,choices:[{index:0,delta,finish_reason:delta.content?null:"stop"}]})+"\n\n");
 }
 res.end("data: [DONE]\n\n");
});
model.listen(0,"127.0.0.1");
await once(model,"listening");

function paper(){
 const objects=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [4 0 R 6 0 R] /Count 2 >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"];
 for(let i=1;i<=2;i++){
  const content="BT /F1 16 Tf 25 120 Td (folio-"+i+") Tj ET\n";
  objects.push("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 240 180] /Resources << /Font << /F1 3 0 R >> >> /Contents "+(3+2*i)+" 0 R >>","<< /Length "+content.length+" >>\nstream\n"+content+"endstream");
 }
 let doc="%PDF-1.4\n";const offsets=[];
 for(const [i,obj] of objects.entries()){offsets.push(String(doc.length).padStart(10,"0"));doc+=(i+1)+" 0 obj\n"+obj+"\nendobj\n";}
 const xref=doc.length;
 return Buffer.from(doc+"xref\n0 8\n0000000000 65535 f \n"+offsets.map(n=>n+" 00000 n \n").join("")+"trailer\n<< /Size 8 /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF\n");
}

async function boot(device,agent){
 const data=join(root,device,"data"),lib=join(root,device,"library");
 await mkdir(join(data,"agent"),{recursive:true});
 const args=["-data",data,"-library",lib];
 if(agent){
  args.push("-node",process.execPath,"-agent",fileURLToPath(new URL("../agent/src/host.mjs",import.meta.url)));
  const settings={"models.json":{providers:{"local-test":{api:"openai-completions",apiKey:"local-only",baseUrl:"http://127.0.0.1:"+model.address().port+"/v1",models:[{id:"demo",name:"demo",input:["text","image"]}]}}},"model-choice.json":{version:1,provider:"local-test",model:"demo",vision:""}};
  for(const [file,value] of Object.entries(settings))await writeFile(join(data,"agent",file),JSON.stringify(value));
 }
 const proc=spawn(resolve(binary),args,{env:{HOME:root,PATH:process.env.PATH,COURSIVE_TOKEN:token,XDG_DATA_HOME:data},stdio:["ignore","pipe","inherit"]});
 children.add(proc);
 const close=async()=>{if(proc.exitCode==null&&proc.signalCode==null){const exit=once(proc,"exit");proc.kill("SIGINT");await exit;}children.delete(proc);};
 const port=await new Promise((ok,fail)=>{
  const timer=setTimeout(()=>fail(Error("daemon startup timeout")),30000);
  let output="";
  proc.stdout.on("data",chunk=>{output+=chunk;const m=/COURSIVE_READY (\{.*\})/.exec(output);if(m){clearTimeout(timer);ok(JSON.parse(m[1]).port);}});
  proc.once("exit",()=>{clearTimeout(timer);fail(Error("daemon stopped"));});
 });
 const request=async(method,path,body,format="json")=>{
  const raw=Buffer.isBuffer(body);
  const r=await fetch("http://127.0.0.1:"+port+path,{method,headers:{authorization:"Bearer "+token,"content-type":raw?"application/octet-stream":"application/json"},body:raw?body:JSON.stringify(body),signal:AbortSignal.timeout(45000)});
  if(!r.ok)throw Error(path+" "+r.status+" "+(await r.text()).slice(0,250));
  if(format==="bytes")return Buffer.from(await r.arrayBuffer());
  if(format==="stream")return (await r.text()).split("\n").filter(l=>l.startsWith("data: ")).map(l=>JSON.parse(l.slice(6)));
  return r.json();
 };
 if(agent)for(let i=0;i<100;i++){if(await request("GET","/agent/health").catch(()=>false))break;await wait(150);}
 const sync=async()=>{
  await request("PUT","/api/sync",{kind:"folder",local_folder:join(root,"exchange")});
  await request("POST","/api/sync/run");
  for(let i=0;i<300;i++){
   const status=await request("GET","/api/sync");
   if(!status.running&&status.last){assert.ok(!status.last.error&&!status.last.partial,JSON.stringify(status.last));return;}
   await wait(100);
  }
  throw Error("sync timeout");
 };
 return {request,close,sync,data,lib};
}

try{
 await mkdir(join(root,"exchange"));
 let a=await boot("first",true);
 const personal="space:personal";
 assert.deepEqual((await a.request("GET","/api/spaces")).map(s=>s.spaceId),[personal]);
 const pdf=paper();
 const ref=await a.request("POST","/api/attachments?name=notes.pdf",pdf);
 assert.equal(ref.source,"chat");
 assert.equal((await a.request("GET","/api/canvases/space%3Apersonal/folder")).items.length,0);
 console.log("✓ empty Personal Space and hidden PDF");
 let sid;
 const ask=async(message,extra={})=>{
  const events=await a.request("POST","/agent/chat",{session_id:sid,message,runId:randomUUID(),...extra},"stream");
  sid=events[0].session_id;
  assert.ok(events.some(e=>e.type==="text"),JSON.stringify(events).slice(-700));
  const done=events.at(-1);assert.equal(done.type,"done");
  return done;
 };
 const first=await ask("explain-this",{files:[ref]});
 assert.match(JSON.stringify(calls[0]),/folio-2/);
 const second=await ask("second-question");
 const fork=await ask("different-question",{files:[ref],fork:first.path[0].id,expected:second.activeLeafId});
 assert.equal(fork.path.length,1);
 assert.equal(fork.path[0].versions.length,2);
 assert.doesNotMatch(JSON.stringify(calls.at(-1)),/second-question/);
 const session="/agent/sessions/"+sid;
 const original=await a.request("POST",session+"/branch",{leaf:fork.path[0].versions[0],expected:fork.activeLeafId});
 assert.equal(original.path.length,2);
 await a.close();
 a=await boot("first",true);
 const restored=await a.request("GET",session);
 assert.equal(restored.path.length,2);
 assert.equal(restored.path[0].files[0].sha256,ref.sha256);
 const logs=join(a.data,"agent","sessions");
 for(const file of await readdir(logs)){
  if(!file.endsWith(".jsonl"))continue;
  const entries=(await readFile(join(logs,file),"utf8")).trim().split("\n").map(l=>JSON.parse(l));
  for(const entry of entries.filter(e=>e.customType==="coursive.run"))assert.doesNotMatch(JSON.stringify(entry),/base64|folio-1|\/Users\/|\/tmp\//);
 }
 console.log("✓ streamed answers, regeneration, original branch and process restart");
 for(const page of [1,2]){
  const v=await a.request("POST","/api/attachments/preview",{ref,page});
  assert.match(v.page.text,new RegExp("folio-"+page));assert.equal(v.page.count,2);assert.ok(v.image.length>100);
 }
 await a.sync();
 const b=await boot("second",false);
 await b.sync();
 assert.deepEqual(await b.request("POST","/api/attachments/file",{ref},"bytes"),pdf);
 assert.match((await b.request("POST","/api/attachments/preview",{ref,page:2})).page.text,/folio-2/);
 await b.close();
 console.log("✓ native PDF pages and folder sync between isolated daemon roots");
 const board=await a.request("POST","/api/canvases",{title:"Study"});
 let saved;
 for(let i=0;i<2;i++){
  await a.request("POST","/api/attachments/place",{ref,target:board.id});
  saved=await a.request("POST","/api/attachments/save",{ref,target:personal});
 }
 await a.request("DELETE",session);
 const doc=await a.request("GET","/api/notebooks/"+board.id.slice(3)+"/canvas");
 assert.equal(doc.objects.length,1);
 assert.deepEqual(await readFile(join(a.lib,doc.objects[0].source)),pdf);
 assert.deepEqual(await a.request("POST","/api/attachments/file",{ref:saved},"bytes"),pdf);
 console.log("✓ duplicate promotion and independent assets after deleting chat");
}finally{
 for(const child of children)if(child.exitCode==null&&child.signalCode==null){const exit=once(child,"exit");child.kill("SIGINT");await exit;}
 model.closeAllConnections();model.close();
 await rm(root,{recursive:true,force:true});
}
