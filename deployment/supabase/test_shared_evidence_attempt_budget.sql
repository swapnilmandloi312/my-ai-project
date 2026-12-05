-- Disposable queue fixture only.
BEGIN;
UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
WHERE state IN ('pending','queued','running');
UPDATE sal_ops.job_limits SET stopped=false,attempts_used=0,attempt_limit=8
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
UPDATE sal_ops.agent_controls SET paused=false
WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND category='engineering';
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['engineering','quality'],now()+interval '1 day',8);
INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
VALUES('11111111-1111-1111-1111-111111111111',1,2,1,now()+interval '1 day');
INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['engineering','quality'],now()-interval '1 day',
 now()+interval '1 day',3,1,2,1);
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state,created_at)
SELECT '11111111-1111-1111-1111-111111111111','engineering','shared-budget-'||n,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 jsonb_build_object('source_revision',repeat('a',40)),'git_revision','queued',now()+n*interval '1 second'
FROM generate_series(1,2) AS n;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_github_evidence_job() IS NULL
 THEN RAISE EXCEPTION 'approved evidence cannot start within its shared budget'; END IF;
 IF sal_ops.claim_github_evidence_job() IS NOT NULL
 THEN RAISE EXCEPTION 'approved evidence bypassed hourly or concurrency cap'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

DO $$ BEGIN
 IF NOT EXISTS (
  SELECT FROM sal_ops.service_rolling_attempts a JOIN sal_ops.jobs j ON j.id=a.job_id
  WHERE j.request_key='shared-budget-1' AND a.attempt=1 AND a.lease_id=j.lease_id
    AND j.state='running' AND j.service_policy_id IS NULL
 ) OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id='11111111-1111-1111-1111-111111111111')<>1
 THEN RAISE EXCEPTION 'approved reservation was not recorded exactly once'; END IF;
END $$;
UPDATE sal_ops.service_rolling_attempts SET claimed_at=now()-interval '2 hours'
WHERE job_id=(SELECT id FROM sal_ops.jobs WHERE request_key='shared-budget-1');

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_github_evidence_job() IS NOT NULL
 THEN RAISE EXCEPTION 'active approved lease did not count toward concurrency'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL WHERE request_key='shared-budget-1';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_github_evidence_job() IS NULL
 THEN RAISE EXCEPTION 'approved evidence did not recover after headroom returned'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
