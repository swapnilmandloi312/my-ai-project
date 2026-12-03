# Finance Operations: artificial replay benchmark

Run from a checkout:

```
node prototypes/finance-operations/benchmark/demo.mjs
node --test prototypes/finance-operations/benchmark/benchmark.test.mjs
```

The seeded generator authors 256 artificial cases across 16 scenario families and independently specifies the expected verdict for each. It varies amounts, currency and vendors without storing production inputs. The runner checks invoice status, residual, reason codes, candidate identity and rejection outcomes. The cases are intentionally constructed examples, not an external evaluation or accuracy estimate for real financial data.

The adapter protects the existing explicit-reference matcher with vendor, currency and purchase-order equality. Missing references can propose same-vendor/currency/PO/amount candidates for review. An unknown explicit reference can propose only candidates satisfying the same constraints and differing by one insertion, deletion or substitution. It never applies any candidate. Ties remain ambiguous, and the output shows up to five stable candidate IDs while counting all candidates. An otherwise exact invoice with a held explicitly linked payment remains in review. Duplicate IDs fail closed. The reports preserve payment/invoice references and rule reasons but do not approve, send or post anything. Use only authorized single-ledger data in any future integration and keep Work Relay approval separate.

## Open the local demo

From the repository root, run `python3 -m http.server 8765 --bind 127.0.0.1`, then open `http://127.0.0.1:8765/prototypes/finance-operations/benchmark/demo.html`. The demo recomputes the benchmark locally, shows a trace for each scenario family and has no uploads, credentials, write actions, or external dependencies. Do not expose the server publicly.
