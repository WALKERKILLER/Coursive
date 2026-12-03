// Scoped loopback bridge for installed stdio clients. Each attach gets a fresh
// evidence ledger. Neither the pairing file nor the external process holds an owner token.
import {randomBytes,randomUUID} from 'node:crypto';
import {mkdir,readFile,rename,rm,writeFile} from 'node:fs/promises';
import {createServer} from 'node:http';
import {dirname,join} from 'node:path';
import {homedir} from 'node:os';
import {CanvasToolScope,invalidQuotations} from './canvas-agent.mjs';
import {hostCanvasDraft} from './canvas-proposal.mjs';
import {deskTools} from './desk-tools.mjs';
import {readJson} from './http.mjs';

const key=()=>randomBytes(32).toString('hex');
const denied=()=>Object.assign(Error('画布会话已结束或超出授权范围'),{status:403});
const external={kind:'external_mcp',id:'codex',label:'外部·Codex'};

export class ScopedCanvasDesk {
 constructor(call,canvas,{attachment,readImage}={}){
  this.call=call;this.canvas=canvas;this.base='/api/canvases/'+encodeURIComponent(canvas);
  this.attachment=attachment;this.readImage=readImage;this.id=randomUUID();
 }
 async invoke(tool,args){
  if(!deskTools.some(t=>t.name===tool))throw denied();
  const doc=await this.call('GET',this.base+'/document');
  const visible=new Set(doc.layers.filter(l=>l.visible).map(l=>l.id));
  const editable=new Set(doc.layers.filter(l=>l.visible&&!l.locked).map(l=>l.id));
  const cards=doc.objects.filter(c=>visible.has(c.layer));
  const byId=new Map(cards.map(c=>[c.id,c]));
  const trace=state=>this.call('POST',this.base+'/trace',{run_id:this.id,tool,state,author:external.label,object_id:byId.get(args.card)?.id,page:args.page}).catch(()=>{});
  await trace('reading');
  try{
   if(tool==='canvas_map'){
    if(args.offset && this.revision!==doc.revision)throw denied();
    if(this.revision!==doc.revision||!this.scope){
     this.revision=doc.revision;this.token=key();
     this.scope=new CanvasToolScope({revision:doc.revision,object_ids:[...byId.keys()],sources:[]});
    }
    const offset=args.offset??0;if(!Number.isInteger(offset)||offset<0)throw denied();
    const memory=await this.call('GET',this.base+'/memory');
    return {base:this.token,revision:doc.revision,total:cards.length,layers:doc.layers.filter(l=>l.visible),
     cards:cards.slice(offset,offset+40).map(c=>({id:c.id,title:c.title,type:c.type,layer:c.layer,x:c.x,y:c.y,w:c.w,h:c.h,summary:memory.cards[c.id]?.summary?.slice(0,360)??''})),
     connections:(doc.connections??[]).filter(e=>byId.has(e.from)&&byId.has(e.to)).slice(offset,offset+80)};
   }
   if(!this.scope||doc.revision!==this.revision)throw denied();
   if(tool==='propose'){
    if(args.base!==this.token||!Array.isArray(args.operations)||args.operations.length>64)throw denied();
    const ids=new Set(byId.keys());
    for(const op of args.operations)if(op.op==='add'){
     if(ids.has(op.id)||!editable.has(op.layer))throw denied();
     ids.add(op.id);
    }
    const operations=args.operations.map((op,i)=>{
     const refs=[...new Set([...(op.text??'').matchAll(/\[\[e:(e\d+)\]\]/g)].map(m=>m[1]))];
     const common={op_id:'op-'+(i+1),op:op.op,evidence_ids:refs};
     switch(op.op){
      case 'add':return {...common,card:{id:op.id,layer:op.layer,type:'markdown',x:op.x,y:op.y,title:op.title,text:op.text}};
      case 'move':if(!editable.has(byId.get(op.id)?.layer)||byId.get(op.id)?.position_locked||!Number.isFinite(op.x)||!Number.isFinite(op.y))throw denied();return {...common,card:{id:op.id,x:op.x,y:op.y}};
      case 'connect':if(!ids.has(op.from)||!ids.has(op.to))throw denied();return {...common,connection:{id:op.id,from:op.from,to:op.to,from_edge:op.from_edge,to_edge:op.to_edge}};
      default:throw denied();
     }
    });
    const request=hostCanvasDraft({title:args.title,operations},{scope:this.scope,author:external,revision:doc.revision,checkQuotes:invalidQuotations});
    const draft=await this.call('POST',this.base+'/drafts',request);
    this.token=null;this.scope=null;return {draft_id:draft.draft_id,status:draft.status};
   }
   if(args.revision!==undefined && args.revision!==doc.revision)throw denied();
   if(args.image===true){
    if(tool!=='source_slice'||!this.attachment||!this.readImage)throw denied();
    const data=await this.readImage(this.base+'/attachments/'+encodeURIComponent(this.attachment)+'/image');
    return {mimeType:data.mimeType,data:Buffer.from(data.bytes).toString('base64')};
   }
   if(!byId.has(args.card))throw denied();
   const selection={object_id:args.card,start:args.start??0,end:args.end??0,region:args.region??[]};
   const query={revision:doc.revision,objects:[args.card],selection};
   if(args.page)query.object_pages={[args.card]:args.page};
   if(args.from_ms!==undefined||args.to_ms!==undefined)query.video_ranges={[args.card]:[args.from_ms??0,args.to_ms]};
   const context=await this.call('POST',this.base+'/context',query);
   if(tool==='locate'){
    await this.call('POST',this.base+'/trace',{run_id:this.id,tool:'locate_verified',state:'done',author:external.label,object_id:args.card,page:args.page});
    return {object_id:args.card,page:args.page,revision:doc.revision};
   }
   const source=context.sources.find(s=>s.anchor.object_id===args.card);
   if(!source)throw denied();
   // A source ID within one ledger identifies the exact range read.
   source.id=[source.id,source.anchor.page,source.anchor.start,source.anchor.end,source.anchor.time_start_ms].join('-').slice(0,120);
   this.scope.sources.set(source.id,source);
   const result=await this.scope.execute(source.kind==='video'?'get_video_context':'read_document_selection',{source_id:source.id});
   return JSON.parse(result.content[0].text);
  }finally{await trace('done');}
 }
}

