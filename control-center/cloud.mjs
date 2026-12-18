import {commercialRows} from "./commercial.mjs";
import {initFounderShell,founderSession,renderFounderSummary,markFounderRefreshFailed,renderFounderActivity,confirmFounderApproval} from "./founder-shell.mjs?v=founder-ceo-staging-1";
import {renderFounderApprovalRows,updateFounderApprovalSelection,founderApprovalConfirmation,enhanceFounderSettings} from "./founder-approvals.mjs";
import {renderFounderWorkforce} from "./founder-workforce.mjs";
import {founderCeoStaging} from "./founder-ceo-staging.mjs";
import {renderFounderInsights} from "./founder-insights.mjs";
import {cloudClient,evidenceContracts} from "./cloud-core.mjs?v=founder-ceo-brief-1";import config from "./cloud-config.mjs?v=business-evidence-1";import {renderQueue,clearQueue} from "./queue-ui.mjs?v=business-evidence-1";
const $=id=>document.getElementById(id);let client,token="",busy=false,snapshotRole=null;
const sessionKey="swapnil-ai-labs:founder-session:"+config?.url;
let expiryTimer;
function expiryOf(value){
  try{
    const payload=value.split(".")[1].replace(/-/g,"+").replace(/_/g,"/");
    const exp=JSON.parse(atob(payload)).exp;
    return Number.isSafeInteger(exp)?exp*1000:0;
  }catch{return 0}
}
function remember(value,deadline=0){
  token=value;
  clearTimeout(expiryTimer);
  const expiry=Math.min(expiryOf(value),deadline||Date.now()+60*60*1000);
  if(expiry>Date.now()){
    try{sessionStorage.setItem(sessionKey,JSON.stringify({token:value,expiry}));}catch{}
    expiryTimer=setTimeout(()=>{clear();controls();note("Session expired. Sign in to continue.");},expiry-Date.now());
  }
}
function restore(){
  try{
    const saved=JSON.parse(sessionStorage.getItem(sessionKey));
    if(saved?.expiry>Date.now()&&expiryOf(saved.token)>Date.now())remember(saved.token,saved.expiry);
    else sessionStorage.removeItem(sessionKey);
  }catch{}
}
function note(s){$("notice").textContent=s}function clear(){token="";snapshotRole=null;ceoStaging.reset();clearTimeout(expiryTimer);try{sessionStorage.removeItem(sessionKey)}catch{}$("batch-panel").hidden=true;$("batch-panel").open=false;$("evidence-batch").hidden=true;$("batch-jobs").replaceChildren();$("approve-evidence-batch").disabled=true;$("batch-status").textContent="";$("recurring-evidence").hidden=true;$("recurring-evidence").reset();$("recurring-status").textContent="";$("business-overview").replaceChildren();$("business-status").textContent="";$("agent-inventory").replaceChildren();$("inventory-status").textContent="";$("prepare-acceptance").hidden=true;$("prepare-acceptance").reset();$("prepare-status").textContent="";$("engineering-evidence").hidden=true;$("engineering-evidence").reset();$("evidence-category").onchange?.();$("founder-action-status").textContent="";clearQueue();$("workspace").hidden=true;founderSession(false);$("cloud-tasks").replaceChildren();$("cloud-reports").replaceChildren();$("cloud-deliverables").replaceChildren();$("deliverable-status").textContent="";$("cloud-schedules").replaceChildren();$("schedule-status").textContent=""}function controls(){ $("signin").disabled=busy||!!token||!client;$("refresh-cloud").disabled=busy||!token;$("signout").disabled=busy||!token}
function render(s){$("workspace-title").textContent=s.workspace+" · "+s.role;$("counts").textContent=s.profiles+" profiles · "+s.paused+" cloud controls paused · "+s.tasks.length+" tasks";for(const [id,rows,format] of [["cloud-tasks",s.tasks,t=>[t.title,t.priority+" · "+t.status]],["cloud-reports",s.reports,r=>[r.source+" · "+r.status,JSON.stringify(r.summary)]]]){const root=$(id);root.replaceChildren();for(const item of rows){const d=document.createElement("article");d.className="gate";const [a,b]=format(item);const h=document.createElement("strong");h.textContent=a;const p=document.createElement("span");p.textContent=b;d.append(h,p);root.append(d)}}$("workspace").hidden=false;founderSession(true)}
async function renderDeliverables(){
  const root=$("cloud-deliverables");
  root.replaceChildren();
  const session=token;
  try{
    const rows=await client.deliverables(session);
    if(session!==token)return;
    $("deliverable-status").textContent=rows.length ? "" : "No evidence deliverables recorded.";
    for(const row of rows){
      const article=document.createElement("article");
      article.className="gate";
      const title=document.createElement("strong");
      title.textContent=row.category+" · "+row.tool;
      const detail=document.createElement("span");
      detail.textContent=row.stored_at+" · Job "+row.job_id;
      article.append(title,detail);
      root.append(article);
    }
    return rows;
  }catch(e){
    if(session!==token)return;
    $("deliverable-status").textContent="Deliverable index unavailable: "+e.message;
  }
}
async function renderSchedules(){
  const root=$("cloud-schedules");
  const status=$("schedule-status");
  root.replaceChildren();
  const session=token;
  try{
    const rows=await client.schedules(session);
    if(session!==token)return;
    status.textContent=rows.length ? "" : "No delegation schedules recorded.";
    for(const row of rows){
      const article=document.createElement("article");
      article.className="gate";
      const title=document.createElement("strong");
      title.textContent=row.schedule_key+" · "+row.category;
      const parts=[row.enabled ? "Due "+row.next_due+" · Every "+row.interval_hours+"h" : "Disabled"];
      if(row.depends_on_job)parts.push("Dependency "+row.depends_on_job+" ("+(row.dependency_state||"unknown")+")");
      if(row.last_job)parts.push("Latest job "+row.last_job);
      const detail=document.createElement("span");
      detail.textContent=parts.join(" · ");
      article.append(title,detail);
      root.append(article);
    }
    return rows;
  }catch(e){
    if(session!==token)return;
    status.textContent="Schedule index unavailable: "+e.message;
  }
}
async function renderBusiness(role){
  const root=$("business-overview"), status=$("business-status");
  root.replaceChildren();status.textContent="";
  if(!["founder","operator"].includes(role))return;
  const session=token;
  try{
    const overview=await client.businessOverview(session);
    if(session!==token)return;
    const outreach=overview.outreach;
    const metrics=[
      ["Production evidence",overview.verified_categories+" of "+overview.registered_categories+" categories"],
      ["Recurring evidence",Number.isSafeInteger(overview.recurring_categories)
        ? overview.recurring_categories+" of "+overview.registered_categories+" categories · "+overview.scheduled_categories+" with a verified scheduled run"
        : "Recurring evidence unavailable"],
      ["Blocked work",Number.isSafeInteger(overview.blocked_tasks)?overview.blocked_tasks+" tasks":"Task status unavailable"],
      ["Settled provider spend",Number.isSafeInteger(overview.settled_microusd)
        ? new Intl.NumberFormat("en-US",{style:"currency",currency:"USD",maximumFractionDigits:6}).format(overview.settled_microusd/1e6)
        : "Spend ledger unavailable"],
      ["Evidence queue",overview.pending_approvals+" awaiting approval · "+overview.terminal_failures+" terminal failures"],
      ["Outreach",outreach&&Number.isSafeInteger(outreach.verified_sent_threads)
        ? outreach.verified_sent_threads+" threads verified in Gmail Sent · "+outreach.snapshot_date+" · Delivery and conversion unverified"
        : "No verified outreach snapshot available"],

    ];
    const facts=new Map(commercialRows(overview.commercial))
    const panels=[
      ['CEO Office',['Accepted delivery gross profit','Open incidents']],
      ['Revenue Operations',['Qualified opportunities','Discovery calls held','Proposals sent','Win / loss reasons','Open pipeline','Qualified to paid','Active partnerships']],
      ['Delivery Operations',['Signed projects','Accepted outcomes','Successful delivery rate','Time to first value','Delivery capacity','Customer retention','Founder time invested','Founder time saved']],
      ['Finance',['Signed value','Accepted value','Invoices issued','Cash collected','Receivables','Direct labor','Infrastructure','Software','Other direct costs','Delivery cost','Gross margin','Monthly recurring revenue','Acquisition cost per new customer','Revenue concentration']],
      ['Marketing and Media',['Private assets ready','Content inquiries']],
      ['Engineering',[]],['Agent Operations',[]],['Founder Actions',['Founder decisions']]
    ];
    const live=[[],[5],[],[3],[],[2],[0,1,4],[]];
    for(const [index,[heading,keys]] of panels.entries()){
      const panel=document.createElement("details"), summary=document.createElement("summary");
      summary.textContent=heading;
      panel.append(summary);
      panel.open=index===0 || live[index].length>0;
      root.append(panel);
      const rows=keys.map(label=>[label,facts.get(label)==='Actual unknown'?
        'Unknown · no verified source or timestamp':facts.get(label)]);
      for(const i of live[index]){
        const [label,value]=metrics[i];
        rows.push([label,value,'Business overview · fetched '+new Date().toISOString()+' · '+(i===5?'Delivery unverified':'Authenticated snapshot')]);
      }
      for(const [label,value,source] of rows){
      const item=document.createElement("article"), title=document.createElement("strong"), detail=document.createElement("span");
      item.className="gate";title.textContent=label;detail.textContent=value;
      item.append(title,detail);
      if(source){const note=document.createElement("small");note.textContent=source;item.append(note)}
      panel.append(item);
      }
    }
    return overview;
  }catch(e){
    if(session===token)status.textContent="Business overview unavailable: "+e.message;
  }
}
async function refresh(){
  const session=token;
  const snapshot=await client.snapshot(session);
  if(session!==token)return;
  render(snapshot);
  snapshotRole=snapshot.role;ceoStaging.sync();
  $("engineering-evidence").hidden=!(config.queueEnabled===true && snapshot.role==="founder");
  $("recurring-evidence").hidden=$("engineering-evidence").hidden;
  $("prepare-acceptance").hidden=$("engineering-evidence").hidden;
  $("batch-panel").hidden=$("engineering-evidence").hidden;
  $("evidence-batch").hidden=$("batch-panel").hidden;
  $("founder-action-status").textContent=config.queueEnabled!==true?"Job submissions are disabled for this deployment.":snapshot.role!=="founder"?"Evidence requests require founder access.":"";
  const [deliverables,schedules,,overview]=await Promise.all([renderDeliverables(),renderSchedules(),renderPendingEvidence(),renderBusiness(snapshot.role)]);
  if(session!==token)return;
  let queue;
  if(config?.queueEnabled===true){
    try{queue=await renderQueue(client,session,act,()=>session===token);}
    catch(e){if(session===token){clearQueue();note("Workspace loaded, but agent status is unavailable.");}}
  }
  if(session!==token)return;
  renderFounderWorkforce($("agent-inventory"),{profiles:queue?.profiles,acceptance:overview?.production_acceptance,jobs:queue?.jobs,deliverables});
  $("inventory-status").textContent=Array.isArray(queue?.profiles)?queue.profiles.length+" registered profiles.":"Live profile controls are unavailable.";
  renderFounderInsights($("founder-insights"),{snapshot,overview,tasks:snapshot.tasks,reports:snapshot.reports,deliverables,schedules});
  renderFounderSummary({snapshot,queue,overview});
  renderFounderActivity({queue,deliverables,reports:snapshot.reports});
}
function selectedEvidence(){
  return [...$("batch-jobs").querySelectorAll("input:checked")];
}
function updateBatchSelection(){
  updateFounderApprovalSelection($("batch-jobs"),$("approve-evidence-batch"),$("batch-selection-summary"));
}
async function renderPendingEvidence(){
  const root=$("batch-jobs"), status=$("batch-status");
  root.replaceChildren();updateBatchSelection();
  if($("batch-panel").hidden)return;
  const session=token;
  try{
    const rows=await client.pendingEvidence(session);
    if(session!==token)return;
    status.textContent=rows.length?"":"No eligible jobs awaiting approval.";
    renderFounderApprovalRows(root,rows,updateBatchSelection);updateBatchSelection();
  }catch(e){
    if(session===token)status.textContent="Pending approvals unavailable: "+e.message;
  }
}
$("evidence-batch").onsubmit=async e=>{
  e.preventDefault();
  if(busy||!token||e.target!==$("evidence-batch")||$("batch-panel").hidden||!$("batch-panel").open||
    (e.submitter&&e.submitter.id!=="approve-evidence-batch"))return;
  const ids=selectedEvidence().map(input=>input.value);
  if(!ids.length||ids.length>8)return;
  const confirmation=founderApprovalConfirmation($("batch-jobs"));
  const approvalSession=token;
  if(!confirmation||!await confirmFounderApproval(confirmation)||approvalSession!==token)return;
  act(async()=>{
    const session=token;
    await client.approveEvidenceBatch(session,ids);
    if(session!==token)return;
    try{await refresh();}
    catch(error){
      if(error.status===401)throw error;
      $("batch-jobs").replaceChildren();updateBatchSelection();
      $("batch-status").textContent=ids.length+" jobs approved and queued. Refresh the workspace before approving more.";
      markFounderRefreshFailed();return;
    }
    if(session===token)$("batch-status").textContent=ids.length+" jobs approved and queued.";
  }, "batch-status");
};
$("recurring-evidence").onsubmit=e=>{
  e.preventDefault();
  if($("recurring-evidence").hidden)return;
  const policy={key:$("schedule-key").value.trim(),template:$("schedule-template").value.trim(),
    dependency:$("schedule-dependency").value.trim(),interval:Number($("schedule-interval").value),
    occurrences:Number($("schedule-occurrences").value),hours:Number($("schedule-expiry").value)};
  if(!confirm("Authorize up to "+policy.occurrences+" repeats of this approved GitHub job within "+policy.hours+" hours?"))return;
  act(async()=>{const id=await client.authorizeEngineeringSchedule(token,policy);await refresh();
    $("recurring-status").textContent="Bounded approval saved for schedule "+id;});
};
$("revoke-recurring").onclick=()=>{
  if($("recurring-evidence").hidden)return;
  const key=$("schedule-key").value.trim();
  if(!key||!confirm("Revoke future automatic approvals for "+key+"? Already queued jobs require a separate stop."))return;
  act(async()=>{await client.revokeScheduleApproval(token,key);await refresh();$("recurring-status").textContent="Future approvals revoked.";});
};
async function act(fn,status="notice"){
  if(busy)return;
  busy=true;controls();
  try{await fn()}catch(e){
    if(e.status===401)clear();
    else if(status==="notice")markFounderRefreshFailed();
    $(e.status===401?"notice":status).textContent=e.message;
  }finally{busy=false;controls()}
}
$("prepare-acceptance").onsubmit=e=>{
  e.preventDefault();
  if($("prepare-acceptance").hidden)return;
  const revision=$("acceptance-revision").value.trim();
  if(!/^[a-f0-9]{40}$/.test(revision))return;
  const categories=Object.keys(evidenceContracts).filter(category=>!["ceo","engineering","research","developer_relations"].includes(category));
  act(async()=>{
    const session=token, failures=[];
    let prepared=0;
    for(const category of categories){
      if(session!==token)break;
      try{
        await client.submitEvidence(session,category,revision,{acceptance:true});
        prepared++;
      }catch(err){
        if(err.status===401)throw err;
        failures.push(category);
      }
    }
    if(session!==token)return;
    $("prepare-status").textContent=prepared+" of "+categories.length+" requests saved or already recorded."+
      (failures.length?" Could not save: "+failures.join(", ")+".":"");
    await refresh();
  },"prepare-status");
};
$("engineering-evidence").onsubmit=e=>{
  e.preventDefault();
  if(e.target!==$("engineering-evidence")||$("engineering-evidence").hidden||
    (e.submitter&&e.submitter.id!=="request-evidence"))return;
  const category=$("evidence-category").value;
  const revision=$("engineering-revision").value.trim();
  act(async()=>{
    try{
      const id=await client.submitEvidence(token,category,revision);
      $("founder-action-status").textContent="Job "+id+" submitted for separate approval.";
      try{await refresh()}catch(e){note("Job saved; refresh failed: "+e.message)}
      $("founder-action-status").textContent="Job "+id+" submitted for separate approval.";
    }catch(e){
      if(e.status===401){clear();note("Session expired. Sign in to continue.");return}
      $("founder-action-status").textContent="Evidence submission failed: "+e.message;
    }
  });
};
$("evidence-category").onchange=()=>{
  const field=evidenceContracts[$("evidence-category").value];
  $("evidence-input-label").textContent=field==="doi"?"Crossref DOI":"Full GitHub commit SHA";
  $("engineering-revision").hidden=field==="snapshot";
  $("evidence-input-label").hidden=field==="snapshot";
  $("engineering-revision").required=field!=="snapshot";
  $("ceo-brief-hint").hidden=$("evidence-category").value!=="ceo";
  $("engineering-revision").value="";
};
initFounderShell();enhanceFounderSettings();
const ceoStaging=founderCeoStaging({
  panel:$("founder-ceo-staging"),enable:$("enable-ceo-staging"),disable:$("disable-ceo-staging"),status:$("ceo-staging-status"),
  context:()=>({token,busy,role:snapshotRole,queueEnabled:config?.queueEnabled}),
  confirm:(copy,label)=>confirmFounderApproval(copy,{title:label+"?",label,requireDialog:true}),
  mutate:(session,enabled)=>client.setCeoStaging(session,enabled),
  run:fn=>act(fn,"ceo-staging-status"),
});
try{client=cloudClient(config);note("Sign in with your approved application account.")}catch(e){note(e.message)}
$("login").addEventListener("submit",e=>{e.preventDefault();act(async()=>{const password=$("password").value;$("password").value="";remember(await client.signIn($("email").value,password));try{note("Authenticated private snapshot loaded.");await refresh()}catch(err){clear();throw err}})});
$("refresh-cloud").onclick=()=>act(async()=>{note("Private snapshot refreshed.");await refresh()});$("signout").onclick=()=>act(async()=>{try{await client.logout(token);note("Signed out.")}catch{note("Local session cleared; server sign-out could not be confirmed.")}finally{clear()}});restore();controls();
if(token&&client)act(async()=>{await refresh();note("Private session restored.");});
