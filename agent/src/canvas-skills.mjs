// Declarative skill packages can stage cards. Running the template executes no
// plugin script and never accepts its output.
import {randomUUID} from 'node:crypto';
import {CanvasToolScope,invalidQuotations} from './canvas-agent.mjs';
import {hostCanvasDraft} from './canvas-proposal.mjs';

const bounded=(s,n)=>typeof s==='string'&&s.trim()&&s.length<=n;
export function validateCanvasTemplate(raw,plugin){
 if(raw?.version!==1||!Array.isArray(raw.cards)||raw.cards.length<1||raw.cards.length>24)throw Error('画布技能模板无效');
 for(const c of raw.cards){
  if(!['explanation','practice','widget','text'].includes(c.type)||!bounded(c.title,160)||!bounded(c.text,4000))throw Error('模板卡片无效');
  if(c.type==='widget'&&(!bounded(c.object_type,80)||!bounded(c.summary,1000)||!c.state||typeof c.state!=='object'||Array.isArray(c.state)||JSON.stringify(c.state).length>16000))throw Error('活卡片需要可读摘要与有效状态');
  if(c.plugin_id&&c.plugin_id!==plugin)throw Error('技能不能替另一个插件创建活卡片');
 }
 return raw;
}
export function availableCanvasSkills(plugins){
 const out=[];
 for(const [plugin,rec] of plugins.loaded){
  const state=plugins.state.plugins[plugin];
  if(!state?.enabled||rec.error||!rec.manifest||!rec.manifest.permissions.every(p=>state.granted.includes(p)))continue;
  for(const skill of rec.skills)if(skill.template)out.push({plugin_id:plugin,skill:skill.name,title:rec.manifest.title,description:skill.description});
 }
 return out;
}
export async function runCanvasSkill(plugins,call,input,{scheduled=false,signal}={}){
 const {plugin_id,skill,canvas_id}=input;
 const enabled=()=>availableCanvasSkills(plugins).some(s=>s.plugin_id===plugin_id&&s.skill===skill);
 if(!enabled())throw Error('画布技能未启用或缺少授权');
 const rec=plugins.loaded.get(plugin_id),definition=rec.skills.find(s=>s.name===skill);
 const base='/api/canvases/'+encodeURIComponent(canvas_id);
 const doc=await call('GET',base+'/document');
 const layer=doc.layers.find(l=>l.visible&&!l.locked);
 if(!layer)throw Error('没有可编辑的画布图层');
 const selection=input.card_id?[input.card_id]:[];
 const context=await call('POST',base+'/context',{revision:doc.revision,objects:selection,selection:{}});
 const scope=new CanvasToolScope(context), source=context.sources.find(s=>s.kind!=='video'&&s.text);
 const author={kind:scheduled?'scheduled':'plugin',id:plugin_id,label:(scheduled?'定时·':'插件·')+rec.manifest.title};
 const trace=state=>call('POST',base+'/trace',{tool:'canvas_skill',run_id:run,author:author.label,state,object_id:source?.anchor.object_id});
 const run=randomUUID();
 await trace('reading');
 try{
  let evidence_ids=[],quote='';
  if(source){
   const read=await scope.execute('read_document_selection',{source_id:source.id},signal);
   const p=JSON.parse(read.content[0].text).passages?.[0];
   if(p){evidence_ids=[p.evidence_id];quote=scope.evidence.get(p.evidence_id).anchor.quote;}
  }
  const fill=s=>s.replaceAll('{{source}}',()=>quote).replaceAll('{{skill}}',()=>definition.body.slice(0,1500));
  const ops=definition.template.cards.map((item,index)=>{
   const id=randomUUID(),text=fill(item.text);
   const card={id,title:item.title,type:item.type,text,layer:layer.id,x:index*352,y:0,w:320,h:220};
   if(item.type==='widget')card.widget={plugin_id,object_type:item.object_type,schema_version:1,state:structuredClone(item.state),fallback:{title:item.title,summary:fill(item.summary)}};
   return {op_id:'card-'+index,op:item.type==='widget'?'add_widget':'add',card,evidence_ids};
  });
  const payload=hostCanvasDraft({title:definition.description||skill,operations:ops},{scope,revision:doc.revision,author,checkQuotes:invalidQuotations});
  signal?.throwIfAborted();
  if(!enabled()||plugins.loaded.get(plugin_id)!==rec)throw Error('画布技能已停用');
  return await call('POST',base+'/drafts',payload);
 }finally{await trace('done').catch(()=>{});}
}
