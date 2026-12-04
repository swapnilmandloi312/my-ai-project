const $=id=>document.getElementById(id);
const allowed=new Set(["overview","workforce","approvals","intelligence","settings"]);
const isCount=v=>Number.isSafeInteger(v)&&v>=0;
const describe=(n,unit)=>isCount(n)?n+" "+unit:"Unavailable";
const showCount=(n)=>isCount(n)?String(n):"Unavailable";
function n(tag,words,cls){const el=document.createElement(tag);if(words!==undefined)el.textContent=words;if(cls)el.className=cls;return el}
function write(id,text){$(id).textContent=text}
function navigate(to,focus=true){
 if(!allowed.has(to))to="overview";
 for(const panel of document.querySelectorAll("[data-founder-panel]"))panel.hidden=panel.dataset.founderPanel!==to;
 for(const button of $("founder-tabs").querySelectorAll("button"))button.setAttribute("aria-current",String(button.dataset.founderTab===to));
 if(focus){const next=$("founder-"+to+"-title");next.focus({preventScroll:true});window.scrollTo(0,0);}
}
export function initFounderShell(){
 for(const button of $("founder-tabs").querySelectorAll("button")){
   button.setAttribute("aria-label",button.querySelector("span").textContent);
   button.onclick=()=>navigate(button.dataset.founderTab);
 }
 for(const button of document.querySelectorAll("[data-founder-jump]"))button.onclick=()=>navigate(button.dataset.founderJump);
 $("sidebar-toggle").onclick=()=>{
   const collapsed=$("workspace").classList.toggle("sidebar-collapsed");
   $("sidebar-toggle").setAttribute("aria-expanded",String(!collapsed));
   $("sidebar-toggle").setAttribute("aria-label",collapsed?"Expand sidebar":"Collapse sidebar");
 };
 const theme=$("theme-toggle");
 const apply=(value)=>{
   if(value!=="light"&&value!=="dark")return;
   document.body.dataset.theme=value;
   theme.setAttribute("aria-label",value==="dark"?"Switch to light theme":"Switch to dark theme");
 };
 try{apply(localStorage.getItem("swapnil-ai-labs:founder-theme"));}catch{}
 theme.onclick=()=>{
   const current=document.body.dataset.theme||(window.matchMedia("(prefers-color-scheme: light)").matches?"light":"dark");
   const next=current==="dark"?"light":"dark";
   apply(next);try{localStorage.setItem("swapnil-ai-labs:founder-theme",next)}catch{}
 };
}
export function founderSession(available){
 document.body.classList.toggle("is-authenticated",available);
 if(!available){
   const dialog=$("founder-approval-dialog");if(dialog.open)dialog.close("cancel");
   navigate("overview",false);
   $("founder-insights").replaceChildren();
   $("founder-activity").replaceChildren();
   $("activity-filter").oninput=null;$("activity-filter").value="";
   $("founder-metrics").replaceChildren(...Array.from({length:4},()=>n("div",undefined,"loading-card")));
   write("founder-headline","Loading company status…");
   write("founder-headline-note","Checking the latest accessible evidence.");
   write("founder-health","Checking");$("founder-health").removeAttribute("data-tone");
   write("founder-focus","Checking pending decisions and blockers.");
   $("nav-approval-count").hidden=true;
   write("founder-refresh","Not refreshed yet");
 }
}
export function renderFounderSummary({overview,queue,snapshot}){
 const standing = overview?.recurring_categories, registered=overview?.registered_categories;
 const reviewed = overview?.verified_categories;
 const liveLedger=overview&&isCount(standing)&&isCount(registered)&&standing<=registered;
 const maybeStopped=queue?.limits?.stopped;
 const queued=overview?.pending_approvals;
 const pendingText=Number.isInteger(queued)&&queued>=0?queued===0?"No requests waiting for approval.":queued+" "+(queued===1?"request needs":"requests need")+" a decision.":"Approval count unavailable.";
 const blockedText=isCount(overview?.blocked_tasks)?overview.blocked_tasks+" "+(overview.blocked_tasks===1?"task is":"tasks are")+" marked blocked.":"Blocked-task count unavailable.";
 const headline=maybeStopped===true?"Execution is paused":maybeStopped===false&&liveLedger?"Production is enabled":"Current execution status unavailable";
 const note=maybeStopped===true?"The emergency stop prevents new execution. Previous verified work stays on record.":liveLedger?standing+" of "+registered+" agents have independently verified recurring work. This does not mean they are all running now.":"A signed-in session does not by itself confirm that the runtime is healthy.";
 write("founder-headline",headline);
 write("founder-headline-note",note);
 write("founder-health",maybeStopped===true?"Stopped":maybeStopped===false&&liveLedger?"Enabled":"Not confirmed");
 $("founder-health").dataset.tone=maybeStopped===true?"critical":maybeStopped===false&&liveLedger?"good":"warning";
 write("founder-focus",pendingText+" "+blockedText);
 $("nav-approval-count").hidden=!(isCount(queued)&&queued>0);
 write("nav-approval-count",isCount(queued)?String(queued):"");
 const spend=isCount(overview?.settled_microusd)?new Intl.NumberFormat("en-US",{style:"currency",currency:"USD",maximumFractionDigits:6}).format(overview.settled_microusd/1e6):"Unavailable";
 const row=[
  ["Recurring agents",liveLedger?standing+" / "+registered:"Unavailable","Independent scheduled evidence"],
  ["Historical evidence",isCount(reviewed)&&isCount(registered)?reviewed+" / "+registered:"Unavailable","Agents with verified production evidence"],
  ["Founder decisions",showCount(queued),"Pending approval requests"],
  ["Provider spend",spend,"Settled provider ledger only"],
  ["Paused profiles",showCount(snapshot?.paused),"A control state, not an evidence score"],
  ["Running jobs",Array.isArray(queue?.jobs)?showCount(queue.jobs.filter(j=>j.state==="running").length):"Unavailable","Visible in recent job history"],
  ["Completed tasks",Array.isArray(snapshot?.tasks)?showCount(snapshot.tasks.filter(t=>t.status==="completed").length):"Unavailable","Visible in the latest task list"],
  ["Blocked tasks",showCount(overview?.blocked_tasks),"Work waiting on a dependency"]
 ];
 $("founder-metrics").replaceChildren(...row.map(([label,value,hint])=>{const el=n("article",undefined,"founder-metric");el.append(n("strong",label),n("p",value,"metric-value"),n("p",hint));
   if(label==="Recurring agents"&&liveLedger&&registered>0){
     const progress=n("progress");progress.max=registered;progress.value=standing;
     progress.setAttribute("aria-label","Agents with independently verified recurring work");
     el.append(progress);
   }
   return el}));
 write("founder-refresh",(overview&&queue?"Updated ":"Partial refresh ")+new Intl.DateTimeFormat(undefined,{hour:"numeric",minute:"2-digit",timeZoneName:"short"}).format(new Date()));
}
export function markFounderRefreshFailed(){
 if($("workspace").hidden)return;
 write("founder-refresh","Refresh failed · showing previous evidence");
 write("founder-health","Last known");
 $("founder-health").dataset.tone="warning";
 write("founder-headline","Showing the last successful refresh");
 write("founder-headline-note","Live status could not be confirmed. Try refreshing the workspace.");
}

