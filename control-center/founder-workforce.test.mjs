import assert from "node:assert/strict";
import {test} from "node:test";
import {buildWorkforce, filterWorkforce, renderFounderWorkforce, workforceDepartments} from "./founder-workforce.mjs";

test("contains the actual 40-agent roster organized into the six directive teams", () => {
  const rows = buildWorkforce();
  assert.equal(rows.length, 40);
  assert.equal(new Set(rows.map(x => x.category)).size, 40);
  assert.deepEqual(workforceDepartments.map(d => rows.filter(x => x.departmentId === d.id).length), [1,5,12,6,9,7]);
  assert.ok(rows.every(x => x.evidenceStatus === "unknown" && x.paused === null && x.blockedTasks === null));
});

test("does not infer verification from queue success, run claims, or historical evidence", () => {
  const rows = buildWorkforce({
    profiles: [{category:"research",paused:false}],
    acceptance: [
      {category:"research",scheduled_receipts:2,paused:true,blocked_tasks:1,last_verified_at:"2026-12-03T20:22:00Z"},
      {category:"market_research",scheduled_receipts:1},
      {category:"product",scheduled_receipts:0,last_deliverable_at:"2026-12-03T20:00:00+00:00"},
      {category:"privacy",scheduled_receipts:0,last_deliverable_at:null},
      {category:"finance",scheduled_receipts:"2",blocked_tasks:-1},
      {category:"engineering",acceptance:"recurring_verified"},
    ],
    jobs:[{category:"backend",state:"succeeded",id:"never expose"}],
    deliverables:[{category:"devops",body:"never expose"}],
  });
  const byId = new Map(rows.map(x => [x.category,x]));
  assert.equal(byId.get("research").evidenceStatus,"verified");
  assert.equal(byId.get("research").paused,false);
  assert.equal(byId.get("research").verifiedAt,Date.parse("2026-12-03T20:22:00Z"));
  assert.equal(byId.get("market_research").evidenceStatus,"waiting");
  assert.equal(byId.get("product").evidenceStatus,"historical");
  assert.equal(byId.get("privacy").evidenceStatus,"empty");
  for (const id of ["finance","engineering","backend"]) assert.equal(byId.get(id).evidenceStatus,"unknown");
  assert.equal(byId.get("backend").queueState,"Succeeded");
  assert.equal(byId.get("devops").evidenceStatus,"historical");
  assert.doesNotMatch(JSON.stringify(rows),/never expose/);
  assert.deepEqual(filterWorkforce(rows,{department:"research",status:"blocked"}).map(x=>x.category),["research"]);
  assert.deepEqual(filterWorkforce(rows,{search:"  MARKET   RESEARCH  ",status:"waiting"}).map(x=>x.category),["market_research"]);
  assert.equal(filterWorkforce(rows,{department:"executive",status:"verified"}).length,0);
});

class FakeNode {
  constructor(doc,tag) {this.ownerDocument=doc;this.tag=tag;this.children=[];this.listeners={};this.attributes={};this.value="";}
  append(...xs){this.children.push(...xs);}
  replaceChildren(...xs){this.children=xs;}
  addEventListener(event,fn){this.listeners[event]=fn;}
  setAttribute(key,value){this.attributes[key]=value;}
}
function find(root,className) {
  if ((root.className||"").split(" ").includes(className)) return root;
  for (const child of root.children) {
    const result=find(child,className);
    if(result)return result;
  }
}

test("renders safe DOM text and live filters, including a zero-match state", () => {
  const doc = {createElement:tag=>new FakeNode(doc,tag)};
  const root = doc.createElement("div");
  const rows=renderFounderWorkforce(root,{
    profiles:[{category:"research",paused:true,title:"<img onerror=boom>"}],
    jobs:[{category:"research",state:"<img onerror=boom>",result:"private evidence"}],
  });
  assert.doesNotMatch(JSON.stringify(rows),/onerror|private evidence/);
  assert.equal(find(root,"fw-tally").textContent,"40 of 40 agents shown");
  const search=find(root,"fw-search");
  search.value="recruiting";
  search.listeners.input();
  assert.equal(find(root,"fw-tally").textContent,"1 of 40 agents shown");
  assert.equal(find(root,"fw-card-name").textContent,"Recruiting");
  search.value="<b>no real agent</b>";
  search.listeners.input();
  assert.equal(find(root,"fw-tally").textContent,"0 of 40 agents shown");
  assert.match(find(root,"fw-empty").textContent,/No agents/);
});
