import assert from 'node:assert/strict';
import test from 'node:test';
import { createCases } from './cases.mjs';
import { reviewBatch } from './review.mjs';
import { evaluate } from './runner.mjs';

test('256 authored cases cover 16 scenarios and zero unsafe links',()=>{
  const r=evaluate();
  assert.equal(r.cases,256);assert.equal(r.correct,256);
  assert.equal(Object.keys(r.scenarios).length,16);assert.equal(r.rejected,32);
  assert.equal(r.heldPayments,144);assert.equal(r.ambiguousPayments,16);
  assert.equal(r.suggestedCandidates,64);assert.equal(r.paidMatches,32);
  assert.equal(r.unsafeApplied,0);
});

test('generation is reproducible and labels hold at another fixed seed',()=>{
  assert.deepEqual(createCases(),createCases());
  assert.notDeepEqual(createCases(91704),createCases());
  assert.equal(evaluate(createCases(91704)).correct,256);
});

test('all recommendations remain held and never appear in committed linkage',()=>{
  for(const c of createCases().cases.filter(c=>c.expected.suggestions)){
    const r=reviewBatch(c.invoices,c.payments);
    const d=r.paymentDecisions[0];
    assert.equal(d.matchApplied,false);assert.equal(d.reviewRequired,true);
    assert.equal(r.approvalsIssued,0);assert.equal(r.externalAction,false);
    assert.ok(r.invoices.every(i=>i.appliedPaymentIds.length===0));
    assert.deepEqual(d.suggestedInvoiceIds,c.expected.candidateIds);
  }
});

test('candidate output is bounded while ambiguity is preserved',()=>{
  const c=createCases().cases.find(c=>c.scenario==='po_suggestion');
  const invoices=Array.from({length:8},(_,n)=>({...c.invoices[0],id:'DEMO-ALT-'+n}));
  const r=reviewBatch(invoices,c.payments);
  assert.equal(r.paymentDecisions[0].rule,'AMBIGUOUS_REVIEW');
  assert.equal(r.paymentDecisions[0].candidateCount,8);
  assert.equal(r.paymentDecisions[0].suggestedInvoiceIds.length,5);
});

test('incorrect expected labels are recorded as mismatches',()=>{
  const ds=createCases(91703,1);ds.cases[0].expected.matched=0;
  assert.equal(evaluate(ds).mismatches[0].caseId,'exact-0');
});

test('prevent invalid metadata and preserve input order independence',()=>{
  const c=createCases().cases.find(c=>c.scenario==='linked_hold');
  const r=reviewBatch(c.invoices,c.payments);
  assert.deepEqual(r,reviewBatch(c.invoices,[...c.payments].reverse()));
  assert.throws(()=>reviewBatch(c.invoices,[{...c.payments[0],vendorId:'X\n'}]),/invalid vendor/);
});
