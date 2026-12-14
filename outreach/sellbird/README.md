# Swapnil AI Labs outbound workspace

This project configures [Sellbird v0.5.0](https://github.com/ethanplusai/sellbird/tree/v0.5.0) to sell workflow implementation using the [Swapnil AI Labs website](https://swapnilailabs.netlify.app/) and this repository as proof of work. The pitch is a company-specific pilot backed by our experience building an operating system with 40 registered agent profiles, approvals, retries, execution evidence and a founder dashboard.

## Start a local workspace

Run from the root of this repository. Use a separate Sellbird checkout so it has its own data and outbox.

```bash
git clone --branch v0.5.0 --depth 1 https://github.com/ethanplusai/sellbird.git ../swapnil-outreach-sellbird
bash outreach/sellbird/install.sh ../swapnil-outreach-sellbird
cd ../swapnil-outreach-sellbird
python3.13 -m venv .venv
source .venv/bin/activate
python -m pip install -e .
python -c 'from sellbird.config import load_config; c = load_config(); assert c.channels.email.require_approval; print(c.product.name)'
sellbird dashboard
```

Authenticate the Codex CLI locally and connect Gmail in Sellbird and configure the sender identity and postal address in the local setup before approving sends. Keep credentials in Sellbird's local setup. The campaign profile replaces the generic site-training step. From the checkout, use `sellbird signals --confirm free` to confirm the signals, `sellbird discover` to seed candidates, and `sellbird run` to process them. Default discovery depends on local business listing coverage. Review the source and company fit before approving a draft, especially for SaaS firms. The [Sellbird README](https://github.com/ethanplusai/sellbird/blob/v0.5.0/README.md) documents the dashboard and optional providers.

The profile starts at five messages per day with one message per prospect and approval required. Before approving a batch, check existing Gmail threads and campaign opt-outs so concurrent outreach doesn't duplicate a contact or exceed the shared daily cap. The bundled suppression list seeds the three domains contacted in the initial conversation. Keep it updated in local settings as you reconcile existing outreach.

The workspace uses upstream Sellbird as a separate application. Its upstream license and notices are in the upstream checkout.
