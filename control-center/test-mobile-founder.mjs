import assert from "node:assert/strict";
import {createServer} from "node:http";
import {readFile} from "node:fs/promises";
import {chromium,devices} from "playwright";

const config={url:"https://example.supabase.co",key:"sb_publishable_fixture",queueEnabled:true};
const allowed=new Set(["cloud.html","cloud.mjs","cloud-core.mjs","commercial.mjs","cloud-config.mjs","queue-ui.mjs","style.css","founder.css","founder-shell.mjs","founder-ceo-staging.mjs","founder-approvals.mjs","founder-workforce.mjs","founder-insights.mjs","founder-inter.woff2"]);
const server=createServer(async(req,res)=>{
  const file=new URL(req.url,"http://localhost").pathname.slice(1);
  if(!allowed.has(file)){res.writeHead(404).end();return}
  const contents=file==="cloud-config.mjs"?"export default "+JSON.stringify(config):
    await readFile(new URL("./"+file,import.meta.url));
  res.writeHead(200,{"Content-Type":file.endsWith(".mjs")?"text/javascript":file.endsWith(".css")?"text/css":file.endsWith(".woff2")?"font/woff2":"text/html"});
  res.end(contents);
});
await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
const browser=await chromium.launch(process.env.CHROMIUM_EXECUTABLE_PATH ? {executablePath:process.env.CHROMIUM_EXECUTABLE_PATH} : {});
try{
  const page=await browser.newPage({...devices["Pixel 7"]});
  const accessToken="fixture."+Buffer.from(JSON.stringify({exp:Math.floor(Date.now()/1000)+1800})).toString("base64url")+".fixture";
  const requests=[];
  const ids=Array.from({length:9},(_,i)=>"00000000-0000-4000-8000-00000000000"+(i+1));
  let pending=ids;
  let approved=[];
  const submitted=[];
  await page.route("https://example.supabase.co/**",async route=>{
    const path=new URL(route.request().url()).pathname;
    requests.push(path);
    if(path.endsWith('sal_submit_evidence_job'))submitted.push(route.request().postDataJSON());
    if(path.endsWith("sal_approve_readonly_evidence_batch")){
      approved=route.request().postDataJSON().p_jobs;
      pending=pending.filter(id=>!approved.includes(id));
    }
    const body={
      "/auth/v1/token":{access_token:accessToken},
      "/rest/v1/rpc/sal_business_overview":{verified_categories:17,recurring_categories:2,scheduled_categories:5,blocked_tasks:3,settled_microusd:0,production_acceptance:[{category:"quality",scheduled_receipts:2,blocked_tasks:1}],registered_categories:40,pending_approvals:3,terminal_failures:0,outreach:{verified_sent_threads:9,snapshot_date:"2026-11-28"},revenue:null},
      "/rest/v1/rpc/sal_workspace_snapshot":{workspace:"Test",role:"founder",tasks:[],reports:[]},
      "/rest/v1/rpc/sal_job_command":{role:"founder",limits:{stopped:true},profiles:[{category:"quality",paused:false}],jobs:[],events:[]},
      "/rest/v1/rpc/sal_pending_evidence_approvals":pending.map(id=>({id,category:"research",delivery_tool:id===ids[0]?"world_bank_indicator":id===ids[1]?"future_evidence":"crossref_doi",scope:"Sample scope"})),
      "/rest/v1/rpc/sal_approve_readonly_evidence_batch":approved,
      "/rest/v1/rpc/sal_submit_evidence_job":"00000000-0000-4000-8000-000000000001",
    }[path]??[];
    await route.fulfill({json:body,headers:{"access-control-allow-origin":"*","access-control-allow-headers":"authorization,apikey,content-type"}});
  });
  page.on("dialog",d=>d.accept());
  await page.goto("http://127.0.0.1:"+server.address().port+"/cloud.html");
  await page.getByLabel("Account email").fill("founder@example.test");
  await page.getByLabel("Account password").fill("fixture-only");
  await page.getByRole("button",{name:"Sign in",exact:true}).tap();
  await page.locator("#founder-metrics").getByText("17 / 40",{exact:true}).waitFor();
  await page.getByText("Business evidence breakdown",{exact:true}).tap();
  await page.getByText(/9 threads verified in Gmail Sent/).waitFor();
  await page.getByText("2 of 40 categories · 5 with a verified scheduled run").waitFor();
  await page.getByText("3 tasks", { exact: true }).waitFor();
  await page.locator("#founder-metrics").getByText("$0.00", { exact: true }).waitFor();
  await page.locator('[data-founder-tab="workforce"]').tap();
  await page.locator("#agent-inventory").getByText("Quality", {exact:true}).waitFor();
  await page.locator('[data-founder-tab="approvals"]').tap();
  await page.getByText("Advanced requests and exact source details",{exact:true}).tap();
  await page.getByLabel("Evidence category").selectOption("research");
  await page.getByLabel("Crossref DOI").fill("10.1093/mind/lix.236.433");
  await page.getByLabel("Crossref DOI").press("Enter");
  await page.getByText(/submitted for separate approval/).waitFor();
  assert.equal(requests.filter(x=>x.endsWith("sal_submit_evidence_job")).length,1);
  assert.equal(requests.filter(x=>x.endsWith("sal_approve_readonly_evidence_batch")).length,0);
  await page.getByText("Review pending read-only jobs",{exact:true}).tap();
  const submit=page.locator("#approve-evidence-batch");
  assert.equal(await submit.isEnabled(),false);
  const rows=page.locator("#batch-jobs").getByRole("checkbox");
  assert.equal(await page.getByRole("checkbox",{name:/Read public World Bank/}).count(),1);
  assert.equal(await page.getByRole("checkbox",{name:/Read-only review \(future_evidence\)/}).count(),1);
  for(let i=0;i<8;i++)await rows.nth(i).check();
  assert.equal(await rows.nth(8).isEnabled(),false);
  await submit.tap();
  await page.getByRole("button",{name:"Confirm approval",exact:true}).tap();
  await page.locator("#batch-status").getByText("8 jobs approved and queued.").waitFor();
  assert.deepEqual(approved,ids.slice(0,8));
  assert.equal(await rows.count(),1);
  assert.equal(await page.getByRole("button",{name:"Sign out"}).isEnabled(),true);
  await page.getByLabel("Acceptance commit SHA").fill("a".repeat(40));
  await page.getByRole("button",{name:"Prepare 14 jobs"}).tap();
  await page.getByText("14 of 14 requests saved or already recorded.").waitFor();
  assert.equal(new Set(submitted.slice(1).map(job=>job.p_category)).size,14);
  assert.equal(submitted.slice(1).filter(job=>job.p_key.endsWith(":production-acceptance")).length,7);
  assert.equal(requests.filter(x=>x.endsWith("sal_approve_readonly_evidence_batch")).length,1);
  assert.equal(submitted.some(job=>job.p_category==="developer_relations"),false);
  await page.waitForFunction(()=>!document.getElementById("signout").disabled);
  const docsRevision="b".repeat(40);
  await page.getByLabel("Evidence category").selectOption("developer_relations");
  const docsInput=page.getByLabel("Full GitHub commit SHA");
  await docsInput.fill(docsRevision);
  await Promise.all([
    page.waitForResponse(response=>response.url().endsWith("sal_submit_evidence_job")&&response.ok()),
    docsInput.press("Enter")
  ]);
  await page.waitForFunction(()=>!document.getElementById("signout").disabled);
  assert.deepEqual(submitted.at(-1), {
    p_slug:"swapnil-ai-labs",
    p_category:"developer_relations",
    p_key:"developer_relations:"+docsRevision,
    p_refs:{source_revision:docsRevision}
  });
  await page.reload();
  await page.getByText("Private session restored.").waitFor();
  assert.equal(requests.filter(x=>x==="/auth/v1/token").length,1);
  await page.getByRole("button",{name:"Sign out"}).tap();
  await page.getByText("Signed out.",{exact:true}).waitFor();
  await page.reload();
  assert.equal(await page.getByRole("button",{name:"Sign in",exact:true}).isEnabled(),true);
  await page.evaluate(()=>{
    sessionStorage.setItem("swapnil-ai-labs:founder-session:https://example.supabase.co",
      JSON.stringify({token:"expired",expiry:1}));
  });
  await page.reload();
  assert.equal(await page.getByRole("button",{name:"Sign in",exact:true}).isEnabled(),true);
  assert.equal(await page.evaluate(()=>sessionStorage.length),0);
  console.log("Mobile Research submission, batch isolation, session restore, expiry and logout passed.");
}finally{
  await browser.close();
  server.close();
}
