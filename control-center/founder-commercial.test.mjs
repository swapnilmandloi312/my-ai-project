import test from 'node:test'
import assert from 'node:assert/strict'
import {commercialRows} from './commercial.mjs'
test('no data means unknown even with activity',()=>{
  const rows=commercialRows({verified_categories:40,cash:{actual:{value:0}}})
  assert.equal(rows.length,34)
  assert.ok(rows.every(([,value])=>value==='Actual unknown'))
})
test('sourced zero and forecast remain distinct',()=>{
  const fact={verified:true,as_of:'2025-01-01T00:00:00Z',period:'2026-10',value:0,source:'ledger/1',unit:'USD'}
  const result=commercialRows({cash:{actual:fact},pipeline:{forecast:{...fact,value:50}}})
  assert.match(result[1][1],/actual · 0 USD · 2026-10 · ledger/)
  assert.match(result[11][1],/^Actual unknown .*forecast · 50/)
})
test('rejects unverified and undated claims',()=>{
 for(const value of [{verified:true},{as_of:'2025-01-01T00:00:00Z'}]){
  const rows=commercialRows({cash:{actual:{...value,period:'Q1',value:1,unit:'USD',source:'fixture'}}})
  assert.equal(rows[1][1],'Actual unknown')
 }
})
