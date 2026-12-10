"""Run only against a disposable clone of the founder evidence scheduling CI database."""
import json
import os
from pathlib import Path
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor

from swapnil_ai_labs.forty_profiles import PROFILES

DB = "sal_claim_race"
W = "33333333-3333-3333-3333-333333333333"
NEIGHBOR = "44444444-4444-4444-4444-444444444444"
PSQL = ["psql", "-XqAt", "-d", DB, "-v", "ON_ERROR_STOP=1"]
WORKER = "SET SESSION AUTHORIZATION sal_hourly_worker;"
CLAIM = "SELECT sal_ops.claim_github_evidence_job();"


def sql(query, application="claim-race-observer"):
    result = subprocess.run(
        PSQL, input=query, text=True, capture_output=True, check=False, timeout=25,
        env={**os.environ, "PGAPPNAME": application, "PGOPTIONS": "-c statement_timeout=20000"},
    )
    if result.returncode:
        raise RuntimeError(result.stderr)
    return result.stdout.strip()


def main():
    profiles = {category: spec.checks for category, spec in PROFILES.items()}
    assert len(profiles) == 40
    subprocess.run(
        [*PSQL, "-v", "profiles=" + json.dumps(profiles), "-f",
         str(Path(__file__).with_name("test_forty_profile_claim_fixture.sql"))], check=True
    )
    # Hold the actual admission row until both independent scoped worker sessions
    # are blocked inside the claim. Wall-clock launch order cannot mimic contention.
    with subprocess.Popen(PSQL, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as holder:
        holder.stdin.write(f"BEGIN; SELECT 1 FROM sal_ops.job_limits WHERE workspace_id='{W}' FOR UPDATE;\n")
        holder.stdin.flush()
        assert holder.stdout.readline().strip() == "1"
        with ThreadPoolExecutor(2) as threads:
            futures = [threads.submit(sql, WORKER + CLAIM, "claim-race-worker") for _ in range(2)]
            try:
                deadline = time.monotonic() + 10
                while sql("SELECT count(*) FROM pg_stat_activity WHERE application_name='claim-race-worker'"
                          " AND wait_event_type='Lock'") != "2":
                    if time.monotonic() >= deadline:
                        raise AssertionError("both workers must overlap inside the admission lock")
                    time.sleep(0.05)
            finally:
                holder.stdin.write("COMMIT;\n")
                holder.stdin.close()
            outputs = [future.result() for future in futures]
    assert outputs.count("") == 1, outputs
    lease = json.loads(next(value for value in outputs if value))
    assert lease["category"] == "engineering"
    job, old_lease = lease["id"], lease["lease_id"]
    assert sql(f"SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id='{W}'") == "1"
    assert sql(f"SELECT count(*) FROM sal_ops.service_rolling_attempts WHERE workspace_id='{W}'"
               f" AND job_id='{job}' AND lease_id='{old_lease}' AND attempt=1") == "1"

    # Recover the expired lease, then re-admit its retry when backoff elapses.
    sql(f"UPDATE sal_ops.jobs SET lease_until=now()-interval '1 second' WHERE id='{job}';"
        f"UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id='{W}' AND category='quality'")
    assert sql(WORKER + CLAIM) == ""
    assert sql(f"SELECT count(*) FROM sal_ops.job_events WHERE job_id='{job}' AND event='evidence_attempt_failure'"
               " AND detail->>'reason'='lease_expired' AND detail->>'attempt'='1'") == "1"
    sql(f"UPDATE sal_ops.jobs SET available_at=now()-interval '1 second' WHERE id='{job}'")
    retry = json.loads(sql(WORKER + CLAIM))
    assert retry["id"] == job and retry["lease_id"] != old_lease
    assert sql(WORKER + f"SELECT sal_ops.finish_evidence_job('{job}','{old_lease}',NULL)") == "f"
    assert sql(WORKER + f"SELECT sal_ops.finish_evidence_job('{job}','{retry['lease_id']}',NULL)") == "t"

    sql(f"UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id='{W}' AND category='quality'")
    assert sql(WORKER + CLAIM) == ""  # rolling budget exhausted, concurrency available
    assert sql(f"SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id='{W}'") == "2"
    assert sql(f"SELECT count(*) FROM sal_ops.jobs WHERE workspace_id='{W}' AND attempts=0") == "39"
    assert sql(f"SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id='{NEIGHBOR}'") == "0"
    assert sql(f"SELECT count(*) FROM sal_ops.jobs WHERE workspace_id='{NEIGHBOR}' AND state='queued' AND attempts=0") == "1"
    print("40 profiles, two contending workers, single lease, bounded retry, stale lease denial and tenant isolation passed")


if __name__ == "__main__":
    main()
