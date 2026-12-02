// A resident chat turn can borrow the canvas reader. Only the host can supply
// the session history. Tools and evidence belong to this one frozen selection.
import { stripMarkers } from './canvas-agent.mjs';

function draftIntentFields(binding) {
  if (binding.task !== 'propose_draft') return {};
  return {task: 'propose_draft', ...(binding.context_scope === 'course' && {context_scope: 'course'})};
}

export function residentCanvasBinding(canvas) {
  return {id: canvas.id, selection: canvas.selection, ...draftIntentFields(canvas)};
}

export function canvasChatRequest(binding, question, modelChoice) {
  const id = binding?.id;
  const notebook = typeof id === 'string' && /^nb:[a-f0-9]{32}$/.test(id);
  const lecture = typeof id === 'string' && /^lec:[^/\\\u0000-\u001f]{1,100}$/u.test(id) &&
    !['.', '..'].includes(id.slice(4));
  const selection = binding?.selection;
  if ((!notebook && !lecture) || !Number.isSafeInteger(selection?.revision) ||
      selection.revision < 0 || !Array.isArray(selection.objects)) {
    throw Object.assign(new Error('画布或选区无效'), {status: 400});
  }
  return {
    ...(notebook ? {canvas_id: id} : {lecture_id: id.slice(4)}),
    question, model_choice: modelChoice, selection,
    ...draftIntentFields(binding),
  };
}

export function residentCanvasHistory(messages, canvas, key) {
  const history = [];
  for (let i = messages.length - 1; i >= 0 && history.length < 16; i--) {
    const m = messages[i];
    if (m.role !== 'user' && m.role !== 'assistant') continue;
    if (m.coursiveCanvas && (m.coursiveCanvas.id !== canvas || m.coursiveCanvas.key !== key)) continue;
    if (m.role === 'assistant' && m.stopReason !== 'stop' && m.stopReason !== 'length') continue;
    const content = typeof m.content === 'string' ? m.content :
      m.content.filter(c => c.type === 'text').map(c => c.text).join('');
    const text = stripMarkers(content.replace(/^<context>[\s\S]*?<\/context>\n\n/, '')).trim();
    if (!text) continue;
    history.push({role: m.role, timestamp: m.timestamp,
      ...(m.role === 'assistant' && {model:m.model, provider:m.provider, api:m.api, stopReason:m.stopReason, usage:m.usage}),
      content: [{type:'text', text:text.slice(0, m.role === 'user' ? 4000 : 6000)}]});
  }
  return history.reverse();
}

export async function runResidentCanvasTurn(runner, session, request, signal) {
  const canvas = request.canvas_id ?? 'lec:' + request.lecture_id;
  const timestamp = Date.now();
  const resident = {
    sessionId: session.sessionId,
    history: key => residentCanvasHistory(session.messages, canvas, key),
  };
  const {id} = await runner.start(request, resident);
  const result = await runner.wait(id, signal);
  if (result.state !== 'done') throw new Error(result.error);
  const binding = {id: canvas, key: result.context_key};
  const user = {role: 'user', content: request.question, timestamp,
    coursiveCanvas: {...binding, selection: request.selection, ...draftIntentFields(request)}};
  const reply = {...resident.completion, role: 'assistant',
    content: [{type: 'text', text: result.answer}], stopReason: 'stop', coursiveCanvas: binding,
    coursiveEvidence: result.evidence};
  session.sessionManager.appendMessage(user);
  session.sessionManager.appendMessage(reply);
  session.agent.state.messages = [...session.messages, user, reply];
  return reply;
}
