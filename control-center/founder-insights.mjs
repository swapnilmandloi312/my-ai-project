// Read-only view over the existing authenticated workspace/business contracts.
const integer = value => Number.isSafeInteger(value) && value >= 0;
const rows = value => Array.isArray(value) ? value.filter(row => row && typeof row === "object") : null;
const label = value => typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, 150) : "";
const count = value => integer(value) ? String(value) : "Not available";
const times = new Intl.DateTimeFormat("en-GB", {dateStyle:"medium",timeStyle:"short",timeZone:"UTC"});
const stamp = value => typeof value === "string" && /^\d{4}-\d{2}-\d{2}T/.test(value) ? Date.parse(value) : NaN;
const utc = value => Number.isFinite(stamp(value)) ? times.format(stamp(value))+" UTC" : "";
const pair = (name, value) => ({name,value});
const states = {pending:"To do",in_progress:"In progress",blocked:"Blocked",completed:"Completed",partial:"Partial",success:"Recorded",failed:"Failed",cancelled:"Cancelled"};
const statusLabel=value=>Object.hasOwn(states,value)?states[value]:null;
const taskText = task => [statusLabel(task.status) ?? "Status not available", /^P[0-4]$/.test(task.priority) ? task.priority : null].filter(Boolean).join(" · ");
const recordText = row => utc(row.observed_at) || utc(row.completed_at) || "Timestamp not available";
const newest = (list, key) => [...list].sort((a,b)=>(stamp(b[key])||0)-(stamp(a[key])||0));
const reportOf = (reports, kind) => newest(reports ?? [], "observed_at").find(r => r.summary?.kind === kind);
const shortWindow = list => list?.slice(0,4) ?? [];
const taskRows = list => shortWindow(list).map(t=>({title:label(t.title) || "Untitled task",detail:taskText(t)}));
const acceptance = {recurring_verified:"Recurring checks verified",first_schedule_verified:"First scheduled check verified",
  historical_deliverable:"Historical evidence only",awaiting_evidence:"Awaiting evidence"};
const researchCategory = {research:"Research report",market_research:"Market research report",
  competitive_intelligence:"Competitive intelligence report",model_eval:"Model evaluation report"};

function researchDetails(report) {
  const s=report.summary ?? {};
  const bits=[];
  if (integer(s.holdout)) bits.push(s.holdout+" held-out cases");
  if (integer(s.adaptive_correct) && integer(s.holdout) && s.holdout>0 && s.adaptive_correct<=s.holdout)
    bits.push(s.adaptive_correct+"/"+s.holdout+" adaptive decisions correct");
  if (integer(s.provider_calls)) bits.push(s.provider_calls+" provider calls");
  const scope=report.scope==="independent_eval" ? "Independent evaluation, not production acceptance" :
    report.scope==="actual_operations" ? "Operations report" : "Recorded report; scope not classified";
  return [scope,statusLabel(report.status),...bits,recordText(report)].filter(Boolean).join(" · ");
}

function dollars(amount) {
  return integer(amount) ? new Intl.NumberFormat("en-US",{style:"currency",currency:"USD",maximumFractionDigits:6}).format(amount/1e6) : "Spend ledger unavailable";
}

