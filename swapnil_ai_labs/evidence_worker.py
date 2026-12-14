"""Run a single approved, leased evidence job using the scoped PostgreSQL login."""

import argparse
import json
import os
import re
from subprocess import TimeoutExpired
from uuid import UUID

from swapnil_ai_labs.cloud_worker import sql
from swapnil_ai_labs.crossref_evidence import bibliography
from swapnil_ai_labs.evidence_tools import encode_deliverable, execute_read_only
from swapnil_ai_labs.model_evaluation import evaluate_forecast
from swapnil_ai_labs.npm_competitive_evidence import package_comparison
from swapnil_ai_labs.world_bank_evidence import indicator_quality, market_indicator


class WorkerStageError(RuntimeError):
    """Fixed diagnostic labels only; never propagate provider or database details."""


_FAILURE_STAGES = frozenset({"claim", "finish", "lease_rejected", "source"})


def failure_stage(exc):
    return str(exc) if isinstance(exc, WorkerStageError) and str(exc) in _FAILURE_STAGES else "unexpected"


def leased_deliverable(job):
    job_id = UUID(job["id"])
    lease = UUID(job["lease_id"])
    source = {
        "workspace_operations": "operations_evidence",
        "developer_docs_manifest": "leased_developer_docs_manifest",
    }[job["tool"]]
    measured = json.loads(sql(f"SELECT coalesce(sal_ops.{source}('{job_id}','{lease}')::text,'null');"))
    if not isinstance(measured, dict):
        raise ValueError("leased source unavailable")
    return {
        "category": job["category"], "tool": job["tool"], "kind": "evidence_review",
        "recorded_evidence": job["evidence"], "requires_review": True,
        "source_evidence": measured,
    }


def crossref_deliverable(job):
    evidence = job["evidence"]
    if job["category"] != "research" or not isinstance(evidence, dict) or set(evidence) != {"doi"}:
        raise ValueError("approved Research DOI required")
    return {
        "category": "research", "tool": "crossref_doi", "kind": "evidence_review",
        "recorded_evidence": evidence, "requires_review": True,
        "source_evidence": bibliography(evidence["doi"]),
    }


def world_bank_deliverable(job):
    evidence = job["evidence"]
    required = {"country", "indicator", "start_year", "end_year"}
    category, reader = {
        "world_bank_indicator": ("market_research", market_indicator),
        "world_bank_quality": ("data_engineering", indicator_quality),
        "world_bank_forecast": ("model_eval", evaluate_forecast),
    }[job["tool"]]
    if job["category"] != category or not isinstance(evidence, dict) or set(evidence) != required:
        raise ValueError("approved World Bank indicator request required")
    return {
        "category": category, "tool": job["tool"], "kind": "evidence_review",
        "recorded_evidence": evidence, "requires_review": True,
        "source_evidence": reader(**evidence),
    }


def npm_deliverable(job):
    evidence = job["evidence"]
    required = {"first_package", "second_package", "start", "end"}
    if job["category"] != "competitive_intelligence" or not isinstance(evidence, dict) or set(evidence) != required:
        raise ValueError("approved npm comparison request required")
    return {
        "category": "competitive_intelligence", "tool": "npm_download_comparison",
        "kind": "evidence_review", "recorded_evidence": evidence, "requires_review": True,
        "source_evidence": package_comparison(**evidence),
    }


def run_one(checkout=None, *, public_github=False, operations=False, crossref=False, world_bank=False, npm=False,
            world_bank_quality=False, model_eval=False, developer_docs=False):
    claim = (
        "SELECT coalesce(sal_ops.claim_github_evidence_job()::text,'null');"
        if public_github else "SELECT coalesce(sal_ops.claim_evidence_job()::text,'null');"
    )
    if operations:
        claim = "SELECT coalesce(sal_ops.claim_operations_evidence_job()::text,'null');"
    if crossref:
        claim = "SELECT coalesce(sal_ops.claim_crossref_evidence_job()::text,'null');"
    if world_bank:
        claim = "SELECT coalesce(sal_ops.claim_world_bank_evidence_job()::text,'null');"
    if npm:
        claim = "SELECT coalesce(sal_ops.claim_npm_evidence_job()::text,'null');"
    if world_bank_quality:
        claim = "SELECT coalesce(sal_ops.claim_world_bank_quality_job()::text,'null');"
    if model_eval:
        claim = "SELECT coalesce(sal_ops.claim_world_bank_forecast_job()::text,'null');"
    if developer_docs:
        claim = "SELECT coalesce(sal_ops.claim_developer_docs_job()::text,'null');"
    run_id = os.environ.get("GITHUB_RUN_ID")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT")
    event = os.environ.get("GITHUB_EVENT_NAME")
    try:
        if public_github and run_id and attempt and event in {"schedule", "workflow_dispatch"}:
            raw = sql(
                "SELECT coalesce(sal_ops.claim_hosted_github_evidence(:'run', :'event')::text,'null');",
                run=f"{run_id}:{attempt}", event=event,
            )
        elif crossref and event == "schedule":
            # Do not fall back to the older RPC before migration 094 is installed.
            raw = sql(
                "SELECT CASE WHEN to_regprocedure('sal_ops.one_time_crossref_authority(sal_ops.jobs)') "
                "IS NOT NULL THEN coalesce(sal_ops.claim_crossref_evidence_job()::text,'null') ELSE 'null' END;"
            )
        elif operations and run_id and attempt and event == "schedule":
            raw = sql(
                "SELECT coalesce(sal_ops.claim_hosted_operations_evidence(:'run')::text,'null');",
                run=f"{run_id}:{attempt}",
            )
        elif developer_docs and event == "schedule":
            if not run_id or not attempt:
                raise ValueError("missing hosted invocation")
            raw = sql(
                "SELECT coalesce(sal_ops.claim_hosted_developer_docs_evidence(:'run')::text,'null');",
                run=f"{run_id}:{attempt}",
            )
        else:
            raw = sql(claim)
        job = json.loads(raw)
    except (RuntimeError, TimeoutExpired, ValueError, KeyError, OSError):
        raise WorkerStageError("claim") from None
    if job is None:
        return "idle"
    try:
        if crossref and job["tool"] != "crossref_doi":
            raise ValueError("unexpected Research route")
        if job["tool"] in {"workspace_operations", "developer_docs_manifest"}:
            result = leased_deliverable(job)
        elif job["tool"] == "crossref_doi":
            result = crossref_deliverable(job)
        elif job["tool"] in {"world_bank_indicator", "world_bank_quality", "world_bank_forecast"}:
            result = world_bank_deliverable(job)
        elif job["tool"] == "npm_download_comparison":
            result = npm_deliverable(job)
        else:
            result = execute_read_only(
                job["category"], job["tool"], job["evidence"], checkout=checkout,
                public_github=public_github,
            )
        body = encode_deliverable(result)
    except (ValueError, TimeoutExpired, OSError):
        body = ""
    except (RuntimeError, KeyError):
        raise WorkerStageError("source") from None
    job_id = UUID(job["id"])
    lease = UUID(job["lease_id"])
    # Encode restricted characters and send evidence over stdin, outside argv.
    encoded = body.encode().hex()
    try:
        accepted = sql(
            f"SELECT sal_ops.finish_evidence_job('{job_id}'::uuid,'{lease}'::uuid,"
            f"NULLIF(convert_from(decode('{encoded}','hex'),'UTF8'),'')::jsonb);"
        )
    except (RuntimeError, TimeoutExpired, ValueError, KeyError, OSError):
        raise WorkerStageError("finish") from None
    if accepted != "t":
        raise WorkerStageError("lease_rejected") from None
    return "stored" if body else "adapter failed"



