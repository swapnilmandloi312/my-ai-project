# Commercial operating strategy · 18 December 2026

## One constraint

Test whether US n8n delivery agencies can identify a recent inbound request that fell between a form and an accountable CRM owner. Require an actual incident or engineering backlog, authorized buyer, measurable baseline and agreed next step. No evidence means research only. An invitation to create content is separate from a buying signal.

Solutions sells a scoped intake sprint. Partners supplies the same implementation through the agency. Academy teaches the checks free. Products stays dormant until independent buyers repeatedly pay for the same capability. Reuse commercial_ops, private operating memory and sales records. No new scheduler, public CRM endpoint or paid community.

## Segment hypotheses, not survey results

Score 1–5, high is favorable. Columns in order are pain severity, frequency, financial exposure, access, willingness to pay, build ease, security ease, speed, margin and repeat potential. Equal weights are provisional.

|Segment|Ratings|Total|
|---|---|---|
|US n8n delivery agencies with client backlog|4 5 4 4 3 5 4 5 4 5|43|
|General AI consultants|4 4 4 3 3 4 3 4 4 4|37|
|Small B2B service firms|3 4 3 4 2 4 3 4 3 3|33|
|Established consultancies|4 4 5 2 4 2 2 2 3 5|33|

A shared stack lowers mapping effort and permits handoff to another builder. Willingness to pay and prevalence remain unknown. Hold geography fixed until one US cohort has evidence. Canada, UK and Australia follow separately.

## Experiment register

|ID and owner|Hypothesis and supporting evidence|Target and method|Decision rule|Additional cost|Outcome and decision|
|---|---|---|---|---|---|
|01 market_research|Handoffs fail often enough to justify a sprint. Portfolio demonstrates ability only.|First five opted-in US agency operators. Ask for the last incident, frequency, current fix, impact and purchasing path.|Continue if at least three describe a recent incident and two request scoping. Revise for one or two incidents. Stop at zero.|₹0|No completed interviews recorded here. Continue discovery only.|
|02 sales_ops|A bounded implementation is worth paying for. No validated price.|Same segment after 01. Present one founder-approved scope and price to three qualified buyers.|One signed and collected pilot permits delivery testing. Revise scope for repeated objections. Stop after three explicit declines pending review.|₹0|Not started. Hold.|
|03 customer_success|The pilot reduces unassigned requests. Synthetic replay is not field evidence.|With approval compare matched baseline and post-release weeks, record volume and exception reasons.|Continue only on owner acceptance, improvement and no unsafe writes. Roll back on data loss or unauthorized action.|₹0|Not started. Hold.|

Weekly, name one constraint and attach dated sources, exact buyer language and counterevidence privately. No invented interviews. In 30 days aim for 20 qualified conversations and a paid pilot. Days 31–90 standardize profitable accepted work, evaluate monitored support on actual incident frequency. Keep acquisition warning stops, stricter limits, consent, independent review and zero spend in force.

## Shared measurement

Keep customer data and evidence references private. Reconcile one opportunity ID across inquiry, permission, qualification, held call, proposal, signature, cash, acceptance, direct costs and renewal. Require evidence per transition. Document losses without automatic retries. Count each opportunity once per stage in a defined cohort. Report qualified-to-paid as paid qualified accounts divided by qualified accounts. CAC uses acquisition costs divided by new payers. Use signed recurring service fees for active MRR. Pipeline excludes closed work. No denominator or incomplete coverage means unknown.

Use the existing authenticated business overview. Optional commercial[metric][actual|estimate|target|forecast] entries require value, unit, period and source reference. Only a reviewed server-side adapter may populate actuals. Cash requires settled payment evidence net of refunds. Delivered gross profit requires accepted earned revenue less complete direct delivery costs including labor and vendor usage in the same currency and period. Margin divides by earned revenue. Keep collection timing separate. Never infer financial results from jobs.

## Preview and release

Run python3 website/commercial/build.py in repo root. Only preview-v3 is generated. Test with node website/commercial/check.cjs using the existing browser CI dependencies. Do not replace the current research build. Preserve existing links, research and app paths when reconciling the actual website source. Confirm booking manually until a verified inbox and calendar adapter is approved. Browser events contain event and path only. No claim of receipt or analytics ingestion.

Before migration verify registrar status, authoritative zone export, DNSSEC, current A/AAAA/ALIAS/CNAME, TTL, CAA, MX, TXT including SPF, DKIM selectors, DMARC and verification tokens. Identify live Netlify site ID, source, publish directory, current deploy and rollback ID. Stage a preview there. After independent approval, attach apex and www to that same site, choose apex primary, copy only the exact current site-provided apex and www targets. No NS or mail changes. Stop on a conflict. Verify authoritative and independent resolvers, unchanged mail records, certificate SANs for both hosts, HTTP to HTTPS, a single www to apex redirect preserving path and query, all 11 pages, legacy links, and consent flow. On failure restore recorded web records and previous deploy. Recheck TLS and email. See [external DNS](https://docs.netlify.com/manage/domains/configure-domains/configure-external-dns/).
