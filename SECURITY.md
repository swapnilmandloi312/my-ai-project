# Security policy and scope

Swapnil AI Labs contains experimental offline components, scoped read-only service prototypes and a controlled internal operations runtime. These components have different assurance levels; source publication or a passing CI job is not production security certification.

## Deployment boundaries

- The offline research and demo components are for synthetic or explicitly authorized non-sensitive inputs.
- Internal operations workers use bounded approvals, scoped identities, leases, execution limits, audit records and independent evidence checks. The existence of a route does not authorize it.
- Do not expose development services publicly, connect customer systems, process sensitive or regulated records, or enable financial or external side effects without separate authorization and validated controls.
- Model proposals and external content are untrusted. Privileged actions require independent trusted-host authorization.
- Keep emergency stop, revocation, tenant isolation, spending limits and release review intact. Never expand permissions to resolve a failed job.

For technical boundaries, see [threat model](docs/THREAT_MODEL.md), [security acceptance](docs/SECURITY_ACCEPTANCE.md), [operational SOP](docs/PRODUCTION_SOP.md) and [release policy](docs/RELEASE_POLICY.md). Those documents describe their respective reference implementations and must not be read as certification of the whole platform.

## Reporting a vulnerability

Use the repository's private vulnerability reporting feature if available. Otherwise request a private contact channel from the maintainers without disclosing exploit details in a public issue. For non-sensitive bugs, provide a synthetic reproduction, affected revision and observed behavior.

Never post passwords, tokens, private job identifiers, personal data, customer records or confidential logs in GitHub issues, pull requests, CI artifacts or screenshots. Do not test against live infrastructure without explicit authorization. Do not publish a sensitive finding before coordinated remediation.
