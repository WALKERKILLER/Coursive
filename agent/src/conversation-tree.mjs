// A displayed turn spans a user entry and all following tool and assistant
// entries up to the next question. The SDK remains the sole log writer.
export function conversationTree(manager) {
 const nearest=new Map(), turns=new Map(), groups=new Map(), runs=new Set();
 const current=manager.getBranch();
 const selected=new Set(current.map(e=>e.id));
 for (const entry of manager.getEntries()) {
  let owner=nearest.get(entry.parentId) ?? null;
  if (entry.type==="custom" && entry.customType==="coursive.run") runs.add(entry.data.runId);
  if (entry.type==="message" && entry.message.role==="user") {
   const siblings=groups.get(owner)??[];
   groups.set(owner,siblings);
   const turn={id:entry.id,parentId:owner,leaf:entry.id,siblings};
   siblings.push(turn);
   turns.set(entry.id,turn);
   owner=entry.id;
  }
  if(owner) turns.get(owner).leaf=entry.id;
  nearest.set(entry.id,owner);
 }
 // Propagate the most recently visited descendant, including switch markers.
 const last=new Map();
 const entries=manager.getEntries();
 for(let i=entries.length-1;i>=0;i--){
  const e=entries[i], leaf=last.get(e.id)??e.id;
  if(!last.has(e.parentId))last.set(e.parentId,leaf);
 }
 const path=[];
 for(const turn of turns.values()){
  if(!selected.has(turn.id))continue;
  const versions=turn.siblings.map(s=>last.get(s.id)??s.id);
  path.push({id:turn.id,parentId:turn.parentId,versions,version:turn.siblings.indexOf(turn)});
 }
 return {path,activeLeafId:manager.getLeafId(),runs};
}

const conflict=()=>Object.assign(new Error("会话已变化，请刷新后重试"),{status:409});

export async function selectBranch(session,leaf,expected) {
 const manager=session.sessionManager;
 const tree=conversationTree(manager);
 if(!leaf||expected!==tree.activeLeafId||!tree.path.some(t=>t.versions.includes(leaf)))throw conflict();
 // A last user entry has no response yet. A custom marker allows the SDK to
 // visit that exact entry without interpreting it as an edit request.
 const target=manager.getEntry(leaf);
 if(target?.message?.role==="user") throw conflict();
 if((await session.navigateTree(leaf)).cancelled)throw conflict();
 manager.appendCustomEntry("coursive.leaf",{activeLeafId:leaf});
}

export async function beginTurn(session,{fork,runId,expected}) {
 const manager=session.sessionManager;
 const tree=conversationTree(manager);
 if(runId && (!/^[a-zA-Z0-9_-]{1,96}$/.test(runId)||tree.runs.has(runId)))throw conflict();
 if(fork) {
  if(!runId||expected!==tree.activeLeafId||!tree.path.some(t=>t.id===fork))throw conflict();
  if((await session.navigateTree(fork)).cancelled)throw conflict();
 }
 if(runId)manager.appendCustomEntry("coursive.run",{runId,fork});
}
