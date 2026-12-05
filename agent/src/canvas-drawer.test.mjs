import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CanvasRunner } from "./canvas-agent.mjs";
import { drawerRequest } from "./canvas-drawer.mjs";
import { CanvasSignalLearner } from "./canvas-signals.mjs";
import { MemoryStore,canvasMemoryPath,courseMemoryPath } from "./memory.mjs";

const canvas="lec:L", sid="drawer-1";
const turn={id:"t",question:"请用流程图解释。",answer:"保存这条。后面是例子。",state:"done"};
const request={drawer:{canvas_id:canvas,session_id:sid,turn_id:"t",viewport:[0,0,400,500],chips:[]},lecture_id:"L",conversation_id:sid,turn_id:"t",question:"问题",selection:{revision:2,objects:["old"]}};
test("drawer runs send only this turn's chips and lazy evidence, even when an earlier turn had an image",async()=>{
 const calls=[];
 const manifest={canvas_id:canvas,title:"canvas",course_id:"course",cards:[],edges:[],files:["reading.md"],truncated:false};
 const runner=new CanvasRunner({currentModel:async()=>({id:"fixture"}),runtime:{completeSimple:async(_m,input)=>{
  const text=JSON.stringify(input.messages);
  assert.match(text,/reading.md/);assert.match(text,/canvas memory/);
  assert.doesNotMatch(text,/old-secret|old-pixels/);
  assert(input.tools.some(t=>t.name==="search_course_materials"));
  if(!input.messages.some(m=>m.role==="toolResult"))return {role:"assistant",stopReason:"toolUse",usage:{},content:[{type:"toolCall",name:"read_material_passage",id:"read",arguments:{path:"reading.md"}}]};
  assert.match(text,/authorized original/);
  return {role:"assistant",stopReason:"stop",usage:{},content:[{type:"text",text:"资料这样说明。 [[e:e1]]"}]};
 }}},{
  bindSession:async(c,s)=>assert.deepEqual([c,s],[canvas,sid]),
  drawerMemory:async(c,p)=>{assert.deepEqual([c,p],[canvas,"course"]);return "canvas memory";},
  loadImage:async()=>assert.fail("replayed removed pixels"),
  call:async(method,path,body)=>{
   calls.push(path);
   if(path.includes("/manifest?"))return manifest;
   if(path.endsWith("/context")){assert.deepEqual(body.objects,[]);return {revision:2,object_ids:[],sources:[]};}
   if(path.includes("/conversations/"))return {turns:[{...turn,id:"old",question:"old-secret",context_scope:"course",attachments:[{id:"old-pixels"}]},turn]};
   if(path.includes("/folder/passage?"))return {path:"reading.md",offset:0,end:19,text:"authorized original",fingerprint:"fingerprint"};
   assert.fail(path);
  }});
 const started=await runner.start({...request,attachments:[{id:"old-pixels",sha256:"old"}],context_scope:"course"});
 await runner.jobs.get(started.id).done;
 const result=runner.status(started.id);assert.equal(result.state,"done",result.error);
 assert.equal(result.evidence[0].anchor.original_path,"reading.md");
 assert.equal(calls.filter(p=>p.includes("/folder/passage")).length,1);
 assert.throws(()=>drawerRequest({...request,drawer:{...request.drawer,canvas_id:"lec:B"}}));
});
test("canvas signal learning checks real actions, scopes files, bounds writes and survives replay and failure",async t=>{
 const dir=await mkdtemp(join(tmpdir(),"coursive-drawer-memory-"));t.after(()=>rm(dir,{recursive:true,force:true}));
 const store=new MemoryStore(dir);await store.init();
 let enabled=false,fail=false;
 const answer={...turn};
 const call=async(_method,path)=>{
  if(fail)throw new Error("offline");
  if(path.includes("/manifest?"))return {canvas_id:canvas,course_id:"course"};
  if(path.endsWith("/sessions"))return {sessions:[sid]};
  if(path.includes("/conversations/"))return {turns:[answer]};
  if(path.endsWith("/document"))return {objects:[{id:"card",type:"text",document_id:answer.id,text:answer.answer}]};
  if(path.endsWith("/drafts"))return [{id:"p",title:"课程梳理。",decision:{state:"accepted"},operations:[]}];
  assert.fail(path);
 };
 let learner=new CanvasSignalLearner({store,call,enabled:()=>enabled});
 async function deliver(kind,extras={}) {
  const event={kind,canvas_id:canvas,session_id:sid,event_id:"evt",source_id:answer.id,summary:answer.question,...extras};
  const result=learner.submit(event);await learner.work;
  return learner.outcomes.get(canvas+"/"+result.id);
 }
 assert.throws(()=>learner.submit({kind:"chat"}));
 assert.equal(await deliver("answer_pasted",{card_id:"card"}),"disabled");
 enabled=true;
 assert.equal(await deliver("answer_pasted",{card_id:"missing"}),"failed");
 assert.equal(await deliver("answer_pasted",{card_id:"card"}),"saved");
 assert.match((await store.read(canvasMemoryPath(canvas))).content,/保存这条/);
 assert.notEqual(canvasMemoryPath("lec:A"),canvasMemoryPath("nb:A"));
 learner=new CanvasSignalLearner({store,call,enabled:()=>enabled});
 assert.equal(await deliver("answer_pasted",{card_id:"card"}),"duplicate");
 assert.equal(await deliver("proposal_accepted",{source_id:"p"}),"saved");
 assert.match((await store.read(courseMemoryPath("course"))).content,/课程梳理/);
 assert.equal(await deliver("explicit_correction",{scope:"preferences"}),"saved");
 assert.match((await store.read("preferences.md")).content,/流程图/);
 assert.equal(await deliver("explicit_correction",{session_id:"foreign"}),"failed");
 fail=true;
 assert.equal(await deliver("proposal_accepted",{source_id:"other"}),"failed");
 fail=false;
 for(let i=0;i<8;i++){answer.id="extra-"+i;assert.equal(await deliver("answer_pasted",{card_id:"card"}),i===7?"budget":"saved");}
 assert.throws(()=>learner.submit({kind:"explicit_correction",source_id:"t",event_id:"evt",canvas_id:canvas,session_id:sid,summary:"电话 13812345678"}));
});
