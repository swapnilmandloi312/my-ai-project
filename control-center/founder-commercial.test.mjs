import test from 'node:test'
import assert from 'node:assert/strict'
import {commercialRows} from './commercial.mjs'
test('no data means unknown even with activity',()=>{
  const rows=commercialRows({verified_categories:40,cash:{actual:{value:0}}})
  assert.equal(rows.length,20)
  assert.ok(rows.every(([,value])=>value==='Actual unknown'))
})
test('sourced zero and forecast remain distinct',()=>{
  const fact={period:'2026-10',value:0,source:'ledger/1',unit:'USD'}
  const result=commercialRows({cash:{actual:fact},pipeline:{forecast:{...fact,value:50}}})
  assert.match(result[1][1],/actual · 0 USD · 2026-10 · ledger/)
  assert.match(result[11][1],/^Actual unknown .*forecast · 50/)
})
