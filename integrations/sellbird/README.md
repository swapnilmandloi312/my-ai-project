# Swapnil AI Labs | Sellbird pilot

Status: configuration and offline evidence gate only; not a running deployment. Upstream [Sellbird](https://github.com/ethanplusai/sellbird) (AGPL-3.0) remains a separate checkout; no upstream source is bundled here. Review license obligations before hosting or distributing modifications.

## Setup (authorized workstation / persistent worker)
1. Review upstream release and pin a reviewed commit. Clone upstream and install per its README (Python 3.11+ and a supported authenticated CLI).
2. Copy `sellbird.local.example.yaml` to upstream `sellbird.local.yaml`; copy `sal_email_rules.md` to upstream `skills/sal_email_rules.md`. Configure the sender locally. Do not publish secrets, live leads, CRM exports or mailbox history.
3. Authenticate Codex/Claude and Gmail using upstream setup. Set up a real address checker without incurring unapproved costs. Source-backed exact work addresses only: inferred email patterns are rejected even when an upstream verifier approves them.
4. Keep email disabled. Use `sellbird signals`, `sellbird discover`, `sellbird profile`, and inspect `sellbird dashboard`. Use authorized public sources and retain company, person, role, published address, signal, offer, observation date and source URLs in private JSONL.
5. Run `python lead_gate.py private-leads.jsonl --suppression private-suppression.json --history private-history.json` and inspect the output privately. Gate is an offline schema/policy check, NOT an independent verifier. Verify all claims and jurisdiction requirements separately. Import only reviewed records using upstream `sellbird import` format.
6. Do not run auto-send or enable another sender while existing Gmail campaigns operate. Reconcile all history, suppression, daily/rolling caps and bounce holds; require explicit founder approval before activating a single sending owner. A lead marked review_ready is not permission to send. Never contact suppressed domains or bypass a failed inbox.
7. Upstream dashboard is local by default, `sellbird dashboard` returns a private unlock link. Never expose it publicly or commit the unlock token. Mobile access needs a separately authenticated private deployment.

## Acceptance checks
Run `cd integrations/sellbird && python -m unittest -v`. Before live activation require real source-linked lead evidence, confirmed work-address verification, jurisdiction-specific permission and postal-address requirements where applicable, shared history check, approved outbox, single sending owner, real Gmail receipt, and reply/opt-out synchronization. No paid provider or additional spend without approval.

## Founder-visible record
For each lead keep private: company website, person/role source, email publication URL, buying signal URL, date, fit score, verification state, compliance state, draft and Gmail thread URL (only after actual send), reply, meeting, proposal, stage and next action. No real lead records belong in this public repo. The dashboard is not yet integrated with Founder Control Center.
