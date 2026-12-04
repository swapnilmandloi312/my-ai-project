import assert from "node:assert/strict";
import {createServer} from "node:http";
import {mkdir, readFile} from "node:fs/promises";
import {createRequire} from "node:module";
import {extname, resolve} from "node:path";

const require = createRequire(import.meta.url);
const {chromium} = require("playwright");
const widths = [320, 360, 390, 430, 768, 1024, 1440];
const output = resolve(process.argv[2] || "founder-browser-artifacts");
const fixture = "https://dashboardfixture.supabase.co";
const config = {url:fixture, key:"sb_publishable_fixture_only", queueEnabled:true};
const at = new Date("2026-12-03T19:22:00Z");
const accessToken = "fixture." + Buffer.from(JSON.stringify({
  exp:Math.floor(at.valueOf()/1000)+1800,
})).toString("base64url") + ".fixture";
const mime = {".mjs":"text/javascript", ".js":"text/javascript", ".css":"text/css", ".html":"text/html", ".svg":"image/svg+xml", ".woff2":"font/woff2"};
const allowed = /^[a-z0-9-]+\.(?:m?js|css|html|svg|woff2)$/;
const uuid = n => "00000000-0000-4000-8000-" + String(n).padStart(12,"0");
const ids = Array.from({length:9},(_,i)=>uuid(i+1));
const recurringNames = ["engineering","quality","architecture","automation","backend","devops","frontend","technical_writing","research","market_research"];
const profileNames = ["ceo","research","engineering","model_eval","security","product","growth","partnership","finance","quality","finance_ops","hr_ops","it_ops","support_ops","architecture","backend","frontend","devops","data_engineering","automation","integration","observability","incident_response","privacy","compliance","technical_writing","developer_relations","content_strategy","video_production","seo","marketing_analytics","lead_research","sales_ops","customer_success","market_research","competitive_intelligence","procurement","legal_ops","recruiting","knowledge_ops"];
const profiles = [...recurringNames,...profileNames.filter(name=>!recurringNames.includes(name))];
const jobs = [{
  id:uuid(101), category:"engineering", state:"succeeded", attempts:1,
  result:{kind:"fixture-only", evidence:"Reviewed public repository evidence"},
}];
const server = createServer(async (req,res)=>{
  const path = new URL(req.url,"http://localhost").pathname.slice(1);
  const file = !path || path === "cloud" ? "cloud.html" : path;
  if (req.method !== "GET" || !allowed.test(file)) { res.writeHead(404).end(); return; }
  try {
    const body = file === "cloud-config.mjs"
      ? "export default " + JSON.stringify(config)
      : await readFile(new URL("./"+file,import.meta.url));
    res.writeHead(200,{"content-type":mime[extname(file)],"cache-control":"no-store"});
    res.end(body);
  } catch {
    res.writeHead(404).end();
  }
});
const listening = new Promise((resolve,reject)=>{
  server.once("error",reject);
  server.listen(0,"127.0.0.1",resolve);
});
let browser;