export class CanvasDeskGateway{
 constructor(call,{file=join(process.env.XDG_DATA_HOME||join(homedir(),'.local','share'),'coursive','active-desk.json'),readImage}={}){
  this.call=call;this.file=file;this.readImage=readImage;this.tail=Promise.resolve();
 }
 open(canvas,attachment){const p=this.tail.then(()=>this.start(canvas,attachment));this.tail=p.catch(()=>{});return p;}
 async start(canvas,attachment){
  await this.call('GET','/api/canvases/'+encodeURIComponent(canvas)+'/document');
  if(attachment)await this.call('GET','/api/canvases/'+encodeURIComponent(canvas)+'/attachments/'+encodeURIComponent(attachment));
  await this.close();
  const pair=key(),sessions=new Map(),owner=key();
  const server=createServer(async(req,res)=>{
   const json=(status,data)=>{res.writeHead(status,{'content-type':'application/json','cache-control':'no-store'});res.end(JSON.stringify(data));};
   try{
    if(req.method!=='POST'||req.headers.origin)throw denied();
    const token=req.headers.authorization?.replace(/^Bearer /,'');
    if(req.url==='/desk/attach'&&token===pair){
     if(sessions.size>=16)sessions.delete(sessions.keys().next().value);
     const grant=key();sessions.set(grant,new ScopedCanvasDesk(this.call,canvas,{attachment,readImage:this.readImage}));
     return json(200,{key:grant});
    }
    const desk=sessions.get(token),name=req.url.split('/')[3];
    if(!desk||req.url!=='/desk/tool/'+name||!deskTools.some(t=>t.name===name))throw denied();
    const args=await readJson(req,128<<10);
    return json(200,await desk.invoke(name,args));
   }catch(e){json(e.status??400,{error:e.status===403?e.message:'画布操作未完成，请刷新地图重试'});}
  });
  await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
  this.current={owner,pair,server,timer:setTimeout(()=>this.close(owner).catch(()=>{}),30*60*1000)};
  this.current.timer.unref();
  const temp=this.file+'.'+owner+'.tmp';
  try{
   await mkdir(dirname(this.file),{recursive:true,mode:0o700});
   await writeFile(temp,JSON.stringify({url:'http://127.0.0.1:'+server.address().port,pair}),{mode:0o600,flag:'wx'});
   await rename(temp,this.file);
  }catch(e){await rm(temp,{force:true});await this.close(owner);throw e;}
  return {session:owner};
 }
 async close(owner){
  const desk=this.current;if(!desk || owner&&desk.owner!==owner)return;
  this.current=null;clearTimeout(desk.timer);desk.server.close();desk.server.closeAllConnections();
  try{if(JSON.parse(await readFile(this.file,'utf8')).pair===desk.pair)await rm(this.file,{force:true});}catch(e){if(e.code!=='ENOENT')throw e;}
 }
}