const eventLabels=Object.freeze({
  pending:"Evidence requested",queued:"Job queued",batch_approval:"Read-only approval recorded",
  database_scheduled_claim:"Scheduled job started",hosted_evidence_claim:"Hosted evidence job started",
  succeeded:"Job completed",evidence_attempt_failure:"Job attempt failed",
  activation_controller_grant:"Bounded schedule authorized",service_authorization_renewed:"Authorization renewed",
  service_scope_enrolled:"Administrator scope recorded",cancelled:"Job cancelled"
});
export function renderFounderActivity({queue,deliverables,reports}){
 const input=$("activity-filter"), root=$("founder-activity");
 const jobNames=new Map((queue?.jobs??[]).map(row=>[row.id,String(row.category??"").replaceAll("_"," ")]));
 const events=(queue?.events??[]).flatMap(row=>Object.hasOwn(eventLabels,row.event)?[{label:eventLabels[row.event],agent:jobNames.get(row.job_id),at:row.recorded_at,ref:row.job_id,source:"Execution audit"}]:[]);
 const artifacts=(deliverables??[]).map(row=>({label:"Evidence stored",agent:row.category?.replaceAll("_"," "),at:row.stored_at,ref:row.job_id,source:"Deliverable index"}));
 const outcomes=(reports??[]).map(row=>({label:"Operations report",agent:row.category?.replaceAll("_"," "),at:row.completed_at??row.observed_at,ref:row.run_id,source:row.source}));
 const dated=[...events,...artifacts,...outcomes].filter(row=>typeof row.at==="string"&&Number.isFinite(Date.parse(row.at))).sort((a,b)=>Date.parse(b.at)-Date.parse(a.at)).slice(0,50);
 const draw=()=>{
  const q=input.value.trim().toLowerCase();
  const matching=dated.filter(row=>[row.label,row.agent,row.source].join(" ").toLowerCase().includes(q));
  root.replaceChildren(...matching.map(row=>{
    const entry=n("details",undefined,"founder-activity-row");
    const heading=n("summary");heading.append(n("strong",row.label+(row.agent?" · "+row.agent:"")),n("time",new Date(row.at).toLocaleString()));heading.querySelector("time").dateTime=row.at;
    entry.append(heading,n("p","Source: "+(row.source??"Unavailable")));
    if(typeof row.ref==="string")entry.append(n("code",row.ref));
    return entry;
  }));
  if(!matching.length)root.append(n("p",dated.length?"No entries match your search.":"No recent activity is available from the signed-in sources."));
 };
 input.oninput=draw;draw();
}

export function confirmFounderApproval(message,{title="Confirm these requests",label="Confirm approval",requireDialog=false}={}){
 const dialog=$("founder-approval-dialog");
 if(typeof dialog.showModal!=="function")return Promise.resolve(requireDialog?false:window.confirm(message));
 if(dialog.open)return Promise.resolve(false);
 $("founder-confirm-title").textContent=title;
 $("founder-confirm-approval").textContent=label;
 $("founder-confirm-copy").textContent=message;
 dialog.returnValue="cancel";
 return new Promise(resolve=>{
   $("founder-cancel-approval").onclick=()=>dialog.close("cancel");
   $("founder-confirm-approval").onclick=()=>dialog.close("confirmed");
   dialog.addEventListener("close",()=>{
     $("founder-confirm-copy").textContent="";
     resolve(dialog.returnValue==="confirmed");
   },{once:true});
   dialog.showModal();
   $("founder-cancel-approval").focus();
 });
}
