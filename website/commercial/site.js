'use strict'
const byId = id => document.getElementById(id)
const track = name => window.dispatchEvent(new CustomEvent('sal-event',{detail:{name,path:location.pathname}}))
const listen = (id,event,fn) => byId(id)?.addEventListener(event,fn)
const records = new Map()
function accept(store,id,owner){
  if(store.has(id)) return 'Duplicate skipped'
  store.set(id,owner || 'Manual review')
  return store.get(id)
}
listen('run','click',()=>{
  byId('trace').textContent = accept(records,'104','Assigned to Jordan')+' · '+records.size+' CRM record · 0 messages'
  track('demo_run')
})
listen('reset','click',()=>{records.clear();byId('trace').textContent='Ready for a sample request'})
listen('orphan','click',()=>{byId('hold').textContent=accept(new Map(),'105',null)+' · No automatic follow-up'})
listen('retry','click',()=>{
  const sandbox=new Map()
  accept(sandbox,'106','Kim')
  byId('result').textContent=accept(sandbox,'106','Kim')+' · '+sandbox.size+' record after replay'
})
function rate(){
  const [pain,ready]=Array.from(document.querySelectorAll('fieldset'),el=>el.querySelectorAll(':checked').length)
  byId('rating').textContent='Pain '+pain+'/4 · Ready '+ready+'/4 · '+(pain<2?'Measure a week first.':ready<4?'Resolve unchecked dependencies first.':'Discuss a scoped sprint.')
}
if(byId('score')) rate()
listen('score','change',()=>{rate();track('score_changed')})
listen('roi','input',()=>{byId('model').textContent=''})
listen('roi','submit',e=>{
  e.preventDefault()
  const [miss,prob,win,margin,fee,setup]=Array.from(e.target.querySelectorAll('input'),i=>i.valueAsNumber)
  const sales=miss*prob/100*win,cost=setup+fee*12,net=sales*12*margin/100-cost
  byId('model').textContent='Potential sales/month $'+sales.toFixed(2)+' · First-year net $'+net.toFixed(2)+' · ROI '+(cost?(net*100/cost).toFixed(1)+'%':'undefined at zero cost')
  track('estimate_calculated')
})
listen('request','input',()=>byId('draft').replaceChildren())
listen('request','submit',e=>{
  e.preventDefault()
  const body=Array.from(e.target.querySelectorAll('label'),l=>{
    const field=l.querySelector('input,select')
    return field.type==='checkbox'?l.textContent:l.firstChild.textContent+' — '+field.value
  }).join('\n')
  const a=document.createElement('a')
  a.textContent='Open email draft ↗'
  a.href='mailto:swapnilailabs@gmail.com?subject=Discovery%20request&body='+encodeURIComponent(body)
  a.onclick=()=>track('mail_app_requested')
  byId('draft').replaceChildren(a)
  track('draft_prepared')
})
