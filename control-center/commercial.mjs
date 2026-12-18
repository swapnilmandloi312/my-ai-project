// Only consume the existing authenticated, tenant-scoped overview response.
// No browser persistence, CRM credentials or implied zero for absent evidence.
const measures = {
  gross_profit:'Accepted delivery gross profit', cash:'Cash collected', signed:'Signed projects',
  qualified:'Qualified opportunities', calls:'Discovery calls held', proposals:'Proposals sent',
  reasons:'Win / loss reasons', cac:'Acquisition cost per new customer', delivery_cost:'Delivery cost',
  margin:'Gross margin', mrr:'Monthly recurring revenue', pipeline:'Open pipeline',
  outcomes:'Accepted outcomes', partners:'Active partnerships', content:'Content inquiries',
  conversion:'Qualified to paid', success:'Successful delivery rate', first_value:'Time to first value',
  retention:'Customer retention', signed_value:'Signed value',accepted_value:'Accepted value',
  invoiced:'Invoices issued',receivable:'Receivables',labor:'Direct labor',infrastructure:'Infrastructure',
  software:'Software',other:'Other direct costs',concentration:'Revenue concentration',capacity:'Delivery capacity',
  assets:'Private assets ready', pending_decisions:'Founder decisions',incidents:'Open incidents', founder_invested:'Founder time invested',founder_hours:'Founder time saved'
}
export function commercialRows(snapshot){
  return Object.entries(measures).map(([key,name])=>{
    const item=snapshot?.[key]
    const rows=[]
    for(const kind of ['actual','estimate','target','forecast','assumption']){
      const v=item?.[kind]
      if(!v || (kind==='actual' && (v.verified!==true || typeof v.as_of!=='string' || !Number.isFinite(Date.parse(v.as_of)) || Date.parse(v.as_of)>Date.now())) || typeof v.source!=='string' || !v.source.trim() ||
         typeof v.period!=='string' || !v.period.trim() ||
         !(Number.isFinite(v.value) || (key==='reasons' && typeof v.value==='string' && v.value.trim())) ||
         typeof v.unit!=='string' || !v.unit.trim()) continue
      rows.push(kind+' · '+v.value+' '+v.unit+' · '+v.period+' · '+v.source+(kind==='actual'?' · Verified as of '+v.as_of:' · Planning only'))
    }
    if(!rows[0]?.startsWith('actual ·')) rows.unshift('Actual unknown')
    return [name,rows.join(' | ')]
  })
}
