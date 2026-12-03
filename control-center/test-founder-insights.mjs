import assert from "node:assert/strict";
import test from "node:test";
import { renderFounderInsights, selectFounderInsights } from "./founder-insights.mjs";

const time="2026-12-03T11:22:00.900+00:00";
const snapshot={
  tasks:[{task_id:"portfolio-obs",category:"observability",title:"Check evidence",priority:"P1",status:"completed"},
    {task_id:"memory-1",category:"knowledge_ops",title:"Memory cleanup",priority:"P1",status:"blocked"}],
  reports:[{source:"database_cron",scope:"actual_operations",category:null,status:"success",observed_at:time,summary:{kind:"company_work_planning",new_tasks:2}},
    {source:"database_cron",scope:"actual_operations",category:null,status:"success",observed_at:time,summary:{kind:"company_operating_cycle"}},
    {category:"research",scope:"independent_eval",status:"success",observed_at:time,summary:{holdout:12,adaptive_correct:10,provider_calls:0}}],
};
const overview={blocked_tasks:1,settled_microusd:0,outreach:{snapshot_date:"2026-12-03",verified_sent_threads:8},
  production_acceptance:[{category:"knowledge_ops",acceptance:"historical_deliverable"}]};

test("uses only actual contract fields and labels historical evidence",()=>{
  const [ceo,product,research,business,knowledge]=selectFounderInsights({overview,snapshot,deliverables:[]});
  assert.match(ceo.facts[0].value,/UTC$/);
  assert.equal(ceo.facts[1].value,"2");
  assert.equal(ceo.items[0].title,"Memory cleanup");
  assert.equal(product.facts[1].value,"1");
  assert.match(research.items[0].detail,/10\/12 adaptive decisions correct/);
  assert.match(research.items[0].detail,/not production acceptance/);
  assert.equal(business.facts[0].value,"8 · 2026-12-03");
  assert.equal(business.facts[1].value,"$0.00");
  assert.equal(knowledge.facts[0].value,"Historical evidence only");
});

test("unavailable data is not converted to zero",()=>{
  const [ceo,product,research,business,knowledge]=selectFounderInsights();
  assert.equal(ceo.facts[1].value,"Not available");
  assert.equal(product.facts[0].value,"Not available");
  assert.equal(research.empty,"Research reports unavailable.");
  assert.equal(business.facts[1].value,"Spend ledger unavailable");
  assert.equal(knowledge.facts[0].value,"Acceptance status unavailable");
});

test("does not present arbitrary report text and telemetry values",()=>{
  const research=selectFounderInsights({reports:[
    {category:"research",scope:"independent_eval",summary:{headline:"<img src=x>",holdout:1,adaptive_correct:3,provider_calls:-1}},
  ]})[2];
  assert.doesNotMatch(research.items[0].detail,/<img|3\/1|provider calls/);
});

test("renders accessible named cards via textContent and replaces stale content",()=>{
  class El{
    constructor(tag,doc){this.tag=tag;this.ownerDocument=doc;this.attrs={};this.children=[];}
    append(...a){this.children.push(...a);}
    replaceChildren(...a){this.children=a;}
    setAttribute(name,v){this.attrs[name]=v;}
  }
  const doc={createElement(tag){return new El(tag,doc);}};
  const root=doc.createElement("div");
  root.append(doc.createElement("old"));
  const tasks=[{title:"<img src=x>",category:"product",status:"pending",task_id:"a"}];
  renderFounderInsights(root,{tasks});
  assert.deepEqual(root.children.map(x=>x.id),["insight-ceo","insight-product","insight-research","insight-business","insight-knowledge"]);
  assert.equal(root.children[1].attrs["aria-labelledby"],"insight-product-title");
  assert.equal(root.children[1].children.at(-1).children[0].children[0].textContent,"<img src=x>");
  assert.equal(root.children[1].children.at(-1).children[0].children[0].tag,"strong");
});