def run_scheduled_operations(batch):
    """Prefer Operations and Docs. Offer one spare slot to approved DOI work."""
    def run_route(route, **scope):
        try:
            outcome = run_one(**scope)
        except (RuntimeError, TimeoutExpired, ValueError, KeyError, OSError) as exc:
            # Charge a possible attempt even on transport or finish failure.
            # Only a typed, allowlisted stage may be exposed.
            stage = failure_stage(exc)
            suffix = f": {stage}" if stage != "unexpected" else ""
            print(f"scheduled {route} worker failed{suffix}")
            return True, True
        if outcome == "adapter failed":
            print(f"scheduled {route} adapter failed")
        return outcome != "idle", outcome == "adapter failed"

    started, failed = run_route("operations", operations=True)
    available = batch - int(started)
    if available:
        docs_started, docs_failed = run_route("developer_docs", developer_docs=True)
        available -= int(docs_started)
        failed |= docs_failed

    if started:
        for _ in range(available):
            op_started, op_failed = run_route("operations", operations=True)
            failed |= op_failed
            if not op_started:
                break
            available -= 1

    # A failed claim can already have consumed capacity. Never infer spare
    # capacity from an error. Crossref stays on the scoped one-time RPC.
    if (available > 0 and not failed and os.environ.get("GITHUB_EVENT_NAME") == "schedule"
            and re.fullmatch(r"[0-9]{1,20}", os.environ.get("GITHUB_RUN_ID", ""))
            and re.fullmatch(r"[0-9]{1,6}", os.environ.get("GITHUB_RUN_ATTEMPT", ""))
            and "SAL_GITHUB_READ_TOKEN" not in os.environ):
        _, failed = run_route("crossref", crossref=True)
    return failed


def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--checkout")
    source.add_argument("--public-github", action="store_true")
    source.add_argument("--operations", action="store_true")
    source.add_argument("--scheduled-operations", action="store_true")
    source.add_argument("--crossref", action="store_true")
    source.add_argument("--world-bank", action="store_true")
    source.add_argument("--world-bank-quality", action="store_true")
    source.add_argument("--npm", action="store_true")
    source.add_argument("--model-eval", action="store_true")
    source.add_argument("--developer-docs", action="store_true")
    parser.add_argument("--batch", type=int, choices=range(1, 5), default=1)
    args = parser.parse_args()
    if args.scheduled_operations:
        if os.environ.get("GITHUB_EVENT_NAME") != "schedule":
            parser.error("--scheduled-operations requires a scheduled GitHub invocation")
        if run_scheduled_operations(args.batch):
            raise SystemExit("scheduled evidence worker failed")
        print("evidence worker finished")
        return
    failed = False
    try:
        for _ in range(args.batch):
            outcome = run_one(args.checkout, public_github=args.public_github, operations=args.operations,
                              crossref=args.crossref, world_bank=args.world_bank, npm=args.npm,
                              world_bank_quality=args.world_bank_quality, model_eval=args.model_eval,
                              developer_docs=args.developer_docs)
            if outcome == "idle":
                break
            failed |= outcome == "adapter failed"
    except (RuntimeError, TimeoutExpired, ValueError, KeyError, OSError) as exc:
        raise SystemExit(f"evidence worker failed: {failure_stage(exc)}") from None
    if failed:
        raise SystemExit("evidence adapter failed")
    print("evidence worker finished")


if __name__ == "__main__":
    main()
