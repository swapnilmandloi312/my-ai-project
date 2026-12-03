// Offline, deterministic invoice/payment reconciliation. No external effects.
const ID = /^[A-Z0-9][A-Z0-9-]{0,39}$/;
const MINOR = /^[1-9][0-9]{0,14}$/;
const CURRENCY = /^[A-Z]{3}$/;
const cmp = (a, b) => a < b ? -1 : a > b ? 1 : 0;

function assert(condition, message) {
  if (!condition) throw new TypeError(message);
}
function shape(row, keys) {
  return row !== null && typeof row === 'object' && !Array.isArray(row) &&
    Object.keys(row).length === keys.length && keys.every(k => Object.hasOwn(row, k));
}
function token(value, regex) {
  return typeof value === 'string' && regex.exec(value)?.[0] === value;
}
function records(rows, kind) {
  assert(Array.isArray(rows) && rows.length <= 10_000, `invalid ${kind} collection`);
  const payment = kind === 'payment';
  const keys = payment ? ['id', 'invoiceId', 'currency', 'amountMinor'] : ['id', 'currency', 'amountMinor'];
  const byId = new Map();
  for (const row of rows) {
    assert(shape(row, keys) && token(row.id, ID) && token(row.currency, CURRENCY) &&
      token(row.amountMinor, MINOR) && (!payment || row.invoiceId === null || token(row.invoiceId, ID)),
      `invalid ${kind} record`);
    assert(!byId.has(row.id), `duplicate ${kind} ID; entire batch rejected`);
    byId.set(row.id, row);
  }
  return byId;
}

// Assumes a trusted caller provides an authorized, single-ledger snapshot.
// Currency is a label, not a conversion: all amounts are decimal minor-unit strings.
export function reconcile(invoices, payments) {
  const invoiceById = records(invoices, 'invoice');
  const paymentById = records(payments, 'payment');
  const seen = new Map([...invoiceById.keys()].map(id => [id, {paid: 0n, appliedIds: [], rejectedIds: []}]));
  const exceptions = [];
  for (const [id, payment] of [...paymentById.entries()].sort(([a], [b]) => cmp(a, b))) {
    const invoice = invoiceById.get(payment.invoiceId);
    if (!invoice) {
      exceptions.push({
        rule: payment.invoiceId === null ? 'MISSING_INVOICE_REFERENCE' : 'UNKNOWN_INVOICE_REFERENCE',
        invoiceId: payment.invoiceId, paymentIds: [id], reviewRequired: true,
      });
      continue;
    }
    const activity = seen.get(invoice.id);
    if (payment.currency !== invoice.currency) {
      activity.rejectedIds.push(id);
      exceptions.push({rule: 'CURRENCY_MISMATCH', invoiceId: invoice.id, paymentIds: [id], reviewRequired: true});
      continue;
    }
    activity.paid += BigInt(payment.amountMinor);
    activity.appliedIds.push(id);
  }
  const invoicesReport = [];
  for (const [id, invoice] of [...invoiceById.entries()].sort(([a], [b]) => cmp(a, b))) {
    const {paid, appliedIds, rejectedIds} = seen.get(id);
    const due = BigInt(invoice.amountMinor);
    const rule = paid === 0n ? 'NO_APPLICABLE_PAYMENT' : paid < due ? 'UNDERPAID' : paid > due ? 'OVERPAID' : null;
    if (rule) exceptions.push({rule, invoiceId: id, paymentIds: [...appliedIds, ...rejectedIds].sort(cmp), reviewRequired: true});
    invoicesReport.push({
      invoiceId: id, currency: invoice.currency, invoiceMinor: String(due), paidMinor: String(paid),
      deltaMinor: String(paid - due), appliedPaymentIds: appliedIds, heldPaymentIds: rejectedIds,
      status: rule || rejectedIds.length ? 'review_required' : 'matched',
    });
  }
  return {
    ruleset: 'explicit-invoice-ref-v1', scope: 'offline_reconciliation', externalAction: false,
    summary: {invoices: invoiceById.size, payments: paymentById.size,
      matchedInvoices: invoicesReport.filter(item => item.status === 'matched').length,
      reviewInvoices: invoicesReport.filter(item => item.status === 'review_required').length,
      heldPayments: exceptions.filter(item => ['MISSING_INVOICE_REFERENCE', 'UNKNOWN_INVOICE_REFERENCE', 'CURRENCY_MISMATCH'].includes(item.rule)).length,
      exceptions: exceptions.length},
    invoices: invoicesReport, exceptions,
  };
}
