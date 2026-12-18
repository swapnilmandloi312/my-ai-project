// Pure synthetic scenario. No outbound calls. Identifiers are scoped to this test.
function replay(scenario) {
  const store = new Map(), trace = [], exceptions = []
  const request = {id:'A104', source:'webhook', owner:scenario==='missing' ? null : 'Dispatch',
    consent:scenario!=='consent', status:'open'}
  function receive(event,timeout=false){
    trace.push('Webhook received · '+event.id)
    if(!event.consent){exceptions.push('Consent missing');return}
    if(store.has(event.id)){trace.push('Duplicate suppressed');return}
    if(!event.owner){exceptions.push('No owner · route for review');return}
    store.set(event.id,{...event})
    trace.push('Sandbox CRM · assigned to '+event.owner)
    if(timeout)trace.push('Timeout after write · check saved ID before retry')
  }
  receive(request,scenario==='timeout')
  if(['timeout','duplicate'].includes(scenario)) receive(request)
  const item=store.get(request.id)
  if(item){
    trace.push('Quote status checked')
    if(scenario==='booked'){
      item.status='booked'
      trace.push('Booking handed to Dispatch · reminder cancelled')
    }
    if(scenario==='reply'){item.status='replied'; trace.push('Reply received · reminder cancelled')}
    if(scenario==='stale'){item.status='unknown';exceptions.push('Stale state · reconcile before drafting')}
  }
  const drafts=Number(item?.status==='open' && item.consent && !exceptions.length)
  trace.push(...exceptions,drafts?'One draft for human review':'No follow-up draft')
  return {scenario,records:store.size,drafts,exceptions:exceptions.length,sends:0,trace}
}
if(typeof module!=='undefined')module.exports={replay}
