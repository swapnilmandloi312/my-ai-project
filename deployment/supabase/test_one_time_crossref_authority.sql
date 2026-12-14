-- Uses the existing disposable Research readiness workspace.
BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 actor constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
BEGIN
 IF has_function_privilege('sal_hourly_worker','sal_ops.one_time_crossref_authority(sal_ops.jobs)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.claim_crossref_evidence_job()','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected access'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+3 WHERE workspace_id=w;
 UPDATE sal_ops.activation_envelopes SET max_total_attempts=100 WHERE workspace_id=w;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='research';
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,service_policy_id,evidence,delivery_tool,state,created_at)
 SELECT w,'research','older-service',p.id,j.evidence,'crossref_doi','queued',now()-interval '1 day'
 FROM sal_ops.service_evidence_policies p JOIN sal_ops.jobs j ON j.id=p.template_id
 WHERE p.workspace_id=w AND j.category='research' LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'no service fixture'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'research','one-time-fixture',actor,actor,'{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','queued');
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
BEGIN
 IF to_regprocedure('sal_ops.one_time_crossref_authority(sal_ops.jobs)') IS NULL
 OR sal_ops.claim_crossref_evidence_job() IS NULL THEN RAISE EXCEPTION 'one-time claim unavailable'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM sal_ops.jobs j JOIN sal_ops.service_rolling_attempts a
    ON a.job_id=j.id AND a.lease_id=j.lease_id
    WHERE j.request_key='one-time-fixture' AND j.attempts=1 AND j.state='running')
 OR NOT EXISTS(SELECT FROM sal_ops.jobs WHERE request_key='older-service' AND state='queued' AND attempts=0)
 THEN RAISE EXCEPTION 'one-time work was not exclusively metered'; END IF;
END $$;
UPDATE sal_ops.jobs SET lease_until=now()-interval '1 second' WHERE request_key='one-time-fixture';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_crossref_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'retry not deferred'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM sal_ops.jobs WHERE request_key='one-time-fixture' AND state='queued'
    AND attempts=1 AND available_at>now()) THEN RAISE EXCEPTION 'missing backoff'; END IF;
END $$;
ROLLBACK;
