export function literalOrigin(value){
 if(typeof value!=="string"||!/^http:\/\/(?:127\.0\.0\.1|\[::1\])(?::[0-9]+)?\/?$/.test(value))throw Error("无效的本机画布连接");
 return new URL(value).origin;
}
// The pi model and the external MCP server expose exactly these schemas.
const str = {type:"string"};
const integer = {type:"integer",minimum:0};
const object = (properties,required=[]) => ({type:"object",properties,required,additionalProperties:false});
const side = {type:"string",enum:["top","right","bottom","left"]};
const operation = object({
 op:{type:"string",enum:["add","move","connect","add_material_card","add_lecture_card","update","remove","disconnect","add_quiz_card"]}, id:str, format:{type:"string",enum:["markdown","text"]},sources:{type:"array",items:str,maxItems:16},path:str,lecture_id:str,quiz_id:str,
 width:{type:"number",minimum:240,maximum:1400}, height:{type:"number",minimum:120,maximum:1800},
 x:{type:"number"}, y:{type:"number"}, layer:str, title:str, text:str, from:str, to:str, from_edge:side, to_edge:side,
},["op","id"]);
const selection = {card:str,revision:integer,start:integer,end:integer,page:integer,from_ms:integer,to_ms:integer,
 region:{type:"array",items:{type:"number"},minItems:4,maxItems:4}};
export const deskTools = [
 {name:"canvas_map",description:"Read visible card titles, positions, summaries, layers and relationships. Each connection gives the source and destination card IDs and, when set, their local edges. An omitted direction means forward; both and none describe two-way and undirected relationships. The optional color and show_label fields control appearance. Use base for proposals and revision for reading. Paginate with offset.",inputSchema:object({offset:integer,canvas_id:str})},
 {name:"source_slice",description:"Read a visible card at a revision. Text offsets are UTF-16, PDF page numbers start at 1, recording ranges are milliseconds. To inspect the one user-approved selection image, pass image=true.",inputSchema:object({...selection,canvas_id:str,image:{type:"boolean"}})},
 {name:"locate",description:"Move the open canvas to a verified card or source range.",inputSchema:object(selection,["card","revision"])},
 {name:"propose",description:"Apply a reversible batch under the configured trust policy. Use stage_only for a draft. Move: id,x,y. Add: new id,layer,title,text,x,y and optional width,height. Connect: new id,from,to and optional from_edge,to_edge. Use existing visible editable layers. New notes default to Markdown. Pass source_token strings from actual reads as sources. For native media use add_material_card with path, or add_lecture_card with lecture_id; both require id,layer,x,y. Update changes only named fields. Remove detaches a card and its edges. Disconnect removes an edge. add_quiz_card places a native practice card by quiz_id.",inputSchema:object({canvas_id:str,task_id:str,request_id:str,stage_only:{type:"boolean"},title:str,base:str,operations:{type:"array",items:operation,minItems:1,maxItems:80}},["title","base","operations"])},
];
export function deskClient(url, key, onLease) {
 const origin = literalOrigin(String(url));
 if(!key)throw new Error("画布会话未授权");
 return async (name,args,signal) => {
  if(!deskTools.some(t=>t.name===name)) throw new Error("未知的画布操作");
  const res=await fetch(new URL("/desk/tool/"+name,origin),{method:"POST",redirect:"error",headers:{Authorization:"Bearer "+key,"Content-Type":"application/json"},signal,body:JSON.stringify(args)});
  const result=await res.json();
  if(!res.ok)throw Object.assign(new Error(result.error??"画布操作失败"),{status:res.status});
  onLease?.(res.headers.get("x-coursive-session-expires"));
  if(result.mimeType==="image/png" && typeof result.data==="string")return [{type:"image",mimeType:result.mimeType,data:result.data}];
  return [{type:"text",text:JSON.stringify(result)}];
 };
}
