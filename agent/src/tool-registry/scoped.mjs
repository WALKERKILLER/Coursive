import {coordinates,locator} from "./locator.mjs";
// The pi model and the external MCP server expose exactly these schemas.
const str = {type:"string"};
const integer = {type:"integer",minimum:0};
const object = (properties,required=[]) => ({type:"object",properties,required,additionalProperties:false});
const side = {type:"string",enum:["top","right","bottom","left"]};
const operation = object({
 op:{type:"string",enum:["add","move","connect","add_material_card","add_lecture_card","update","remove","disconnect","add_quiz_card","link_anchor","upsert_term_card"]}, id:str, source:locator,target:locator,relation:{enum:["define","evidence","drill","expand","compare"]},preview:str,scope:str,slug:str, format:{type:"string",enum:["markdown","text"]},sources:{type:"array",items:str,maxItems:16},path:str,lecture_id:str,quiz_id:str,
 width:{type:"number",minimum:240,maximum:1400}, height:{type:"number",minimum:120,maximum:1800},
 x:{type:"number"}, y:{type:"number"}, layer:str, title:str, text:str, from:str, to:str, from_edge:side, to_edge:side,
},["op","id"]);
const {card,...ranges}=coordinates;
const selection={card,revision:integer,...ranges};
export const deskTools = [
 {name:"canvas_map",description:"Read visible anchor_links, card titles, positions, summaries, layers and relationships. Each connection gives the source and destination card IDs and, when set, their local edges. An omitted direction means forward; both and none describe two-way and undirected relationships. The optional color and show_label fields control appearance. Use base for proposals and revision for reading. Paginate with offset.",inputSchema:object({offset:integer,canvas_id:str})},
 {name:"source_slice",description:"Read a visible card at a revision. Text offsets are UTF-16, PDF page numbers start at 1, recording ranges are milliseconds. To inspect the one user-approved selection image, pass image=true.",inputSchema:object({...selection,canvas_id:str,image:{type:"boolean"}})},
 {name:"locate",description:"Move the open canvas to a verified card or source range.",inputSchema:object(selection,["card","revision"])},
 {name:"propose",description:"Apply a reversible batch under the configured trust policy. Use stage_only for a draft. Move: id,x,y. Add: new id,layer,title,text,x,y and optional width,height. Connect: new id,from,to and optional from_edge,to_edge. Use existing visible editable layers. New notes default to Markdown. Pass source_token strings from actual reads as sources. For native media use add_material_card with path, or add_lecture_card with lecture_id; both require id,layer,x,y. Update changes only named fields. Remove detaches a card and its edges. Disconnect removes an edge. add_quiz_card places a native practice card by quiz_id. upsert_term_card uses stable id, scope, slug, title, text and initial layer/x/y. link_anchor follows the cards in the batch with id, source, target, relation and a one-line preview. Quote exact text in UTF-16 ranges.",inputSchema:object({canvas_id:str,task_id:str,request_id:str,stage_only:{type:"boolean"},title:str,base:str,operations:{type:"array",items:operation,minItems:1,maxItems:80}},["title","base","operations"])},
];