async function withFixture(width, role, run) {
  const origin = "http://127.0.0.1:"+server.address().port;
  const context = await browser.newContext({
    viewport:{width,height:width<768?900:1000},
    deviceScaleFactor:1, isMobile:width<768, hasTouch:width<768,
    locale:"en-US", timezoneId:"UTC", reducedMotion:"reduce",
    colorScheme:"light", serviceWorkers:"block",
  });
  const requests = [], networkErrors = [], pageErrors = [], dialogs = [];
  let pending = [...ids], approveOnConfirm = false;
  const respond = (route, json, status=200) => route.fulfill({status,json,headers:{
    "access-control-allow-origin":origin, "access-control-allow-headers":"authorization,apikey,content-type",
    "access-control-allow-methods":"POST,OPTIONS",
  }});
  try {
    // Every browser request must be local or go to an intercepted, nonexistent fixture endpoint.
    await context.route("**/*", async route=>{
      const request = route.request();
      const url = new URL(request.url());
      if (url.origin === origin) {
        if (request.method() !== "GET") {
          networkErrors.push("Unexpected local method "+request.method());
          return route.abort();
        }
        return route.continue();
      }
      if (url.origin !== fixture) {
        networkErrors.push("Blocked unexpected origin "+url.origin);
        return route.abort();
      }
      if (request.method()==="OPTIONS") return respond(route,{});
      const path = url.pathname;
      requests.push({path,body:request.postDataJSON()});
      if (request.method()!=="POST" || request.headers().apikey!==config.key ||
          (path!=="/auth/v1/token" && request.headers().authorization!=="Bearer "+accessToken)) {
        networkErrors.push("Fixture authentication contract mismatch "+path);
        return respond(route,{},401);
      }
      const body = requests.at(-1).body;
      switch (path.split("/").at(-1)) {
        case "token":
          if (url.searchParams.get("grant_type")!=="password" ||
              body.email!=="fixture@example.test" || body.password!=="fixture-only") {
            networkErrors.push("Unexpected fixture sign-in request");
            return respond(route,{},401);
          }
          return respond(route,{access_token:accessToken});
        case "logout":
          return respond(route,{});
        case "sal_workspace_snapshot":
          return respond(route,{workspace:"Founder preview fixture",role,profiles:40,paused:30,
            tasks:[{id:"blocked-fixture",title:"Review fixture evidence source",priority:"P1",status:"blocked"}],
            reports:[{source:"dashboard fixture",status:"success",summary:{fixture_only:true,value:40}}]});
        case "sal_business_overview":
          return respond(route,{verified_categories:22, registered_categories:40,
            recurring_categories:10, scheduled_categories:10, blocked_tasks:1,
            pending_approvals:pending.length, terminal_failures:0, settled_microusd:0,
            production_acceptance:profiles.map((category,i)=>({category,scheduled_receipts:i<10?2:0,
              blocked_tasks:category==="customer_success"?1:0})), outreach:null, revenue:null});
        case "sal_job_command":
          if (body.p_action==="snapshot") return respond(route,{role,
            limits:{stopped:true,attempts_used:4,attempt_limit:0},
            profiles:profiles.map((category,i)=>({category,paused:i>=10})),jobs,events:[]});
          networkErrors.push("Unexpected simulated runtime mutation "+body.p_action);
          return respond(route,{},403);
        case "sal_pending_evidence_approvals":
          if (role!=="founder") {networkErrors.push("Non-founder queried pending approvals");return respond(route,{},403);}
          return respond(route,pending.map(id=>({id,category:id===ids[0]?"market_research":"research",
            delivery_tool:id===ids[0]?"world_bank_indicator":id===ids[1]?"future_evidence":"crossref_doi",
            scope:"Fixture-only read-only test scope"})));
        case "sal_approve_readonly_evidence_batch":
          if (role!=="founder" || !Array.isArray(body.p_jobs) || body.p_jobs.length<1 || body.p_jobs.length>8 ||
              new Set(body.p_jobs).size!==body.p_jobs.length || body.p_jobs.some(id=>!pending.includes(id))) {
            networkErrors.push("Unexpected simulated approval payload");return respond(route,{},403);
          }
          pending = pending.filter(id=>!body.p_jobs.includes(id));
          return respond(route,body.p_jobs);
        case "sal_submit_evidence_job":
          if (role!=="founder") {networkErrors.push("Non-founder submitted evidence");return respond(route,{},403);}
          return respond(route,uuid(110));
        case "sal_set_ceo_staging":
          if (role!=="founder" || body.p_slug!=="swapnil-ai-labs" || typeof body.p_enabled!=="boolean" ||
              Object.keys(body).sort().join(",")!=="p_enabled,p_slug") {
            networkErrors.push("Unexpected staging settings actor/payload");
            return respond(route,{},403);
          }
          return respond(route,body.p_enabled);
        case "sal_agent_deliverable_index":
          return respond(route,[{job_id:uuid(101),category:"engineering",tool:"git_revision",stored_at:at.toISOString()}]);
        case "sal_evidence_schedule_index":
          return respond(route,[{schedule_key:"fixture-engineering",category:"engineering",enabled:false,next_due:at.toISOString(),interval_hours:1}]);
        default:
          networkErrors.push("Unexpected fixture RPC "+path);
          return respond(route,{},404);
      }
    });

    const page = await context.newPage();
    page.on("pageerror",error=>pageErrors.push(error.message));
    page.on("dialog",async dialog=>{
      dialogs.push(dialog.message());
      if (approveOnConfirm) await dialog.accept();
      else await dialog.dismiss();
    });
    await page.clock.install({time:at});
    const goto = () => page.goto(origin+"/cloud.html",{waitUntil:"load"});
    const markFixture = async ()=>{
      // Make the proposed screenshots unmistakably synthetic, without modifying application payloads.
      await page.evaluate(()=>{
        if(document.querySelector("[data-browser-fixture-marker]")) return;
        const marker=document.createElement("div");
        marker.dataset.browserFixtureMarker="true";
        marker.textContent="DESIGN PREVIEW · SYNTHETIC TEST DATA · NO LIVE ACTIONS";
        marker.style.cssText="display:block;padding:7px 9px;background:#fff4c8;color:#211601;font:700 11px/1.2 system-ui;text-align:center;pointer-events:none;";
        document.body.prepend(marker);
      });
    };
    const signIn = async ()=>{
      await page.locator("#email").fill("fixture@example.test");
      await page.locator("#password").fill("fixture-only");
      await page.locator("#signin").click();
      await page.locator("#workspace").waitFor({state:"visible"});
      await page.waitForFunction(()=>document.getElementById("business-overview").textContent.length>0);
      await page.waitForFunction(()=>document.getElementById("signout").disabled===false);
      await page.locator("#founder-hero").waitFor({state:"visible"});
    };
    await run({page,goto,markFixture,signIn,requests,dialogs,allowConfirm:()=>{approveOnConfirm=true;}});
    assert.deepEqual(pageErrors,[],"uncaught page errors at "+width+"px ("+role+")");
    assert.deepEqual(networkErrors,[],"fixture egress and auth at "+width+"px ("+role+")");
  } finally {
    await context.close();
  }
}

