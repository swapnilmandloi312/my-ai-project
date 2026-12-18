const assert=require('node:assert/strict')
const {replay}=require('./replay')
const expected={duplicate:[1,1,0],timeout:[1,1,0],missing:[0,0,1],consent:[0,0,1],
  booked:[1,0,0],reply:[1,0,0],stale:[1,0,1],open:[1,1,0]}
for(const name of ['Intake','Quote']){
  const flow=require('../SAL-'+name+'.json')
  assert.equal(flow.active,false)
  const cases=Function(flow.nodes[1].parameters.jsCode)()
  for(const {json:v} of cases){
    assert.deepEqual(v,replay(v.scenario))
    assert.deepEqual([v.records,v.drafts,v.exceptions],expected[v.scenario])
    assert.equal(v.sends,0)
    delete expected[v.scenario]
  }
}
assert.deepEqual(expected,{})
console.log('Eight synthetic workflow assertions passed')
