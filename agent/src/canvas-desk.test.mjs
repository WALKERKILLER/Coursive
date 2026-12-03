import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm,readFile} from 'node:fs/promises';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {CanvasDeskGateway} from './canvas-desk.mjs';
import {activeDeskClient} from './desk-connection.mjs';

test('installed MCP transport pairs to one canvas, reads evidence, proposes and expires on close', async t=>{
 const dir=await mkdtemp(join(tmpdir(),'coursive-desk-')),file=join(dir,'active.json');
 const canvas='nb:'+ 'a'.repeat(32),base='/api/canvases/'+encodeURIComponent(canvas);
 const drafts=[],traces=[];
 const doc={revision:4,layers:[{id:'main',visible:true},{id:'hide',visible:false}],objects:[{id:'visible',layer:'main',type:'markdown'},{id:'hidden',layer:'hide',type:'markdown'}]};
 const gateway=new CanvasDeskGateway(async(method,path,body)=>{
   assert(path.startsWith(base+'/'));
   if(path.endsWith('/document'))return doc;
   if(path.endsWith('/memory'))return {cards:{}};
   if(path.endsWith('/trace')){traces.push(body);return {};}
   if(path.endsWith('/context'))return {sources:[{id:'s',kind:'text',text:'verified sentence.',anchor:{id:'src',kind:'text',object_id:'visible',workspace_id:canvas}}]};
   if(path.endsWith('/drafts')){drafts.push(body);return {draft_id:'review',status:'pending'};}
   assert.fail(path);
 },{file});
 t.after(async()=>{await gateway.close();await rm(dir,{recursive:true,force:true});});
 const grant=await gateway.open(canvas),call=activeDeskClient(file);
 const read=async(name,args)=>JSON.parse((await call(name,args))[0].text);
 const map=await read('canvas_map',{});assert.deepEqual(map.cards.map(c=>c.id),['visible']);
 await assert.rejects(read('source_slice',{card:'hidden',revision:4}));
 const slice=await read('source_slice',{card:'visible',revision:4});
 assert.equal(slice.passages[0].evidence_id,'e1');
 await assert.rejects(read('propose',{title:'Fake',base:map.base,operations:[{op:'add',id:'new',layer:'main',text:'claim[[e:e999]]'}]}));
 await read('propose',{title:'Handout',base:map.base,operations:[{op:'add',id:'new',layer:'main',title:'A',text:'verified sentence.[[e:e1]]'}]});
 assert.equal(drafts.length,1);assert.equal(drafts[0].evidence[0].anchor.object_id,'visible');
 assert.equal(drafts[0].author.kind,'external_mcp');
 assert(traces.some(e=>e.object_id==='visible'&&e.state==='reading'));
 const data=JSON.parse(await readFile(file));
 assert.deepEqual(Object.keys(data).sort(),['pair','url']);
 await gateway.close(grant.session);
 await assert.rejects(read('canvas_map',{}));
});