async function noHorizontalOverflow(page,width,label) {
  const measured=await page.evaluate(()=>({
    viewport:document.documentElement.clientWidth,
    scroll:Math.max(document.documentElement.scrollWidth,document.body.scrollWidth),
  }));
  assert.equal(measured.viewport,width,label+" respects requested viewport width");
  assert.ok(measured.scroll<=width+1, label+" horizontal overflow at "+width+"px: "+JSON.stringify(measured));
}

async function capture(page,name) {
  await page.evaluate(()=>document.fonts.ready);
  await page.screenshot({path:resolve(output,name+".png"),fullPage:true,animations:"disabled"});
}

async function showControl(page,id) {
  const target = page.locator("#"+id);
  if (await target.isVisible()) return target;
  const controlled = await target.evaluate(node=>{
    for (let p=node.parentElement;p;p=p.parentElement) {
      if (!p.id) continue;
      const tab=Array.from(document.querySelectorAll("#founder-tabs [aria-controls]"))
        .find(x=>x.getAttribute("aria-controls")===p.id);
      if(tab) return p.id;
    }
    return null;
  });
  const approvals = page.locator('#founder-tabs [data-founder-tab="approvals"]');
  if (controlled) await page.locator("#founder-tabs [aria-controls="+JSON.stringify(controlled)+"]").click();
  else if (await approvals.count()) await approvals.click();
  // A details wrapper can collapse an action group but must still be keyboard reachable.
  await target.evaluate(node=>{
    for (let p=node.parentElement;p;p=p.parentElement) {
      if (p instanceof HTMLDetailsElement && !p.open) p.querySelector("summary")?.click();
    }
  });
  await target.waitFor({state:"visible",timeout:6000});
  return target;
}

