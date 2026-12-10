"""Offline evidence gate; never sends mail or calls a network service."""
import argparse
import json
import re
from urllib.parse import urlparse

GENERIC = {"info", "hello", "contact", "sales", "support", "team", "founders", "admin", "office", "marketing", "business", "enquiries", "inquiries", "partnerships", "jobs", "careers", "privacy", "press"}
EXCLUDED = {"pakistan", "bangladesh", "china", "nepal", "bhutan", "hong kong", "macao", "macau"}
REQUIRED = ("company", "website", "country", "person", "role", "email", "role_source_url", "email_source_url", "signal", "signal_source_url", "offer", "observed_at")
def url_ok(value):
    try:
        u = urlparse(value)
        return u.scheme == "https" and bool(u.hostname) and not u.username and not u.password
    except (TypeError, ValueError):
        return False

def gate(lead, suppressed, seen):
    reasons = []
    for key in REQUIRED:
        if not isinstance(lead.get(key), str) or not lead[key].strip():
            reasons.append("missing:" + key)
    for key in ("website", "role_source_url", "email_source_url", "signal_source_url"):
        if not url_ok(lead.get(key, "")):
            reasons.append("invalid_url:" + key)
    email = str(lead.get("email", "")).strip().lower()
    local, _, domain = email.partition("@")
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
        reasons.append("invalid_email")
    if re.split(r"[.+_-]", local)[0] in GENERIC:
        reasons.append("generic_alias")
    if str(lead.get("country", "")).strip().lower() in EXCLUDED:
        reasons.append("excluded_market")
    website = lead.get("website", "")
    company_domain = urlparse(website).hostname if url_ok(website) else ""
    company_domain = (company_domain or "").removeprefix("www.").lower()
    if not company_domain or not (domain == company_domain or domain.endswith("." + company_domain) or company_domain.endswith("." + domain)):
        reasons.append("work_domain_not_matched")
    if any(email == item or domain == item or domain.endswith("." + item) or company_domain == item or company_domain.endswith("." + item) for item in suppressed):
        reasons.append("suppressed")
    if email in seen or company_domain in seen or domain in seen:
        reasons.append("duplicate")
    for key in ("first_party_email_confirmed", "current_role_confirmed", "signal_confirmed"):
        if lead.get(key) is not True:
            reasons.append("unconfirmed:" + key)
    score = lead.get("fit_score")
    if type(score) is not int or not 80 <= score <= 100:
        reasons.append("fit_below_threshold")
    if lead.get("mailbox_status") != "verified":
        reasons.append("mailbox_not_verified")
    if lead.get("compliance_status") != "cleared":
        reasons.append("compliance_not_cleared")
    if lead.get("history_checked") is not True:
        reasons.append("history_unchecked")
    # A review-ready lead is never authorization to send. Evidence flags are
    # supplied by an authorized reviewer; this validator cannot authenticate them.
    if not reasons:
        seen.update((email, domain, company_domain))
    return {"status": "review_ready" if not reasons else "held", "reasons": reasons, "send_authorized": False}

def main():
    p = argparse.ArgumentParser()
    p.add_argument("input", help="Private JSONL evidence records")
    p.add_argument("--suppression", required=True, help="Private JSON array of suppressed addresses/domains")
    p.add_argument("--history", required=True, help="Private JSON array of contacted addresses/domains")
    args = p.parse_args()
    with open(args.suppression, encoding="utf-8") as f:
        suppressed = {str(s).strip().lower() for s in json.load(f)}
    with open(args.history, encoding="utf-8") as f:
        seen = {str(s).strip().lower() for s in json.load(f)}
    with open(args.input, encoding="utf-8") as f:
        for line in f:
            if line.strip():
                lead = json.loads(line)
                print(json.dumps({**lead, **gate(lead, suppressed, seen)}, ensure_ascii=False))
if __name__ == "__main__":
    main()
