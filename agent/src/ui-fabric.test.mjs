import test from "node:test";
import assert from "node:assert/strict";
import { UI_FABRIC, uiFabricHint, uiFabricPrompt, compactUiBlocks, quotationText, validateFabricNote } from "./ui-fabric.mjs";

test("six base lines, two example limit, plain preference and no task prompt", () => {
  assert.equal(UI_FABRIC.split("\n").length, 6);
  assert.equal(uiFabricHint("什么是概率？"), "");
  assert.equal(uiFabricPrompt("hello"), "\n"+UI_FABRIC);
  assert.equal(uiFabricPrompt("自测", {}, "task"), "");
  assert.doesNotMatch(uiFabricPrompt("绘图", {plainReplies:true}), /expr:/);
  for (const question of ["推导","比较","绘图","调参","闪卡","考考我"]) assert.equal(uiFabricHint(question).split("\n").length, 3);
  assert.equal(uiFabricHint("推导公式并画图").split("\n\n").length,2);
});

test("code fences retain bytes in replay but only teaching prose is evidence", () => {
  const code = "````dart\n```ui:steps\nhidden\n```\n````";
  const md = code+"\n~~~ui:steps\ntitle： 证明\nquote";
  assert.equal(compactUiBlocks(md),code+"\n[已展示交互组件: 证明 (ui:steps)]");
  assert.match(quotationText(md),/quote/);
  assert.doesNotMatch(quotationText(md),/hidden/);
});

test("workspace text bounds and proposal-scoped citations also apply to components",()=>{
  const md="```ui:steps\n1. A | [[e:e1]]\n```";
  validateFabricNote(md,["e1"]);
  assert.throws(()=>validateFabricNote(md,["e2"]));
  assert.throws(()=>validateFabricNote("```ui:actions\n- open_source: e2\n```",["e1"]));
  assert.throws(()=>validateFabricNote("```ui:steps\n1. `[[e:e2]]`\n```",["e1"]));
  assert.throws(()=>validateFabricNote("a".repeat(12001)));
});

import {matchesCanvasPaste} from "./ui-fabric.mjs";
test("receipt checks the entire promoted block and excludes composer actions",()=>{
  const block="```ui:steps\ntitle: Test\n1. abc [[e:e1]]\n```";
  const turn={answer:block+"\n```ui:actions\n- ask: more\n```"};
  const pin="# Test\n\n"+block.replace("[[e:e1]]","");
  assert.ok(matchesCanvasPaste(turn,pin));
  assert.ok(matchesCanvasPaste(turn,pin.slice(8)+"\n"));
  assert.ok(!matchesCanvasPaste(turn,pin+" forged"));
  assert.ok(!matchesCanvasPaste(turn,"abc"));
});
