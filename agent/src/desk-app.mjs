import {setTimeout as delay} from "node:timers/promises";
import {readFile} from "node:fs/promises";
import {homedir} from "node:os";
import {join} from "node:path";
import {deskClient, deskTools, literalOrigin} from "./desk-tools.mjs";
import {activeDeskClient} from "./desk-connection.mjs";

const str={type:"string"}, num={type:"integer",minimum:0};
const strings={type:"array",items:str};
function tool(name,description,properties,required=[]){
 return {name,description,inputSchema:{type:"object",properties,required,additionalProperties:false}};
}
const write={task_id:str,request_id:str};
const rectangle={type:"array",items:{type:"number"},minItems:4,maxItems:4};
const option={type:"object",properties:{text:str,rationale:str},required:["text","rationale"],additionalProperties:false};
const question={type:"object",properties:{id:str,stem:str,options:{type:"array",items:option},answer:num,hint:str,topic:str,source_token:str},required:["stem","options","answer","source_token"],additionalProperties:false};
export const appTools=[
 tool("get_canvas","Read the authorized canvas and base without opening it.",{canvas_id:str,offset:num}),
 tool("list_material_pages","Inspect a local document's page count and a window of page dimensions and titles.",{canvas_id:str,path:str,offset:num,limit:{type:"integer",minimum:1,maximum:16}},["path"]),
 tool("read_material_page","Read one page and its text boxes. Request a PNG when visual details matter.",{canvas_id:str,path:str,page:{type:"integer",minimum:1},include_image:{type:"boolean"}},["path","page"]),
 tool("read_canvas_region","Render one visible-layer card or a rectangle clipped to the target canvas viewport, including handwriting.",{canvas_id:str,card_id:str,region:rectangle}),
 tool("list_annotations","List visible highlights and asides with their anchor state.",{canvas_id:str}),
 tool("create_course","Create a local course.",{...write,title:str,term:str,description:str},["title"]),
 tool("create_lecture","Create a lesson in the specified course.",{...write,course_id:str,title:str,date:str,order:num},["course_id","title"]),
 tool("attach_lecture_materials","Copy explicit local originals to the lesson's materials folder.",{...write,lecture_id:str,paths:{...strings,minItems:1,maxItems:32},kinds:strings},["lecture_id","paths"]),
 tool("list_quizzes","List practice sets and scores in the authorized courses.",{canvas_id:str,course_id:str,lecture_id:str}),
 tool("read_quiz_results","Read a set's scores, actual attempts and mistakes.",{canvas_id:str,quiz_id:str},["quiz_id"]),
 tool("create_quiz","Create a native practice set. Each question needs a source_token issued after reading original material.",{...write,canvas_id:str,course_id:str,lecture_id:str,title:str,difficulty:{enum:["easy","medium","hard"]},questions:{type:"array",items:question}},["title","difficulty","questions"]),
 tool("read_learning_memory","Read scoped study notes and preferences. Memory is never evidence.",{canvas_id:str,course_id:str,card_id:str}),
 tool("note_learning_progress","Update a real card's memory or append an observation to the authorized course or canvas.",{...write,canvas_id:str,course_id:str,card_id:str,summary:str,mastery:{enum:["learning","review","mastered",""]},open_questions:strings,observation:str}),
 tool("undo_action","Undo the task containing this receipt. Full trust accepts known receipts across paired sessions. Returns retained items and the number of unreadable receipts skipped.",{receipt_id:str},["receipt_id"]),
 tool("list_canvases","Discover canvas metadata.",{query:str,course_id:str,offset:num,limit:num}),
 tool("list_courses","List synced courses.",{query:str}),
 tool("list_lectures","List lessons and local recording/transcript readiness.",{course_id:str,query:str},["course_id"]),
 tool("list_schedule","Read schedule entries for courses in the authorized canvas, within an optional inclusive date range.",{canvas_id:str,from:str,to:str}),
 tool("propose_schedule","Add a reversible calendar item under the configured trust policy.",{title:str,due_date:str,due_time:str,kind:{enum:["task","homework","exam","activity","deadline"]},detail:str,course_id:str,lecture_id:str,...write},["title","due_date"]),
 tool("request_lecture_download","Request local video, slides or courseware within the session quota.",{lecture_ids:{type:"array",items:str,minItems:1,maxItems:32},kinds:{type:"array",items:{enum:["video","slides","courseware"]}},...write},["lecture_ids"]),
 tool("request_material_prepare","Request local transcription or separately consented MinerU processing of the bound file.",{canvas_id:str,path:str,action:{enum:["asr_clip","asr_full","mineru"]},range_ms:{type:"array",items:num,minItems:2,maxItems:2},...write},["canvas_id","path","action"]),
 tool("import_materials","Copy up to 32 explicit local study files into the bound canvas folder.",{canvas_id:str,paths:{type:"array",items:str,minItems:1,maxItems:32},target_subdir:str,...write},["paths"]),
 tool("organize_folder","Apply reversible mkdir, move or rename operations in the bound materials tree.",{canvas_id:str,ops:{type:"array",minItems:1,maxItems:32,items:{type:"object",properties:{op:{enum:["mkdir","move","rename"]},path:str,to:str},required:["op","path"],additionalProperties:false}},...write},["ops"]),
 tool("list_folder","Browse the bound canvas materials folder.",{canvas_id:str,path:str,query:str}),
 tool("search_library","Search indexed study material. Read a passage to obtain source evidence.",{query:str,course_id:str,canvas_id:str,kinds:strings,limit:num},["query"]),
 tool("read_transcript","Read a bounded transcript in milliseconds and obtain a source token.",{canvas_id:str,lecture_id:str,from_ms:num,to_ms:num,expected_fingerprint:str},["lecture_id"]),
 tool("read_material_passage","Read UTF-16 text coordinates of a canvas material and obtain a source token.",{canvas_id:str,path:str,offset:num,limit:num,expected_fingerprint:str},["canvas_id","path"]),
 tool("create_canvas","Create a canvas. Pass open_in_app=false to keep the current view.",{title:str,course_id:str,open_in_app:{type:"boolean"},...write},["title"]),
 tool("open_canvas","Open a target under the configured trust policy. Poll get_action_status for its foreground binding.",{canvas_id:str,...write},["canvas_id"]),
 tool("get_action_status","Read the state and receipt of a request from this session.",{request_id:str},["request_id"]),
];

