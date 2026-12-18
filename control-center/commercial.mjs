// Only consume the existing authenticated, tenant-scoped overview response.
// No browser persistence, CRM credentials or implied zero for absent evidence.
const measures = {
  gross_profit:'Accepted delivery gross profit', cash:'Cash collected', signed:'Signed projects',
  qualified:'Qualified opportunities', calls:'Discovery calls held', proposals:'Proposals sent',
  reasons:'Win / loss reasons', cac:'Acquisition cost per new customer', delivery_cost:'Delivery cost',
  margin:'Gross margin', mrr:'Monthly recurring revenue', pipeline:'Open pipeline',
  outcomes:'Accepted outcomes', partners:'Active partnerships', content:'Content inquiries',
  conversion:'Qualified to paid', success:'Successful delivery rate', first_value:'Time to first value',
  retention:'Customer retention', founder_hours:'Founder time saved'
}
export function commercialRows(snapshot){
  return Object.entries(measures).map(([key,name])=>{
    const item=snapshot?.[key]
    const rows=[]
    for(const kind of ['actual','estimate','target','forecast']){
      const v=item?.[kind]
      if(!v || typeof v.source!=='string' || !v.source.trim() ||
         typeof v.period!=='string' || !v.period.trim() ||
         !(Number.isFinite(v.value) || (key==='reasons' && typeof v.value==='string' && v.value.trim())) ||
         typeof v.unit!=='string' || !v.unit.trim()) continue
      rows.push(kind+' · '+v.value+' '+v.unit+' · '+v.period+' · '+v.source)
    }
    if(!rows[0]?.startsWith('actual ·')) rows.unshift('Actual unknown')
    return [name,rows.join(' | ')]
  })
}
