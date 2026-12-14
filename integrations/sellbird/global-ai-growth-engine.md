# Global AI Growth Engine — Swapnil AI Labs

Status: implementation specification; not a live sender or deployed dashboard.

## Discovery
Rotate North America, Europe, Asia-Pacific, Middle East, South America and Africa. Follow approved geography constraints. Discover companies using official investor/company funding announcements, product launches, acquisitions, hiring pages, YC company directory, Hugging Face organization/model cards, GitHub releases, research papers and official event partnership or speaker calls. Secondary reports are discovery signals only. Target AI products, AI adopters, seed/Series A/B/C, acquired ventures, AI infrastructure/hosting, research commercialization, agencies and enterprise AI teams. Up to 299 company opportunities per day is an aspirational research/triage capacity, not a send quota.

## Pipeline contract
Discover → source corroboration → opportunity score → relevant named decision-maker role → permission/contact-purpose check → private CRM dedup/suppression → review → authorized Gmail dispatch → receipt → reply triage → consented follow-up → meeting/proposal/won.

Score out of 100: dated business signal 30; service fit 25; budget evidence 20; relevant decision authority 15; timing 10. Threshold 80 for review, not permission to send. Use official business contact routes only when contact is invited for the specific purpose. Gmail prohibits unsolicited commercial mail. Keep existing shared 20-per-rolling-24-hour safety ceiling, five-per-eligible-hour maximum, no duplicate senders, no generic support aliases, no inferred addresses, no new spending, jurisdiction and provider-policy checks, opt-out suppression, recipient business hours, stop on delivery warnings. Only consented or invited communication may be sent. Do not treat model-card authorship or a public email as permission.

## Message rules
Specific truthful subject, typically 3–7 words. 40–65 words or up to 100 when context warrants. Reference one dated evidence point and one concrete service offer, then a simple question. No invented outcomes, familiarity or metrics. Follow up only within consented scope; stop on opt-out or refusal. Record actual receipt and distinguish automated replies from genuine interest.

## Existing components
Reuse the private sales ledger and suppression store, existing Gmail campaign, and founder-only sales dashboard in this draft PR. Keep actual contacts, messages and OAuth material out of GitHub. Sellbird is a separately reviewed AGPL-3.0 upstream dependency; no production installation or sender cutover is implied. No second sender.

## Acceptance gates
- Dashboard authenticated, unauthorized access denied, no private data in public assets.
- Filters: country/region, signal, role, stage, verification, fit score; links to evidence and actual Gmail receipts; status and next action visible.
- Metrics: unique opportunities, held, eligible, sent, human replies, opted out, meetings, won; no inferred delivery or fictitious values.
- Every run records timestamps, source-backed research, actual sends and blockers; no_update is not success.
- Verify exact-head CI, independent review, production deploy and founder login before publishing the stable bookmark.
- Any increased sending volume requires a permissible consented audience, account/provider compliance and explicit approved operational limits; never automate mass unsolicited outreach.
