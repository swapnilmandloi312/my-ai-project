import assert from "node:assert/strict";
import {test} from "node:test";
import {cloudClient} from "./cloud-core.mjs";
import {founderCeoStaging} from "./founder-ceo-staging.mjs";
import {confirmFounderApproval} from "./founder-shell.mjs";

function harness(context, confirm) {
  const elements={panel:{hidden:true}, enable:{}, disable:{},status:{textContent:""}};
  const writes=[];
  const ui=founderCeoStaging({...elements,context:()=>context,confirm,
    mutate:async (...args)=>writes.push(args),run:fn=>fn()});
  return {ui,elements,writes};
}

test("operator and disabled queue cannot stage, even if their handlers are invoked", async()=>{
  for (const context of [
    {role:"operator",queueEnabled:true,token:"operator"},
    {role:"viewer",queueEnabled:true,token:"viewer"},
    {role:"founder",queueEnabled:false,token:"founder"},
    {role:"founder",queueEnabled:true,token:""},
  ]) {
    const {elements,writes}=harness(context,()=>{assert.fail("confirmation opened");});
    assert.equal(elements.panel.hidden,true);
    assert.equal(elements.enable.disabled,true);
    await elements.enable.onclick();
    await elements.disable.onclick();
    assert.deepEqual(writes,[]);
  }
});

test("founder sees no guessed state and both modal paths require explicit confirmation", async()=>{
  const context={role:"founder",queueEnabled:true,token:"founder"};
  let answer=false;
  const {elements,writes}=harness(context,async()=>answer);
  assert.equal(elements.panel.hidden,false);
  assert.equal(elements.status.textContent,"");
  await elements.enable.onclick();
  await elements.disable.onclick();
  assert.deepEqual(writes,[]);
  answer=true;
  await elements.enable.onclick();
  await elements.disable.onclick();
  assert.deepEqual(writes,[["founder",true],["founder",false]]);
  assert.match(elements.status.textContent,/Last confirmed change: bounded staging disabled/);
});

test("a session change and a role downgrade while awaiting consent suppress the write", async()=>{
  for(const changed of [{token:"other"},{role:"operator"}]) {
    const context={role:"founder",queueEnabled:true,token:"founder"};
    const {elements,writes}=harness(context,async()=>{Object.assign(context,changed);return true;});
    await elements.enable.onclick();
    assert.deepEqual(writes,[]);
  }
});

test("the existing dialog defaults to cancel and staging cannot use native fallback", async()=>{
  let listener, focused=false;
  const elements={
    "founder-approval-dialog":{open:false,showModal(){this.open=true;},
      addEventListener(event,fn){assert.equal(event,"close");listener=fn;},
      close(value){this.returnValue=value;this.open=false;listener();}},
    "founder-confirm-title":{},"founder-confirm-copy":{},"founder-confirm-approval":{},
    "founder-cancel-approval":{focus(){focused=true;}},
  };
  const original=globalThis.document;
  globalThis.document={getElementById:id=>elements[id]};
  try {
    const result=confirmFounderApproval("Test proposal scope",{title:"Enable bounded staging?",label:"Enable bounded staging",requireDialog:true});
    assert.equal(focused,true);
    assert.equal(elements["founder-approval-dialog"].returnValue,"cancel");
    elements["founder-cancel-approval"].onclick();
    assert.equal(await result,false);
    elements["founder-approval-dialog"].showModal=undefined;
    assert.equal(await confirmFounderApproval("No dialog",{requireDialog:true}),false);
  } finally {
    if(original===undefined)delete globalThis.document;
    else globalThis.document=original;
  }
});

test("the existing client sends the exact workspace and explicit boolean to the staging RPC", async()=>{
  const calls=[];
  const config={url:"https://example.supabase.co",key:"sb_publishable_fixture"};
  const client=cloudClient(config,async(url,options)=>{
    const body=JSON.parse(options.body);
    calls.push({url,options,body});
    return {ok:true,status:200,json:async()=>body.p_enabled};
  });
  assert.equal(await client.setCeoStaging("founder",true),true);
  assert.equal(await client.setCeoStaging("founder",false),false);
  await assert.rejects(client.setCeoStaging("",true),/Sign in first/);
  await assert.rejects(client.setCeoStaging("founder","false"),/explicitly/);
  assert.equal(calls.length,2);
  for(const [i,enabled] of [true,false].entries()){
    const call=calls[i];
    assert.equal(call.url,config.url+"/rest/v1/rpc/sal_set_ceo_staging");
    assert.deepEqual(call.body,{p_slug:"swapnil-ai-labs",p_enabled:enabled});
    assert.equal(call.options.headers.Authorization,"Bearer founder");
  }
  const mismatch=cloudClient(config,async()=>({ok:true,status:200,json:async()=>null}));
  await assert.rejects(mismatch.setCeoStaging("founder",false),/not be confirmed/);
});
