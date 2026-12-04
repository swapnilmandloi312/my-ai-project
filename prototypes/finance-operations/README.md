# AI Finance Operations | offline reconciliation prototype

Run the labeled artificial data demo and standard-library tests:

```sh
node prototypes/finance-operations/demo.mjs
node --test prototypes/finance-operations/reconcile.test.mjs
```

The engine joins only explicit invoice IDs within one trusted ledger snapshot. It supports multiple same-currency payments, computes exact signed minor-unit differences, and returns stable invoice/payment references and reason codes for independent review. When a different-currency payment refers to an otherwise fully paid invoice, it remains in review. Unreferenced and orphan payments are held, never inferred as matches. Duplicate IDs and invalid records reject the batch. No exchange rates, accounting writes, payment actions, third-party APIs or AI inference are used.

The synthetic fixture is independently distinguishable by its name, scope and identifiers. It contains no actual customer or financial information. The prototype does not attempt bank-invoice matching without provider-assigned references, vendor authorization, refunds, allocations, chargebacks, payroll, or accounting decisions. Carry any reviewed exception reference into existing [Work Relay](../../docs/WORK_RELAY.md) rather than creating a second approval or accounting path; its local review states are not externally authorized resolution. The existing [provider-spend reconciliation](../../deployment/supabase/025_product_finance_evidence.sql) remains separate and unchanged. No production data access or deployment is implied.
