-- Disposable queue fixture only.
BEGIN;
UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
WHERE state IN ('pending','queued','running');
UPDATE sal_ops.job_limits SET stopped=false,attempts_used=0,attempt_limit=1
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
UPDATE sal_ops.agent_controls SET paused=false
WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND category='engineering';
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
VALUES('11111111-1111-1111-1111-111111111111','engineering','hosted-operations-provenance',
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001','{}','workspace_operations','queued');

DO $$ BEGIN
 IF has_function_privilege('authenticated','sal_ops.claim_hosted_operations_evidence(text)','EXECUTE')
 OR has_function_privilege('sal_job_worker','sal_ops.claim_hosted_operations_evidence(text)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.verified_scheduled_evidence','INSERT')
 THEN RAISE EXCEPTION 'hosted Operations claim privilege boundary failed'; END IF;
END $$;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 BEGIN
  PERFORM sal_ops.claim_hosted_operations_evidence('bad-run');
  RAISE EXCEPTION 'accepted malformed GitHub run identity';
 EXCEPTION WHEN invalid_parameter_value THEN NULL;
 END;
 IF sal_ops.claim_hosted_operations_evidence('123:2') IS NULL
 THEN RAISE EXCEPTION 'approved Operations job was not claimed'; END IF;
 IF sal_ops.claim_hosted_operations_evidence('123:2') IS NOT NULL
 THEN RAISE EXCEPTION 'duplicate Operations claim'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs j JOIN sal_ops.job_events e
    ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
    WHERE j.request_key='hosted-operations-provenance' AND e.event='hosted_operations_claim'
      AND e.detail=jsonb_build_object('run','123:2','lease',j.lease_id,'attempt',1))<>1
 OR EXISTS(SELECT FROM sal_ops.verified_scheduled_evidence WHERE run_id='123:2')
 THEN RAISE EXCEPTION 'lease provenance missing or unverified claim counted'; END IF;
END $$;
ROLLBACK;
