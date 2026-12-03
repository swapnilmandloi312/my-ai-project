import { reconcile } from '../reconcile.mjs';

const ref = /^[A-Z0-9][A-Z0-9-]{0,39}$/;
const token = value => typeof value === 'string' && ref.exec(value)?.[0] === value;
const invoiceFields = ['id','vendorId','poId','currency','amountMinor'];
const paymentFields = [...invoiceFields,'invoiceId'];
const cmp = (a,b) => a < b ? -1 : a > b ? 1 : 0;

function validate(rows, fields) {
  if (!Array.isArray(rows) || rows.length > 256) throw new TypeError('invalid batch size');
  for (const row of rows) {
    if (!row || typeof row !== 'object' || Array.isArray(row) ||
        Object.keys(row).length !== fields.length || !fields.every(f => Object.hasOwn(row,f)) ||
        !token(row.vendorId) || !token(row.poId)) throw new TypeError('invalid vendor/PO envelope');
  }
}

function oneEdit(a, b) {
  if (Math.abs(a.length - b.length) > 1 || a === b) return false;
  if (a.length > b.length) [a,b] = [b,a];
  let i=0,j=0,diffs=0;
  while (i<a.length && j<b.length) {
    if (a[i] === b[j]) {i++;j++;continue;}
    if (++diffs > 1) return false;
    if (a.length === b.length) i++;
    j++;
  }
  return diffs + (b.length-j) === 1;
}

export function reviewBatch(invoices, payments) {
  validate(invoices, invoiceFields);
  validate(payments, paymentFields);
  const basicInvoices = invoices.map(({vendorId,poId,...row}) => row);
  const basicPayment = ({vendorId,poId,...row}) => row;
  // Validate all ledgers, including held records, without applying any payments.
  reconcile(basicInvoices, []);
  reconcile([], payments.map(basicPayment));
  const idx = new Map(invoices.map(row => [row.id,row]));
  const eligible=[], decisions=[];
  for (const p of [...payments].sort((a,b) => cmp(a.id,b.id))) {
    const inv = idx.get(p.invoiceId);
    let rule=null, candidates=[];
    if (inv) {
      if (p.vendorId !== inv.vendorId) rule='VENDOR_MISMATCH';
      else if (p.currency !== inv.currency) rule='CURRENCY_MISMATCH';
      else if (p.poId !== inv.poId) rule='PO_MISMATCH';
    } else {
      candidates=invoices.filter(i => i.vendorId===p.vendorId && i.currency===p.currency &&
        i.poId===p.poId && i.amountMinor===p.amountMinor &&
        (p.invoiceId===null || oneEdit(p.invoiceId,i.id))).map(i=>i.id).sort(cmp);
      rule=candidates.length>1 ? 'AMBIGUOUS_REVIEW' : candidates.length===1 ?
        (p.invoiceId===null ? 'UNREFERENCED_PO_REVIEW' : 'FUZZY_REFERENCE_REVIEW') :
        (p.invoiceId===null ? 'MISSING_INVOICE_REFERENCE' : 'UNKNOWN_INVOICE_REFERENCE');
    }
    if (!rule) eligible.push(basicPayment(p));
    decisions.push({
      paymentId:p.id, reference:p.invoiceId, invoiceId:inv?.id ?? null,
      disposition:rule?'hold_for_review':'linked_for_reconciliation',
      rule:rule ?? 'EXPLICIT_REFERENCE_WITH_MATCHING_VENDOR_CURRENCY_PO',
      suggestedInvoiceIds:candidates.slice(0,5), candidateCount:candidates.length,
      matchApplied:!rule, reviewRequired:Boolean(rule),
    });
  }
  const result=reconcile(basicInvoices,eligible);
  // An invoice must not appear safely reconciled while linked holds exist.
  const holds = new Map();
  for (const d of decisions) if (d.reviewRequired && d.invoiceId !== null) {
    if (!holds.has(d.invoiceId)) holds.set(d.invoiceId,[]);
    holds.get(d.invoiceId).push(d.paymentId);
  }
  const reviewedInvoices=result.invoices.map(row=>({
    ...row, status:holds.has(row.invoiceId)?'review_required':row.status,
    heldPaymentIds:holds.get(row.invoiceId) ?? [],
  }));
  return {
    ruleset:'vendor-currency-po-review-v2', scope:'offline_review_only', externalAction:false, approvalsIssued:0,
    invoices:reviewedInvoices, paymentDecisions:decisions, exceptions:result.exceptions,
  };
}
