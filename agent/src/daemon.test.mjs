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

test('daemon HTTP failures retain their status across JSON, binary and upload adapters', async t => {
  let status = 409;
  let body = '{"error":"revision conflict"}';
  const server = createServer((req, res) => {
    req.resume();
    res.writeHead(status);
    res.end(body);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const prior = process.env.COURSIVE_URL;
  process.env.COURSIVE_URL = `http://127.0.0.1:${server.address().port}`;
  let client;
  try {
    client = await import('./daemon.mjs?status-contract');
  } finally {
    if (prior === undefined) delete process.env.COURSIVE_URL;
    else process.env.COURSIVE_URL = prior;
  }
  const bytes = Buffer.from('fixture');
  const calls = [
    () => client.get('/health'),
    () => client.fetchBytes('/image'),
    () => client.importLocalVideo('pack', 'clip', bytes),
    () => client.importCanvasAsset('canvas', 'asset', bytes),
    () => client.uploadCanvasAttachment('canvas', bytes, {}),
    () => client.importNotebookAsset('book', 'asset', bytes),
    () => client.importCanvasBundle(bytes),
  ];
  for (const call of calls) {
    await assert.rejects(call(), {status, message: 'revision conflict'});
  }
  status = 502;
  for (const raw of ['<html>proxy detail</html>', 'null', '{"error":{}}', 'x'.repeat(128 * 1024)]) {
    body = raw;
    for (const call of calls) {
      await assert.rejects(call(), err => err.status === 502 && /HTTP 502$/.test(err.message));
    }
  }
});
