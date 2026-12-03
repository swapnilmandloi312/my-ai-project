"""Offline first-party signal to internal proposal. This module cannot send or fetch."""
import argparse
import hashlib
import ipaddress
import json
import re
from datetime import date
from math import isfinite
from pathlib import Path
from urllib.parse import urlsplit

OFFERS = {
    "customer_onboarding": ("A growing onboarding workflow may still depend on manual handoffs.",
        "Convert approved intake into an owner, checklist and overdue alert in a read-only or sandbox workflow.",
        "Share of approved test intakes with exactly one owner and complete checklist"),
    "sales_operations": ("Multiple intake paths may create duplicate records or stale handoffs.",
        "Replay approved inquiries into a sandbox deduplication and owner-assignment workflow.",
        "Share of approved test inquiries with one record, one owner and traceable escalation"),
    "finance_operations": ("Manual reconciliation may leave exceptions without traceable evidence.",
        "Run a read-only reconciliation pilot against approved non-sensitive or labeled demo data.",
        "Share of test exceptions traced to both input records with reviewer disposition"),
    "agent_governance": ("Agent integration work may benefit from explicit authorization and output verification.",
        "Replay approved read-only agent requests against a scoped policy and independent output checks.",
        "Legitimate completion and unauthorized execution reported separately"),
}
DOMAIN = re.compile(r"(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+")
SIGNAL_KINDS = {"hiring", "launch", "documented_workflow"}
MAX_AGE_DAYS = 30


def draft(data, as_of, existing_domains=(), opted_out_domains=()):
    """Render an internal-only proposal; eligibility does not confer send approval."""
    if type(data) is not dict or set(data) != {"company_domain", "workflow", "signal", "value_assumptions"}:
        raise ValueError("unexpected proposal input fields")
    domain = _domain(data["company_domain"])
    workflow = data["workflow"]
    if not isinstance(workflow, str) or workflow not in OFFERS:
        raise ValueError("unknown workflow")
    signal = data["signal"]
    if type(signal) is not dict or set(signal) != {"url", "kind", "observed_on", "observation", "reviewed_first_party"}:
        raise ValueError("unexpected signal fields")
    if not isinstance(signal["kind"], str) or signal["kind"] not in SIGNAL_KINDS:
        raise ValueError("unknown signal kind")
    url = _first_party_url(signal["url"], domain)
    when = _iso_date(signal["observed_on"])
    if not isinstance(as_of, date) or when > as_of:
        raise ValueError("signal cannot be dated in the future")
    observation = _public_note(signal["observation"])
    if type(signal["reviewed_first_party"]) is not bool:
        raise ValueError("first-party observation review must be explicit")
    value = _estimate(data["value_assumptions"])
    reasons = []
    if domain in {_domain(x) for x in opted_out_domains}:
        reasons.append("domain_opted_out")
    if domain in {_domain(x) for x in existing_domains}:
        reasons.append("domain_already_in_pipeline")
    if (as_of - when).days > MAX_AGE_DAYS:
        reasons.append("signal_needs_refresh")
    if not signal["reviewed_first_party"]:
        reasons.append("signal_not_independently_reviewed")
    hypothesis, pilot, measure = OFFERS[workflow]
    # Stable per company and workflow, independent of regenerated dates or evidence.
    proposal_key = hashlib.sha256(f"{domain}|{workflow}".encode()).hexdigest()[:24]
    return {
        "schema_version": 1, "proposal_key": proposal_key, "mode": "internal_draft_only",
        "task_id": "portfolio-solutions-proposal-template", "company_domain": domain,
        "workflow": workflow, "decision": "blocked" if reasons else "ready_for_internal_review",
        "reasons": reasons, "evidence": {"url": url, "kind": signal["kind"],
            "observed_on": when.isoformat(), "observation": observation,
            "reviewed_first_party": signal["reviewed_first_party"]},
        "pain_hypothesis": hypothesis, "pilot": pilot,
        "measurement": {"metric": measure, "baseline": "Measure before intervention; not yet known.",
            "independent_review": True},
        "rollback": "Stop the pilot, revoke temporary access, and preserve original records unchanged.",
        "value": value,
        "handoff": {"existing_channel": "Sellbird", "automatic_send": False,
            "requires_current_shared_suppression_check": True, "requires_human_approval": True},
    }


def _domain(raw):
    if not isinstance(raw, str):
        raise ValueError("domain must be a string")
    domain = raw.strip().lower().rstrip(".")
    if not DOMAIN.fullmatch(domain):
        raise ValueError("invalid company domain")
    try:
        ipaddress.ip_address(domain)
    except ValueError:
        return domain
    raise ValueError("company domain must not be an IP")


def _first_party_url(raw, domain):
    if not isinstance(raw, str) or len(raw) > 1000 or not raw.startswith("https://"):
        raise ValueError("expected a public HTTPS source")
    if any(c.isspace() or ord(c) < 32 for c in raw):
        raise ValueError("invalid source URL")
    parts = urlsplit(raw)
    host = parts.hostname
    if not host or (host != domain and not host.endswith("." + domain)) or (
        parts.username is not None or parts.password is not None or parts.port is not None
        or parts.query or parts.fragment
    ):
        raise ValueError("source must use the company domain with no userinfo, port, query or fragment")
    return raw


def _iso_date(raw):
    if not isinstance(raw, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", raw):
        raise ValueError("date must be YYYY-MM-DD")
    return date.fromisoformat(raw)


def _public_note(raw):
    if not isinstance(raw, str) or not raw.strip() or len(raw) > 500 or not raw.isprintable() or "@" in raw:
        raise ValueError("observation must be short printable public text, with no email addresses")
    return raw.strip()


def _estimate(data):
    fields = ("cases_per_month", "manual_minutes_per_case", "automation_share")
    if data is None:
        return {"status": "not_estimated", "reason": "No baseline assumptions provided."}
    if type(data) is not dict or set(data) != set(fields):
        raise ValueError("unexpected value assumption fields")
    for key, maximum in zip(fields, (1_000_000, 1_440, 1)):
        value = data[key]
        if type(value) not in (float, int) or not 0 < value <= maximum or not isfinite(value):
            raise ValueError(f"invalid assumption: {key}")
    hours = data["cases_per_month"] * data["manual_minutes_per_case"] * data["automation_share"] / 60
    return {"status": "hypothetical_not_validated", "input_assumptions": data,
        "potential_hours_per_month": round(hours, 2),
        "excludes": "Implementation and maintenance time, validation, exceptions, and actual adoption.",
        "verified_roi": None}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="local JSON prospect signal with no personal data")
    parser.add_argument("--as-of", required=True, type=_iso_date)
    parser.add_argument("--existing-domain", action="append", default=[])
    parser.add_argument("--opted-out-domain", action="append", default=[])
    args = parser.parse_args(argv)
    try:
        if args.input.stat().st_size > 20_000:
            raise ValueError("proposal input is too large")
        packet = draft(json.loads(args.input.read_text()), args.as_of, args.existing_domain, args.opted_out_domain)
    except (OSError, ValueError) as err:
        parser.error(str(err))
    print(json.dumps(packet, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