try {
  await listening;
  await mkdir(output,{recursive:true});
  browser=await chromium.launch(process.env.CHROMIUM_EXECUTABLE_PATH
    ? {executablePath:process.env.CHROMIUM_EXECUTABLE_PATH}
    : {});
  for (const width of widths) {
    await withFixture(width,"founder",async ({page,goto,markFixture,signIn})=>{
      await goto();
      await page.locator("#signin").waitFor({state:"visible"});
      assert.equal(await page.locator("#workspace").isVisible(),false);
      await page.locator("#login-title").waitFor({state:"visible"});
      await markFixture();
      await noHorizontalOverflow(page,width,"signed-out screen");
      await capture(page,"signed-out-"+width);
      await signIn();
      await page.locator("#founder-tabs").waitFor({state:"visible"});
      await page.locator("main > .founder-frame").waitFor({state:"visible"});
      assert.ok(await page.locator("[data-founder-panel]").count()>=2,"founder tabs must control content panels");
      await noHorizontalOverflow(page,width,"signed-in overview");
      await capture(page,"founder-overview-"+width);
      if (width===390 || width===1440) {
        await page.addScriptTag({path:require.resolve("axe-core")});
        const results=await page.evaluate(async()=>window.axe.run(document,{runOnly:{type:"tag",values:["wcag2a","wcag2aa","wcag21aa"]}}));
        assert.deepEqual(results.violations.map(v=>({id:v.id,targets:v.nodes.map(n=>n.target)})),[],"WCAG A/AA automated scan at "+width);
      }
      if (width===390 || width===1440) {
        await page.locator("#theme-toggle").click();
        await noHorizontalOverflow(page,width,"alternate theme");
        await capture(page,"founder-alternate-theme-"+width);
      }
      console.log("PASS viewport "+width+" signed out and signed in (fixture)");
    });
  }
  await withFixture(390,"founder",async ({page,goto,markFixture,signIn,requests,dialogs,allowConfirm})=>{
    const rpc=name=>requests.filter(row=>row.path.endsWith("/"+name));
    await goto();
    await signIn();
    const evidence=await showControl(page,"engineering-evidence");
    await evidence.locator("#evidence-category").selectOption("research");
    await evidence.locator("#engineering-revision").fill("10.1093/mind/lix.236.433");
    await evidence.locator("#request-evidence").click();
    await page.waitForFunction(()=>document.getElementById("signout").disabled===false);
    assert.equal(rpc("sal_submit_evidence_job").length,1);
    assert.deepEqual(rpc("sal_submit_evidence_job")[0].body.p_refs,{doi:"10.1093/mind/lix.236.433"});
    assert.equal(rpc("sal_approve_readonly_evidence_batch").length,0,"request is not approval");
    const panel=await showControl(page,"batch-panel");
    if (!(await panel.evaluate(el=>el.open))) await panel.locator(":scope > summary").click();
    const approve=panel.locator("#approve-evidence-batch");
    const checks=panel.locator("#batch-jobs input[type=checkbox]");
    await checks.nth(8).waitFor({state:"visible"});
    assert.equal(await approve.isEnabled(),false);
    for(let index=0;index<8;index++) await checks.nth(index).check();
    assert.equal(await checks.nth(8).isEnabled(),false,"eight-item cap");
    await markFixture();
    await noHorizontalOverflow(page,390,"approval screen");
    await capture(page,"founder-approvals-390");
    await approve.click();
    const modal=page.getByRole("dialog",{name:"Confirm these requests"});
    await modal.waitFor({state:"visible"});
    await noHorizontalOverflow(page,390,"approval confirmation");
    await modal.evaluate(node=>{
      const marker=document.querySelector("[data-browser-fixture-marker]");
      if(marker)node.prepend(marker.cloneNode(true));
    });
    await capture(page,"founder-confirmation-390");
    await modal.getByRole("button",{name:"Go back"}).click();
    assert.equal(rpc("sal_approve_readonly_evidence_batch").length,0,"dismissal did not approve");
    await approve.click();
    await modal.getByRole("button",{name:"Confirm approval",exact:true}).click();
    await page.locator("#batch-status").getByText("8 jobs approved and queued.").waitFor();
    assert.deepEqual(rpc("sal_approve_readonly_evidence_batch").map(r=>r.body.p_jobs),[ids.slice(0,8)]);
    await page.reload();
    await page.locator("#workspace").waitFor({state:"visible"});
    await page.waitForFunction(()=>document.getElementById("signout").disabled===false);
    assert.equal(rpc("token").length,1,"valid session restored without password roundtrip");
    await page.locator("#signout").click();
    await page.locator("#workspace").waitFor({state:"hidden"});
    await page.reload();
    assert.equal(await page.locator("#workspace").isVisible(),false,"signed-out session remains private");
    console.log("PASS founder approval dismissal/confirmation, request isolation, reload and sign-out (fixture)");
  });
  await withFixture(390,"founder",async ({page,goto,signIn,requests,dialogs})=>{
    const mutations=()=>requests.filter(row=>row.path.endsWith("/sal_set_ceo_staging")).map(row=>row.body);
    await goto();
    assert.equal(await page.locator("#founder-ceo-staging").isVisible(),false,"signed-out setting hidden");
    await signIn();
    assert.deepEqual(mutations(),[],"sign-in does not set a policy");
    const request=await showControl(page,"engineering-evidence");
    await request.locator("#evidence-category").selectOption("ceo");
    assert.equal(await request.locator("#engineering-revision").isVisible(),false);
    assert.equal(await request.locator("#engineering-revision").evaluate(node=>node.required),false);
    assert.match(await request.locator("#ceo-brief-hint").textContent(),/requires separate approval/);
    await request.locator("#request-evidence").click();
    await page.locator("#founder-action-status").getByText(/submitted for separate approval/).waitFor();
    assert.deepEqual(requests.filter(row=>row.path.endsWith("/sal_submit_evidence_job")).map(row=>row.body),[{
      p_slug:"swapnil-ai-labs",p_category:"ceo",p_key:"ceo:"+at.toISOString().slice(0,13),p_refs:{snapshot:"workspace"},
    }]);
    assert.equal(requests.some(row=>row.path.endsWith("/sal_approve_readonly_evidence_batch")),false,"requesting a CEO brief is not approval");
    assert.deepEqual(mutations(),[],"requesting a CEO brief does not enable staging");
    const settings=await showControl(page,"founder-ceo-staging");
    assert.match(await settings.textContent(),/Current staging setting is not available here/);
    assert.equal(await settings.locator("#ceo-staging-status").textContent(),"");
    assert.deepEqual(mutations(),[],"viewing settings does not set a policy");
    const enable=settings.getByRole("button",{name:"Enable bounded staging",exact:true});
    const disable=settings.getByRole("button",{name:"Disable bounded staging",exact:true});
    await enable.click();
    const enabling=page.getByRole("dialog",{name:"Enable bounded staging?"});
    await enabling.waitFor({state:"visible"});
    assert.equal(await page.evaluate(()=>document.activeElement.id),"founder-cancel-approval");
    assert.equal(await enabling.evaluate(el=>el.returnValue),"cancel");
    assert.deepEqual(mutations(),[],"opening modal does not set a policy");
    await page.keyboard.press("Escape");
    await enabling.waitFor({state:"hidden"});
    assert.deepEqual(mutations(),[],"Escape does not set a policy");
    await enable.click();
    await enabling.getByRole("button",{name:"Enable bounded staging",exact:true}).click();
    await settings.getByText("Last confirmed change: bounded staging enabled.",{exact:false}).waitFor();
    assert.deepEqual(mutations(),[{p_slug:"swapnil-ai-labs",p_enabled:true}]);
    await disable.click();
    const disabling=page.getByRole("dialog",{name:"Disable bounded staging?"});
    await disabling.waitFor({state:"visible"});
    assert.equal(mutations().length,1,"opening disable modal does not revoke staging");
    await disabling.getByRole("button",{name:"Disable bounded staging",exact:true}).click();
    await settings.getByText("Last confirmed change: bounded staging disabled.",{exact:false}).waitFor();
    assert.deepEqual(mutations(),[
      {p_slug:"swapnil-ai-labs",p_enabled:true},{p_slug:"swapnil-ai-labs",p_enabled:false},
    ]);
    assert.deepEqual(dialogs,[],"uses the accessible application modal, not native confirm");
    console.log("PASS founder explicit, cancel-by-default CEO staging setting (fixture)");
  });
  await withFixture(1024,"operator",async ({page,goto,signIn,requests})=>{
    await goto();
    await signIn();
    for (const id of ["batch-panel","engineering-evidence","recurring-evidence","job-founder","founder-ceo-staging"]) {
      assert.equal(await page.locator("#"+id).evaluate(el=>el.hidden),true,"operator cannot access "+id);
    }
    assert.equal(requests.some(row=>row.path.endsWith("/sal_pending_evidence_approvals")),false);
    await page.locator('#founder-tabs [data-founder-tab="settings"]').click();
    assert.equal(await page.locator("#founder-ceo-staging").isVisible(),false);
    assert.equal(await page.locator("#enable-ceo-staging").isEnabled(),false);
    assert.equal(requests.some(row=>row.path.endsWith("/sal_set_ceo_staging")),false);
    console.log("PASS operator cannot access founder approval and runtime controls (fixture)");
  });
} finally {
  await browser?.close();
  if(server.listening) await new Promise(resolve=>server.close(resolve));
}