export function appDeskClient(directory=join(process.env.XDG_DATA_HOME||join(homedir(),".local","share"),"coursive")){
 let current,queue=Promise.resolve();
 const legacy=activeDeskClient(join(directory,"active-desk.json"));
 function updateLease(value){
  const expires=Number(value);
  if(current && Number.isSafeInteger(expires) && expires>0)current.expires_at=Math.max(current.expires_at,expires);
 }
 function useBinding(binding){
  current.binding=binding;
  current.submitted=false;
  current.focusPair=undefined;
  updateLease(binding.expires_at);
 }
 async function post(origin,path,key,args,signal){
  const response=await fetch(origin+path,{method:"POST",redirect:"error",signal,
   headers:{Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(args)});
  const result=await response.json();
  if(!response.ok)throw Object.assign(Error(result.error||"本机操作失败"),{status:response.status});
  updateLease(response.headers.get("x-coursive-session-expires"));
  return result;
 }
 async function invoke(name,args,signal){
  const old=deskTools.some(t=>t.name===name);
  if(!old&&!appTools.some(t=>t.name===name))throw Error("未知的本机工具");
  let descriptor;
  try{descriptor=JSON.parse(await readFile(join(directory,"app-desk.json"),"utf8"));}
  catch(e){if(e.code==="ENOENT"&&old&&!current)return legacy(name,args,signal);throw Error("请先启动 Coursive");}
  const origin=literalOrigin(descriptor.url);
  if(typeof descriptor.pair!=="string"||!descriptor.pair)throw Error("缺少本机发现授权");
  async function attachCatalog(){
   const lease=await post(origin,"/desk/app/attach",descriptor.pair,{},signal);
   current={...lease,pair:descriptor.pair,origin};
  }
  if(!current||current.pair!==descriptor.pair||current.origin!==origin||current.expires_at*1000<=Date.now())await attachCatalog();
  async function requestNavigation(){
   const path="/desk/app/tool/"+name;
   try{return await post(origin,path,current.key,args,signal);}
   catch(error){
    if(error.status!==401)throw error;
    await attachCatalog();
    return post(origin,path,current.key,args,signal);
   }
  }
  const targeted=["canvas_map","source_slice","propose","get_canvas","list_annotations","read_canvas_region","list_material_pages","read_material_page","list_quizzes","read_quiz_results","create_quiz","read_learning_memory","note_learning_progress","search_library","read_transcript","read_material_passage","list_folder","import_materials","organize_folder","request_material_prepare","list_schedule"];
  if(current.target_canvas_supported && targeted.includes(name) && !args.image){
   const key=!current.headless_full && current.binding && (!args.canvas_id || args.canvas_id===current.binding.canvas_id) ? current.binding.key : current.key;
   let result;
   try {result=await post(origin,"/desk/app/tool/"+name,key,args,signal);}
   catch(e){
    if(e.status!==401 || key===current.key)throw e;
    current.binding=undefined;
    result=await post(origin,"/desk/app/tool/"+name,current.key,args,signal);
   }
   if(result?.mimeType==="image/png" && typeof result.data==="string"){
    const {data,mimeType,...metadata}=result;
    return [{type:"text",text:JSON.stringify(metadata)},{type:"image",mimeType,data}];
   }
   return [{type:"text",text:JSON.stringify(result)}];
  }
  const workspaceTool=["search_library","read_transcript","read_material_passage","list_folder","import_materials","organize_folder","request_material_prepare","list_schedule"].includes(name);
  if((current.binding || current.trust_policy_supported) && (workspaceTool||old||name==="open_canvas")){
   let focus;
   try{focus=JSON.parse(await readFile(join(directory,"active-desk.json"),"utf8"));}catch(e){if(e.code!=="ENOENT")throw e;}
   if(focus){
    if(literalOrigin(focus.url)!==origin)throw Error("画布与本机连接不匹配");
    if(current.focusPair && current.focusPair!==focus.pair)current.binding=undefined;
    const needsBinding=!current.binding && current.trust_policy_supported && (workspaceTool||old);
    if(needsBinding || (current.binding && current.submitted && name==="canvas_map" && !args.offset)){
     const bind=()=>post(origin,"/desk/app/bind",current.key,{pair:focus.pair},signal);
     try{useBinding(await bind());}
     catch(error){
      if(error.status!==401)throw error;
      await attachCatalog();
      useBinding(await bind());
     }
    }
    current.focusPair=focus.pair;
   }
  }
  if(old){
   if(!current.binding)throw Error("请先在前台确认打开目标画布");
   const result=await deskClient(origin,current.binding.key,updateLease)(name,args,signal);
   if(name==="propose")current.submitted=true;
   return result;
  }
  const sameCanvas=name==="open_canvas" && current.binding?.canvas_id===args.canvas_id;
  const key=workspaceTool||sameCanvas?current.binding?.key:current.key;
  if(!key)throw Error("请先在前台确认打开目标画布");
  let result;
  if(sameCanvas){
   try{result=await post(origin,"/desk/app/tool/open_canvas",key,args,signal);}
   catch(error){
    if(error.status!==401)throw error;
    current.binding=undefined;
    result=await requestNavigation();
   }
  }else if(name==="open_canvas" || name==="create_canvas"){
   result=await requestNavigation();
  }else{
   result=await post(origin,"/desk/app/tool/"+name,key,args,signal);
  }
  if ((name==="open_canvas" || name==="create_canvas") && result.state==="pending") {
   current.binding=undefined;
   for(let i=0;i<10 && result.state==="pending";i++){
    await delay(100,undefined,{signal});
    result=await post(origin,"/desk/app/tool/get_action_status",current.key,{request_id:result.request_id},signal);
   }
  }
  if(result.binding){
   useBinding(result.binding);
   result.binding={canvas_id:result.binding.canvas_id,base:result.receipt?.base};
  }
  return [{type:"text",text:JSON.stringify(result)}];
 }
 return (name,args,signal)=>{
  const pending=queue.then(()=>invoke(name,args,signal)).catch(error=>{
   // Discard a revoked handle. Never replay a failed write automatically.
   if(error.status===401)current=undefined;
   throw error;
  });
  queue=pending.catch(()=>{});return pending;
 };
}