export function selectFounderInsights(data = {}) {
  const {overview,snapshot}=data;
  const tasks=rows(data.tasks ?? snapshot?.tasks), reports=rows(data.reports ?? snapshot?.reports), deliverables=rows(data.deliverables);
  const schedules=rows(data.schedules);
  const planning=reportOf(reports,"company_work_planning"), operating=reportOf(reports,"company_operating_cycle");
  const blocked=tasks?.filter(t=>t.status==="blocked") ?? [];
  const productTasks=tasks?.filter(t=>t.category==="product" || (typeof t.task_id==="string" && t.task_id.startsWith("portfolio-")));
  const knowledgeTasks=tasks?.filter(t=>t.category==="knowledge_ops");
  const researchReports=newest((reports ?? []).filter(r=>Object.hasOwn(researchCategory,r.category)), "observed_at");
  const knowledgeHistory=newest((deliverables ?? []).filter(d=>d.category==="knowledge_ops"), "stored_at");
  const knowledgeState=rows(overview?.production_acceptance)?.find(r=>r.category==="knowledge_ops");
  const outreach=overview?.outreach;
  const date=typeof outreach?.snapshot_date==="string" && /^\d{4}-\d{2}-\d{2}$/.test(outreach.snapshot_date) ? outreach.snapshot_date:"";
  const over=overview ?? {};
  return [
    {
      id:"ceo",eyebrow:"Executive",title:"CEO & priorities",
      description:"What the planner did and what still needs attention.",
      facts:[
        pair("Last operating cycle", operating ? recordText(operating) : "Not in recent reports"),
        pair("Tasks added in latest planning report",count(planning?.summary?.new_tasks)),
        pair("Blocked workspace tasks", count(integer(over.blocked_tasks)?over.blocked_tasks:(tasks ? blocked.length : undefined))),
        pair("Enabled founder delegation schedules",count(schedules?.filter(s=>s.enabled===true).length)),
      ],
      items:taskRows(blocked),
      empty:tasks ? "No blocked tasks in the workspace snapshot." : "Workspace tasks unavailable.",
    },
    {
      id:"product",eyebrow:"Portfolio",title:"Product delivery",
      description:"Tracked Product and strategic initiative tasks. A completed task is not proof of launch.",
      facts:[
        pair("Tracked tasks", count(productTasks?.length)),
        pair("Completed tasks", count(productTasks?.filter(t=>t.status==="completed").length)),
      ],
      items:taskRows(productTasks),
      empty:tasks?"No product or initiative tasks in this snapshot.":"Product tasks unavailable.",
    },
    {
      id:"research",eyebrow:"Evidence",title:"Research & evaluation",
      description:"Recent research, market intelligence and model-evaluation reports.",
      facts:[],
      items:shortWindow(researchReports).map(r=>({title:researchCategory[r.category],detail:researchDetails(r)})),
      empty:reports?"No research reports in the latest 20 workspace reports.":"Research reports unavailable.",
    },
    {
      id:"business",eyebrow:"Commercial",title:"Business evidence",
      description:"Recorded outreach and provider spend. Sent does not mean delivered or converted.",
      facts:[
        pair("Gmail Sent threads in snapshot",integer(outreach?.verified_sent_threads)?
          count(outreach.verified_sent_threads)+(date?" · "+date:""):"No verified outreach snapshot"),
        pair("Settled provider spend",dollars(over.settled_microusd)),
        pair("Revenue", "No verified revenue source"),
      ],
      items:[],
    },
    {
      id:"knowledge",eyebrow:"Knowledge",title:"Company knowledge",
      description:"Knowledge Operations evidence only. The current dashboard API does not expose a company-memory index.",
      facts:[
        pair("Knowledge Operations evidence",Object.hasOwn(acceptance,knowledgeState?.acceptance)?acceptance[knowledgeState.acceptance]:"Acceptance status unavailable"),
        pair("Last verified scheduled check",utc(knowledgeState?.last_verified_at)||"No timestamp available"),
      ],
      items:shortWindow(knowledgeHistory).map(d=>({title:"Stored Knowledge Operations deliverable",
        detail:utc(d.stored_at)||"Timestamp not available"})).concat(taskRows(knowledgeTasks).slice(0,2)),
      empty:deliverables&&tasks?"No Knowledge Operations items in this snapshot.":"The knowledge task or deliverable index is unavailable.",
    },
  ];
}

export function renderFounderInsights(root,data={}) {
  if (!root?.ownerDocument) return;
  const doc=root.ownerDocument;
  const node=(tag,text,className)=>{
    const el=doc.createElement(tag);
    if (typeof text==="string") el.textContent=text;
    if (className) el.className=className;
    return el;
  };
  const cards=selectFounderInsights(data).map(card=>{
    const el=node("section",null,"founder-insight");
    el.id="insight-"+card.id;el.setAttribute("data-insight-section",card.id);
    const heading=node("h2",card.title);heading.id=el.id+"-title";
    el.setAttribute("aria-labelledby",heading.id);
    el.append(node("p",card.eyebrow,"founder-insight-eyebrow"),heading,
      node("p",card.description,"founder-insight-muted"));
    if(card.facts.length){
      const dl=node("dl",null,"founder-insight-facts");
      for(const fact of card.facts){
        const item=node("div");
        item.append(node("dt",fact.name), node("dd",fact.value));
        dl.append(item);
      }
      el.append(dl);
    }
    if(card.items.length){
      const list=node("ul",null,"founder-insight-list");
      for(const row of card.items){
        const li=node("li");
        li.append(node("strong",row.title),node("span",row.detail,"founder-insight-muted"));list.append(li);
      }
      el.append(list);
    } else if(card.empty) {
      el.append(node("p",card.empty,"founder-insight-muted"));
    }
    return el;
  });
  root.replaceChildren(...cards);
}
