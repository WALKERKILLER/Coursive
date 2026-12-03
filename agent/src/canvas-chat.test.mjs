import assert from 'node:assert/strict';
import test from 'node:test';
import {mkdtemp, readFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {SessionManager} from '@earendil-works/pi-coding-agent';
import {CanvasRunner} from './canvas-agent.mjs';
import {canvasChatRequest, residentCanvasBinding, residentCanvasHistory, runResidentCanvasTurn} from './canvas-chat.mjs';

const fixture = JSON.parse(await readFile(new URL('../../daemon/internal/server/testdata/canvas-library/resident-chat.json', import.meta.url)));
const binding = fixture.request.canvas;
const question = fixture.request.message;
const response = (content, stopReason) => ({role:'assistant', provider:'fixture', model:'reader', api:'fixture', usage:{input:6, output:3, cacheRead:0, cacheWrite:0, totalTokens:9, cost:{total:0}}, timestamp:Date.now(), content, stopReason});
const tool = (name, args) => ({type:'toolCall', id:name, name, arguments:args});
const text = value => ({type:'text', text:value});

test('resident canvas turn persists in the existing Pi session and writes only a pending draft', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'coursive-chat-'));
  t.after(() => rm(dir, {recursive:true, force:true}));
  const manager = SessionManager.create(dir, dir);
  const earlier = {role:'user', content:'Previous conversation', timestamp:1};
  manager.appendMessage(earlier);
  const session = {sessionManager:manager, sessionId:manager.getSessionId(), agent:{state:{messages:[earlier]}},
    get messages() {return this.agent.state.messages;}};
  const writes = [];
  const calls = [];
  const model = {id:'reader', provider:'fixture'};
  const pipeline = {currentModel:async () => model, runtime:{completeSimple:async (_, ctx) => {
    calls.push(ctx.messages.map(m => m.role));
    assert(!ctx.tools.some(t => ['update_card_memory','save_note','create_canvas_card'].includes(t.name)));
    if (calls.length === 1) {
      assert.equal(ctx.messages[0].content[0].text, 'Previous conversation');
      return response([tool('read_document_selection', {source_id:'selection'})], 'toolUse');
    }
    if (calls.length === 2) return response([tool('propose_draft', {title:'Review', operations:[
      {op_id:'a', op:'add', card:{id:'note', text:'“this” [[e:e1]]'}, evidence_ids:['e1']},
    ]})], 'toolUse');
    return response([text('“this” [[e:e1]] [[e:bogus]]')], 'stop');
  }}};
  const base = '/api/canvases/' + encodeURIComponent(binding.id);
  const runner = new CanvasRunner(pipeline, {call: async (method, path, body) => {
    if (path === base + '/context') {
      assert.deepEqual(body, binding.selection);
      return {revision:0, workspace_id:binding.id, object_ids:['source'], sources:[{
        id:'selection', kind:'text', label:'Selected words', text:'this', availability:'text',
        anchor:{object_id:'source', kind:'text', start:7, end:11, quote:'this', fingerprint:'stable'},
      }]};
    }
    if (path === base + '/trace') return {};
    writes.push({method,path,body});
    assert.equal(path, base + '/drafts');
    return {draft_id:'pending', status:'pending', canvas_id:binding.id};
  }});
  const reply = await runResidentCanvasTurn(runner, session, canvasChatRequest(binding,question), new AbortController().signal);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].body.base_revision, 0);
  assert.equal(writes[0].body.evidence[0].anchor.quote, 'this');
  assert.equal(reply.coursiveEvidence[0].anchor.start, 7);
  assert(!reply.content[0].text.includes('bogus'));
  const reopened = SessionManager.open(manager.getSessionFile(),dir,dir);
  assert.equal(reopened.getSessionId(),session.sessionId);
  const history = reopened.buildSessionContext().messages.filter(m=>m.role!=='system');
  assert.deepEqual(history,session.messages);
  assert.deepEqual(history[1].coursiveCanvas.selection,binding.selection);
  assert.equal(residentCanvasHistory(history,'lec:other',reply.coursiveCanvas.key).length,1);
  assert.equal(residentCanvasHistory(history,binding.id,'different-source').length,1);
  assert(!JSON.stringify(residentCanvasHistory(history,binding.id,reply.coursiveCanvas.key)).includes('[[e:'));
});

test('invalid bindings cannot select another route, inject history or send unapproved pixels', () => {
  for (const id of ['lec:../other','lec:..','nb:invalid','other']) {
    assert.throws(() => canvasChatRequest({...binding,id},question), {status:400});
  }
  assert.throws(() => canvasChatRequest({...binding, selection:{revision:-1,objects:[]}},question), {status:400});
  const request = canvasChatRequest({...binding,id:'lec:course-lecture', history:['fake'], allow_images:true, task:'propose_outline'},question);
  assert.equal(request.canvas_id, 'lec:course-lecture');
  assert.equal(request.lecture_id, undefined);
  assert.equal(request.history, undefined);
  assert.equal(request.allow_images, undefined);
  assert.equal(request.task, undefined);
});

test('a canvas start intent can request a pending draft from its mounted materials', () => {
  const start = {...binding, ...fixture.start_intent, pack_ids:['unrelated'], history:['extra']};
  const request = canvasChatRequest(start, question);
  assert.deepEqual(request, {canvas_id:binding.id, selection:binding.selection, question, model_choice:undefined,
    task:'propose_draft', context_scope:'course'});
  assert.deepEqual(residentCanvasBinding({...start, key:'internal'}), {...binding, ...fixture.start_intent});
  const ordinary = canvasChatRequest({...binding, context_scope:'course'}, question);
  assert.equal(ordinary.context_scope, undefined);
  assert.equal(ordinary.task, undefined);
});

test('a cancelled resident turn never appends a late model reply', async () => {
  const runner = new CanvasRunner({currentModel:async()=>({id:'reader'}),
    runtime:{completeSimple:async()=>new Promise(()=>{})}},
    {call:async()=>({revision:0, sources:[], object_ids:[]})});
  const ac = new AbortController();
  const pending = runResidentCanvasTurn(runner, {messages:[]},canvasChatRequest(binding,question),ac.signal);
  ac.abort();
  await assert.rejects(pending,/取消/);
});
