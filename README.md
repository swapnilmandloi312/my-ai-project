<p align="center">
  <img src="docs/assets/product-banner.svg" alt="Swapnil AI Labs — Autonomous Business Operating System" width="100%">
</p>

# Swapnil AI Labs — Autonomous Business Operating System

**Build a digital workforce that can carry out business workflows, verify its work and escalate decisions to people when needed.**

[![License: MIT](https://img.shields.io/badge/License-MIT-0f766e.svg)](LICENSE)
[![Python 3.11+](https://img.shields.io/badge/Python-3.11%2B-2563eb.svg)](pyproject.toml)
[![Stage: controlled pilot](https://img.shields.io/badge/Stage-Controlled%20pilot%20development-475569.svg)](#where-we-are-today)

[Website](https://swapnilailabs.netlify.app/) · [How it works](#how-it-works) · [Try a demo](#try-it-locally) · [Engineering evidence](#engineering-and-research) · [Work with us](#work-with-us)

## What are we building?

Most AI assistants answer questions. Most automations execute a predefined sequence. Swapnil AI Labs is developing a system that combines specialized AI workers, durable task execution, controlled access to business tools and independently checked results.

Think of it as a digital operations team: you define the business objective, the system proposes and assigns tasks, approved workers gather evidence and produce outputs, and a separate review process checks the results. People retain control over permissions, sensitive decisions and spending.

The ambition is to make useful work continue without the founder having to write a new prompt for every task. Full end-to-end autonomy is still being validated.

## What could this do for a business?

| Business area | Example workflow | Intended value |
| --- | --- | --- |
| Sales and growth | Research prospects, prepare qualified outreach, route proposals for review | Less manual prospecting |
| Finance and operations | Reconcile records, surface exceptions, assemble review evidence | Faster, traceable operational review |
| Engineering | Review code changes, collect CI evidence, identify blocked work | Better visibility into delivery |
| Market intelligence | Compare public data, monitor relevant indicators, prepare evidence briefs | More informed decisions |
| Customer operations | Prioritize support cases and summarize account risks from approved sources | Consistent follow-through |

These are representative use cases, not claims that every integration is deployed. Customer-facing, financial and external actions require appropriate permissions, validation and human approval.

## How it works

![Target architecture: founder objective, CEO coordinator, scheduler, scoped workers, independent verification, company memory and human governance](docs/assets/operating-model.svg)

1. **Define an objective.** A founder or authorized operator specifies the desired business outcome.
2. **Plan the work.** A coordinating service proposes tasks and departmental assignments.
3. **Dispatch safely.** A persistent scheduler checks dependencies, permissions, availability and budget.
4. **Execute.** Specialized workers use explicitly allowed tools and store their outputs.
5. **Verify.** Independent checks compare deliverables with the underlying evidence.
6. **Learn from results.** Persistent company memory supports subsequent tasks and decisions.

The diagram describes the target architecture. Some parts run in the internal environment today; the full closed-loop workflow and wider departmental coverage remain acceptance gates.

## Where we are today

**Development stage: internal controlled production validation; external pilot preparation.**

Dated engineering checkpoint — 6 December 2026 (IST):

| Capability | Status at checkpoint |
| --- | --- |
| Registered agent categories | 40 |
| Categories with recurring independently verified scheduled evidence | 13 of 40 |
| Scoped scheduled execution and evidence storage | Operational for the accepted categories |
| CEO coordination | One approved live execution demonstrated; recurring end-to-end orchestration not yet verified |
| Client deployment | External design-partner pilot and independent security review pending |

These are dated internal acceptance figures, not a live status feed, a count of autonomous employees, customer traction or a security certification. A recurring category requires evidence from at least two independent scheduled executions; one-time jobs, local demos and synthetic fixtures do not count.

See the public [engineering tracker](https://github.com/swapnilmandloi312/my-ai-project/issues/3) and [workflow history](https://github.com/swapnilmandloi312/my-ai-project/actions). Private operational evidence and controls are available only to authorized users. The [Founder Control Center](https://swapnil-ai-labs-control-center.vercel.app/cloud) is an internal interface, not a public demo.

## Try it locally

The local demos are designed for evaluation with synthetic data. No production credentials or paid model provider is required for the commands below. Python 3.11+ is required.

```bash
git clone https://github.com/swapnilmandloi312/my-ai-project.git
cd my-ai-project
python -m swapnil_ai_labs.relay_demo
```

Work Relay demonstrates four synthetic departments, authenticated loopback HTTP, evidence and approval checks, restart persistence and local audit verification. See the [quickstart](docs/RELAY_QUICKSTART.md) for details and limitations.

Other runnable examples:

```bash
python -m swapnil_ai_labs.demo
python -m swapnil_ai_labs.goal_agent_demo
python -m swapnil_ai_labs.engineering_demo
python -m unittest -v test_agent_language.py
python -m unittest discover -v -s tests
python research/verify_evidence.py
```

Local examples and tests do not establish hosted production acceptance.

## Explore the repository

| Directory | Purpose |
| --- | --- |
| [swapnil_ai_labs/](swapnil_ai_labs/) | Core worker, goal, evidence and coordination implementations |
| [control-center/](control-center/) | Founder-facing operational interface |
| [deployment/](deployment/) | Hosted runtime, database migrations and deployment contracts |
| [secure_service/](secure_service/) | Experimental authenticated read-only service |
| [intelligence/](intelligence/) | Context, memory, routing and intelligence research components |
| [integrations/](integrations/) | Reference integration and pilot examples |
| [research/](research/) | Reproducible experiments and recorded evidence |
| [portfolio/](portfolio/) | Strategic initiatives and acceptance requirements |
| [commercial_ops/](commercial_ops/) | Commercial operations tooling |
| [docs/](docs/) | Architecture, security, operational guidance and design decisions |
| [website/](website/) | Public-facing website source |

## Engineering and research

Our technical foundation is the [Trusted Intelligence Runtime](docs/TRUSTED_INTELLIGENCE_RUNTIME.md): host-controlled authority, constrained proposals and verifiable tool execution.

- **System architecture:** [Platform architecture](docs/PLATFORM_ARCHITECTURE.md) · [Durable goal operations](docs/DURABLE_GOAL_OPERATIONS.md) · [Intent, authority and evidence](docs/INTENT_AUTHORITY_AND_EVIDENCE.md)
- **Research:** [Research report](research/REPORT.md) · [Reproducibility](research/REPRODUCIBILITY.md) · [Research standard](docs/RESEARCH_STANDARD.md)
- **Security:** [Security policy](SECURITY.md) · [Threat model](docs/THREAT_MODEL.md) · [Acceptance](docs/SECURITY_ACCEPTANCE.md)
- **Development:** [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Release policy](docs/RELEASE_POLICY.md)
- **Earlier milestones:** [Archived original project overview](https://github.com/swapnilmandloi312/my-ai-project/blob/4b866abbc80ebd125dcf96d34e29e038a41107be/README.md) retains the prior release-by-release research narrative.

The published research includes authored fixtures and exploratory experiments. We do not claim independent benchmark superiority, production certification or validated general-purpose autonomy.

## Safety by design

The intended runtime keeps permissions separate from planning. An agent cannot grant itself authority. Execution is bounded by scoped approvals, job leases, retry limits, spend controls, an emergency stop and durable evidence. Independent review and deployment gates remain important even where an individual component is already operational.

Do not deploy this research project with sensitive customer data or regulated workflows without a validated deployment, appropriate security and privacy reviews, and explicit authorization. Report vulnerabilities via [SECURITY.md](SECURITY.md).

## Work with us

We are interested in design partners who want to explore controlled, measurable AI automation for a specific business problem. A proposed engagement starts with one bounded workflow, agreed success criteria, approved data sources and reviewable results—not a promise to replace an entire company overnight.

[Visit Swapnil AI Labs](https://swapnilailabs.netlify.app/) · [Explore business use cases](docs/USE_CASES.md) · [Read the commercial pilot proposal](distribution/COMMERCIAL_PILOT.md)

## License

Public source is released under the [MIT license](LICENSE). Third-party materials retain their own terms; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

<p align="center"><strong>Swapnil AI Labs</strong><br>Building intelligence people can trust.</p>
