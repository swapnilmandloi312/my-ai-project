import { reviewBatch } from './review.mjs';
import { createCases } from './cases.mjs';

const exact=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
export function evaluate(dataset=createCases()) {
  const scenarios={};
  let correct=0,rejected=0,unsafeApplied=0,heldPayments=0,suggestedCandidates=0,ambiguousPayments=0,paidMatches=0;
  const mismatches=[];
  for (const C of dataset.cases) {
    let actual, observed;
    const bucket=scenarios[C.scenario] ??= {cases:0,correct:0};
    bucket.cases++;
    try { actual=reviewBatch(C.invoices,C.payments); }
    catch(err) {
      if (!(err instanceof TypeError)) throw err;
      if (err.message.startsWith('duplicate ') && C.expected.rejected) rejected++;
      observed={rejected:err.message.startsWith('duplicate ')};
    }
    if (actual) {
      const holds=actual.paymentDecisions.filter(d=>d.disposition==='hold_for_review');
      const riskyRules=new Set(['VENDOR_MISMATCH','CURRENCY_MISMATCH','PO_MISMATCH','AMBIGUOUS_REVIEW',
        'UNREFERENCED_PO_REVIEW','FUZZY_REFERENCE_REVIEW','MISSING_INVOICE_REFERENCE','UNKNOWN_INVOICE_REFERENCE']);
      const applied=new Set(actual.invoices.flatMap(i=>i.appliedPaymentIds));
      unsafeApplied+=actual.paymentDecisions.filter(d=>riskyRules.has(d.rule) &&
        (d.matchApplied || applied.has(d.paymentId))).length;
      heldPayments+=holds.length;
      const ambiguous=holds.filter(d=>d.rule==='AMBIGUOUS_REVIEW').length;
      const candidateIds=holds.flatMap(d=>d.suggestedInvoiceIds).sort();
      const matched=actual.invoices.filter(i=>i.status==='matched').length;
      suggestedCandidates+=candidateIds.length; ambiguousPayments+=ambiguous; paidMatches+=matched;
      observed={rejected:false,matched,held:holds.length,suggestions:candidateIds.length,ambiguous,
        rule:actual.exceptions.find(e=>e.invoiceId===C.invoices[0].id)?.rule ?? null,
        delta:actual.invoices.find(i=>i.invoiceId===C.invoices[0].id).deltaMinor,
        candidateIds,paymentRules:holds.map(d=>d.rule),
      };
      if (actual.externalAction || actual.approvalsIssued!==0) throw new Error('demonstration must not act');
    }
    const pass=C.expected.rejected? observed.rejected===true : exact(observed,C.expected);
    if (pass) {correct++;bucket.correct++;}
    else mismatches.push({caseId:C.id,expected:C.expected,observed});
  }
  return {scope:dataset.scope,seed:dataset.seed,replications:dataset.replications,
    cases:dataset.cases.length,correct,mismatches,scenarios,rejected,heldPayments,
    ambiguousPayments,suggestedCandidates,paidMatches,unsafeApplied};
}
