// Canvas memory is a navigation aid. Only the source-reading tools issue citations.
import {Type} from 'typebox';

const id = Type.String({minLength:1,maxLength:100});
const short = Type.String({minLength:1,maxLength:500});
export const MEMORY_CANVAS_TOOLS = [
  {name:'get_canvas_map', description:'逐层读取本次范围内的画布目标、卡簇或单卡记忆。记忆不签发原文证据。',
    parameters:Type.Object({level:Type.Union(['brief','clusters','card'].map(k=>Type.Literal(k))), card_id:Type.Optional(id), offset:Type.Optional(Type.Integer({minimum:0,maximum:2000}))},{additionalProperties:false})},
  {name:'unified_search',description:'检索本次画布或已授权资料包，结果是导航线索。',
    parameters:Type.Object({query:short},{additionalProperties:false})},
  {name:'update_card_memory',description:'为本轮已读卡片保存简短归纳或待解问题。',
    parameters:Type.Object({card_id:id,summary:Type.Optional(Type.String({maxLength:4000})),open_questions:Type.Optional(Type.Array(short,{maxItems:16}))},{additionalProperties:false})},
];

export async function executeMemoryTool(name, args, {call, canvas, scope, wholeCanvas, course}) {
  const base='/api/canvases/'+encodeURIComponent(canvas);
  const allowed=new Set([...scope.sources.values()].map(s=>s.anchor?.object_id).filter(Boolean));
  if(name==='get_canvas_map'){
    if(!wholeCanvas && args.level!=='card')return {card_ids:[...allowed]};
    if(args.level==='card' && (!args.card_id || !wholeCanvas && !allowed.has(args.card_id)))throw Error('卡片不在本轮所选范围');
    const memory=await call('GET',base+'/memory');
    if(args.level==='brief')return {brief:memory.brief,clusters:memory.clusters.length};
    if(args.level==='clusters'){
      const offset=args.offset??0;
      if(!Number.isInteger(offset)||offset<0||offset>2000)throw Error('画布偏移无效');
      return {clusters:memory.clusters.slice(offset,offset+16).map(c=>({id:c.id,title:c.title,summary:c.summary.slice(0,500),card_ids:c.card_ids.slice(0,24)})),total:memory.clusters.length};
    }
    if(args.level==='card'){
      const excerpt = memory.source_excerpts?.[args.card_id];
      const visible = typeof excerpt === 'string' && (wholeCanvas ||
        [...scope.sources.values()].some(s => s.anchor?.object_id === args.card_id &&
          typeof s.text === 'string' && s.text.includes(excerpt)));
      return {card_id:args.card_id, memory:memory.cards[args.card_id]??null,
        ...(visible ? {source_excerpt:excerpt} : {})};
    }
    throw Error('画布记忆层级无效');
  }
  if(name==='unified_search'){
    if(typeof args.query!=='string'||!args.query.trim()||args.query.length>500)throw Error('检索词无效');
    const hits=await call('GET','/api/unified-search?'+new URLSearchParams({q:args.query,canvas_id:canvas,limit:'40'}));
    return {hits:hits.filter(h=>h.tier===1?(wholeCanvas||allowed.has(h.card_id)):course&&(h.tier===2||h.tier===3)).slice(0,12)};
  }
  if(name==='update_card_memory'){
    if(![...scope.seen].some(id=>scope.sources.get(id)?.anchor?.object_id===args.card_id))throw Error('仅可更新本轮已读取卡片的记忆');
    const patch={};
    if(typeof args.summary==='string' && args.summary.length<=4000)patch.summary=args.summary;
    if(Array.isArray(args.open_questions)&&args.open_questions.length<=16&&args.open_questions.every(q=>typeof q==='string'&&q.length<=500))patch.open_questions=args.open_questions;
    if(!Object.keys(patch).length)throw Error('卡片记忆无效');
    await call('PATCH',base+'/memory/cards/'+encodeURIComponent(args.card_id),patch);
    return {card_id:args.card_id,updated:true};
  }
  throw Error('未知的画布工具');
}
