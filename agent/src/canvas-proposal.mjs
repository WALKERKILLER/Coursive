import {Type} from 'typebox';

const short=Type.String({minLength:1,maxLength:100});
const card=Type.Object({
  id:short, type:Type.Optional(Type.Union([Type.Literal('markdown'), Type.Literal('widget')])), title:Type.Optional(Type.String({maxLength:240})),
  text:Type.Optional(Type.String({maxLength:8000})), x:Type.Optional(Type.Number()), y:Type.Optional(Type.Number()),
  w:Type.Optional(Type.Number()), h:Type.Optional(Type.Number()),
  widget:Type.Optional(Type.Object({plugin_id:short,object_type:short,schema_version:Type.Integer({minimum:1}),state:Type.Record(Type.String(),Type.Unknown()),fallback:Type.Object({title:short,summary:Type.String({maxLength:1200})})})),
},{additionalProperties:false});

export const PROPOSE_DRAFT={
 name:'propose_draft',description:'将建议交给用户在画布逐项审核。仅可引用本轮读取工具返回的 evidence_id。',
 parameters:Type.Object({title:Type.String({minLength:1,maxLength:220}),operations:Type.Array(Type.Object({
  op_id:short, op:Type.Union(['add','update','move','connect','fork_card','add_widget'].map(k=>Type.Literal(k))),
  card:Type.Optional(card),
  connection:Type.Optional(Type.Object({id:short,from:short,to:short,label:Type.Optional(short)})),
  fork:Type.Optional(Type.Object({source_canvas_id:Type.String({maxLength:520}),source_card_id:short,x:Type.Number(),y:Type.Number()})),
  evidence_ids:Type.Array(short,{maxItems:24}),
 },{additionalProperties:false}),{minItems:1,maxItems:64})},{additionalProperties:false}),
};

export function requestsCanvasDraft(request){
 if(request.task==='propose_draft')return true;
 return /^(?:请|帮我|请帮我|麻烦)?\s*(?:在(?:这张)?画布上)?\s*(?:铺(?:一份|一张)?讲义|整理(?:画布|知识)?结构|生成(?:一张|一组)?活卡片|在画布上生成|把.{1,80}(?:铺到画布|整理成(?:卡片|讲义)))|^(?:please\s+)?(?:lay out|draft|create)\s+(?:a |the |some )?(?:canvas cards?|handout|widget cards?)\b/i.test(request.question.trim());
}

export function hostCanvasDraft(input,{scope,author,revision,checkQuotes}) {
 if(!input||typeof input.title!=='string'||!input.title.trim()||input.title.length>220||
   !Array.isArray(input.operations)||!input.operations.length||input.operations.length>64)throw Error('画布草稿格式无效');
 const used=new Set();
 const operations=input.operations.map(op=>{
   if(!Array.isArray(op.evidence_ids)||op.evidence_ids.some(id=>!scope.evidence.has(id)))throw Error('草稿引用未由本轮阅读签发');
   const ids=new Set(op.evidence_ids);
   for(const id of ids)used.add(id);
   const inspect=value=>{
     if(typeof value==='string'){
       for(const match of value.matchAll(/\[\[\s*e\s*:\s*([^\]\n]+)\]\]/gi)){
         if(!match[1].split(/[,，\s]+/).every(id=>ids.has(id)))throw Error('草稿引用标记无效');
       }
       if(checkQuotes(value,scope).length)throw Error('草稿引文与已读原文不符');
       for(const quoted of value.matchAll(/“([^”]+)”/g)){
         if(ids.size && ![...ids].some(id=>scope.evidence.get(id)?.anchor?.quote?.includes(quoted[1])))throw Error('草稿引文与已读原文不符');
       }
     }else if(value && typeof value==='object')Object.values(value).forEach(inspect);
   };
   inspect([input.title,op.card,op.connection]);
   const clean={op_id:op.op_id,op:op.op,evidence_ids:[...ids]};
   if(op.card){
     const {id,layer,type,title,text,x,y,w,h,widget}=op.card;
     clean.card={id,type,title,text,x,y,w,h,widget};
     if(op.op==='add'||op.op==='add_widget'){
       const kind = op.op==='add_widget' ? 'widget' : 'markdown';
       if(type!==undefined && type!==kind)throw Error('草稿卡片类型与操作不符');
       Object.assign(clean.card,{layer:layer??'main',type:kind,w:w??320,h:h??200});
     }
   }
   if(op.connection){const {id,from,to,label,from_edge,to_edge}=op.connection;clean.connection={id,from,to,label,from_edge,to_edge};}
   if(op.fork){const {source_canvas_id,source_card_id,x,y}=op.fork;clean.fork={source_canvas_id,source_card_id,x,y};}
   return clean;
 });
 if(used.size>24)throw Error('单次画布草稿最多引用 24 处来源');
 return {title:input.title,base_revision:revision,author,evidence:[...used].map(id=>scope.evidence.get(id)),operations};
}
