import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { reconcile } from './reconcile.mjs';

const fixture = JSON.parse(readFileSync(new URL('./synthetic-demo.json', import.meta.url), 'utf8'));

test('labeled demo reconciles exact and split payments and traces exceptions', () => {
  const result = reconcile(fixture.invoices, fixture.payments);
  assert.deepEqual(result.summary, {invoices:6,payments:9,matchedInvoices:2,reviewInvoices:4,heldPayments:3,exceptions:6});
  assert.equal(result.externalAction, false);
  assert.deepEqual(result.invoices[1].appliedPaymentIds, ['DEMO-PAY-02','DEMO-PAY-03']);
  assert.deepEqual(result.invoices[4].heldPaymentIds, ['DEMO-PAY-06']);
  assert.equal(result.invoices[4].deltaMinor, '0');
  assert.equal(result.invoices[4].status, 'review_required');
  assert.deepEqual(result.exceptions.map(item => item.rule), [
    'CURRENCY_MISMATCH','UNKNOWN_INVOICE_REFERENCE','MISSING_INVOICE_REFERENCE','UNDERPAID','OVERPAID','NO_APPLICABLE_PAYMENT'
  ]);
  assert.equal(result.exceptions.find(item => item.rule === 'NO_APPLICABLE_PAYMENT').invoiceId, 'DEMO-INV-F');
});

test('input order does not change results', () => {
  assert.deepEqual(reconcile([...fixture.invoices].reverse(), [...fixture.payments].reverse()),
    reconcile(fixture.invoices, fixture.payments));
});

test('duplicate IDs fail the whole batch on both ledgers', () => {
  assert.throws(() => reconcile([...fixture.invoices, fixture.invoices[0]], fixture.payments), /duplicate invoice/);
  assert.throws(() => reconcile(fixture.invoices, [...fixture.payments, fixture.payments[0]]), /duplicate payment/);
});

test('ambiguous and noncanonical records are rejected', () => {
  const base = fixture.payments[0];
  for (const amountMinor of [1000, '1.00', '-1', '00', '0', ' 100', '100\n', '1234567890123456']) {
    assert.throws(() => reconcile(fixture.invoices, [{...base, amountMinor}]), /invalid payment/);
  }
  assert.throws(() => reconcile(fixture.invoices, [{...base, id: 'DEMO-PAY-01\n'}]), /invalid payment/);
  assert.throws(() => reconcile(fixture.invoices, [{...base, memo:'do not expose'}]), /invalid payment/);
});

test('large aggregate uses exact minor-unit arithmetic', () => {
  const inv = {id:'DEMO-A', currency:'USD', amountMinor:'999999999999999'};
  const p = n => ({id:'DEMO-P-'+n, invoiceId:'DEMO-A', currency:'USD', amountMinor:'999999999999999'});
  const {invoices} = reconcile([inv], Array.from({length:12}, (_, i) => p(i)));
  assert.equal(invoices[0].paidMinor, '11999999999999988');
  assert.equal(invoices[0].deltaMinor, '10999999999999989');
});

test('no text-similarity matching or null-invoice action', () => {
  const noRef = {...fixture.payments[0], invoiceId:null};
  const result = reconcile([fixture.invoices[0]], [noRef]);
  assert.equal(result.summary.matchedInvoices, 0);
  assert.equal(result.summary.heldPayments, 1);
  assert.equal(result.invoices[0].paidMinor, '0');
});
