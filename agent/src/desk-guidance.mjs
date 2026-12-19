export const deskWorkflow = [
 "Read canvas_map first and reuse its base and visible card IDs. Use locate with the current revision.",
 "Search results guide reading. Read the original before citing it and keep source tokens in the issuing session.",
 "In one propose batch add the main card, upsert_term_card or add_quiz_card, then link_anchor. Text uses exact quotes and UTF-16 offsets. Pages start at 1 and quiz items at 0.",
 "Use stage_only for review. After a conflict reread the canvas. Never resend a write with an uncertain result.",
];
export function instructions(scoped){
 return [...deskWorkflow,...(scoped?[]:[
  "Use list_canvases and open_canvas if needed. Wait for authorization via get_action_status.",
  "Read at most eight pages per read_material_pages_batch. Bind an existing course with bind_canvas_course.",
  "Poll request_lecture_transcribe by request_id. An accepted request means queued work. Check jobs for completion.",
 ])].join(" ");
}

// Diagnose the top-level arguments before opening a session. The daemon
// remains authoritative for membership, nested schemas and write policy.
export function validateArguments(schema,args) {
 const object=args && typeof args==="object" && !Array.isArray(args);
 const missing=(schema.required||[]).filter(k=>!object || !Object.hasOwn(args,k));
 const invalid=[];
 if(!object)invalid.push("arguments");
 else for(const [k,v] of Object.entries(args)){
  const prop=Object.hasOwn(schema.properties,k)?schema.properties[k]:null;
  if(!prop){invalid.push(k);continue;}
  const ok=prop.type==="array"?Array.isArray(v):prop.type==="integer"?Number.isSafeInteger(v):
    prop.type==="object"?v!==null && typeof v==="object"&&!Array.isArray(v):!prop.type||typeof v===prop.type;
  if(!ok || (prop.enum && !prop.enum.includes(v)) || ("const" in prop && prop.const!==v) ||
    (Array.isArray(v) && (v.length>prop.maxItems||v.length<prop.minItems)))invalid.push(k);
 }
 if(missing.length||invalid.length)throw Object.assign(Error("请核对工具参数"),{status:400,missing,invalid});
}

export function toolFailure(error,foreground=null){
 const status=error.status??null;
 const auth=status===401||status===403;
 const code=auth?"authorization_required":status===400?"invalid_arguments":status===409?"conflict":"tool_error";
 const next=auth?"open_canvas":status===409?"canvas_map":status===400?"tools/list":null;
 return {status,code,message:error.message,missing_fields:error.missing??[],invalid_fields:error.invalid??[],
  foreground_canvas:foreground,next_action:next,...(error.request_id?{request_id:error.request_id}:{})};
}
