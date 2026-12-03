import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';

test('canvas image fetch stops reading an oversized stream before buffering it all',async()=>{
 const server=createServer((_req,res)=>{res.writeHead(200,{'Content-Type':'image/png'});res.write(Buffer.alloc(64));});
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const prior=process.env.COURSIVE_URL;process.env.COURSIVE_URL=`http://127.0.0.1:${server.address().port}`;
 try{
  const {fetchBytes}=await import('./daemon.mjs?bounded-stream-test');
  await assert.rejects(fetchBytes('/image',{maxBytes:32,signal:AbortSignal.timeout(1000)}),/图像超过/);
 }finally{if(prior===undefined)delete process.env.COURSIVE_URL;else process.env.COURSIVE_URL=prior;server.closeAllConnections();await new Promise(r=>server.close(r));}
});

test('host-only routes carry the host key, which child processes do not inherit',async()=>{
 const seen=[];
 const server=createServer((req,res)=>{seen.push([req.method,req.url,req.headers['x-coursive-host-key']??null]);res.writeHead(200,{'Content-Type':'application/json'});res.end('{}');});
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const prior=process.env.COURSIVE_URL;process.env.COURSIVE_URL=`http://127.0.0.1:${server.address().port}`;
 process.env.COURSIVE_HOST_KEY='host-fixture';
 try{
  const {api,commitSessionKind,commitTaskIndex,hostApi}=await import('./daemon.mjs?host-key-test');
  assert.equal(process.env.COURSIVE_HOST_KEY,undefined);
  await api('GET','/api/courses');
  await hostApi('POST','/api/plugins/index/tutor/stage',{version:'0.1.0'});
  await commitSessionKind('s',{kind:'chat'});
  await commitTaskIndex(null,'{}');
  assert.deepEqual(seen,[
   ['GET','/api/courses',null],
   ['POST','/api/plugins/index/tutor/stage','host-fixture'],
   ['PUT','/api/agent/session-metadata/s','host-fixture'],
   ['PUT','/api/agent/task-index','host-fixture'],
  ]);
 }finally{delete process.env.COURSIVE_HOST_KEY;if(prior===undefined)delete process.env.COURSIVE_URL;else process.env.COURSIVE_URL=prior;server.closeAllConnections();await new Promise(r=>server.close(r));}
});
