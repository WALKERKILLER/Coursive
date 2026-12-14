import test from "node:test";
import assert from "node:assert/strict";
import {SessionManager} from "@earendil-works/pi-coding-agent";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {conversationTree,beginTurn,selectBranch} from "./conversation-tree.mjs";

test("selecting an earlier version restores its descendants across log reload",async t=>{
 const dir=await mkdtemp(join(tmpdir(),"tree-"));
 t.after(()=>rm(dir,{recursive:true,force:true}));
 const m=SessionManager.create(dir,dir);
 const ask=text=>m.appendMessage({role:"user",content:text,timestamp:1});
 const answer=text=>m.appendMessage({role:"assistant",content:[{type:"text",text}],stopReason:"stop",timestamp:2});
 const first=ask("one");answer("A");ask("two");answer("B");
 const session={sessionManager:m,async navigateTree(id){
  const e=m.getEntry(id);
  const dest=e.message?.role==="user"?e.parentId:id;
  if(dest)m.branch(dest);else m.resetLeaf();
  return {cancelled:false};
 }};
 const replay={fork:first,expected:m.getLeafId(),runId:"r1"};
 await beginTurn(session,replay);
 ask("one");answer("C");
 const history=()=>m.buildSessionContext().messages.map(x=>typeof x.content==="string"?x.content:x.content[0].text);
 assert.deepEqual(history(),["one","C"]);
 await assert.rejects(beginTurn(session,{runId:"r1"}),{status:409});
 const tree=conversationTree(m);
 assert.equal(tree.path[0].version,1);
 await selectBranch(session,tree.path[0].versions[0],tree.activeLeafId);
 assert.deepEqual(history(),["one","A","two","B"]);
 const reopened=SessionManager.open(m.getSessionFile(),dir,dir);
 assert.equal(conversationTree(reopened).path.length,2);
 const back=conversationTree(m);
 await selectBranch(session,back.path[0].versions[1],back.activeLeafId);
 assert.deepEqual(history(),["one","C"]);
 await assert.rejects(selectBranch(session,"invalid",back.activeLeafId),{status:409});
});
