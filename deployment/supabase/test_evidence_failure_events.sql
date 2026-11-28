-- Disposable database. Exercise the existing worker RPCs under their scoped login.
INSERT INTO sal_ops.worker_bindings(role_name,workspace_id)
VALUES('sal_hourly_worker','11111111-1111-1111-1111-111111111111');
INSERT INTO sal_ops.agent_profiles VALUES ('engineering',ARRAY['source_revision']);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','engineering',false);
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=10
WHERE workspace_id='11111111-1111-1111-1111-111111111111';

INSERT INTO sal_ops.jobs(
 id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,
 state,attempts,lease_id,lease_until,created_at
)
SELECT job_id::uuid,'11111111-1111-1111-1111-111111111111','engineering',key,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"source_revision":"fixture-private-reference"}',tool,'running',attempts,
 lease::uuid,clock_timestamp()+delay,clock_timestamp()-interval '3 minutes'
FROM (VALUES
 ('10101010-0000-0000-0000-000000000001','adapter-error','git_revision',1,
  '20202020-0000-0000-0000-000000000001',interval '2 minutes'),
 ('10101010-0000-0000-0000-000000000002','expired-lease','git_revision',1,
  '20202020-0000-0000-0000-000000000002',interval '-1 minute'),
 ('10101010-0000-0000-0000-000000000003','final-expiry','git_revision',3,
  '20202020-0000-0000-0000-000000000003',interval '-1 minute'),
 ('10101010-0000-0000-0000-000000000004','other-tool','research_export',2,
  '20202020-0000-0000-0000-000000000004',interval '-1 minute')
) fixture(job_id,key,tool,attempts,lease,delay);

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF NOT sal_ops.finish_evidence_job('10101010-0000-0000-0000-000000000001',
  '20202020-0000-0000-0000-000000000001',NULL)
 THEN RAISE EXCEPTION 'valid adapter failure not recorded'; END IF;
 IF sal_ops.finish_evidence_job('10101010-0000-0000-0000-000000000001',
  '20202020-0000-0000-0000-000000000001',NULL)
 THEN RAISE EXCEPTION 'stale failure accepted'; END IF;
 PERFORM sal_ops.claim_github_evidence_job();
END $$;
RESET SESSION AUTHORIZATION;

DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.job_events WHERE event='evidence_attempt_failure')<>3
 OR NOT EXISTS(
  SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs j ON j.id=e.job_id
  WHERE j.request_key='adapter-error' AND j.state='queued' AND j.lease_id IS NULL
   AND e.event='evidence_attempt_failure' AND e.detail->>'reason'='adapter_failed'
   AND (e.detail->>'retry_at')::timestamptz=j.available_at
   AND j.available_at>j.updated_at
 )
 OR NOT EXISTS(
  SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs j ON j.id=e.job_id
  WHERE j.request_key='expired-lease' AND j.state='queued' AND j.lease_id IS NULL
   AND e.event='evidence_attempt_failure' AND e.detail->>'reason'='lease_expired'
   AND (e.detail->>'retry_at')::timestamptz=j.available_at
 )
 OR NOT EXISTS(
  SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs j ON j.id=e.job_id
  WHERE j.request_key='final-expiry' AND j.state='failed'
   AND e.event='evidence_attempt_failure' AND e.detail->>'reason'='lease_expired'
   AND e.detail->>'attempt'='3' AND e.detail->'retry_at'='null'::jsonb
 )
 OR NOT EXISTS(SELECT FROM sal_ops.jobs WHERE request_key='other-tool' AND state='running')
 OR EXISTS(SELECT FROM sal_ops.job_events WHERE event='evidence_attempt_failure' AND detail::text LIKE '%fixture-private-reference%')
 THEN RAISE EXCEPTION 'failure event detail or scope mismatch'; END IF;
END $$;

UPDATE sal_ops.jobs SET available_at=clock_timestamp()-interval '1 minute' WHERE request_key='adapter-error';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE lease jsonb:=sal_ops.claim_github_evidence_job(); body jsonb;
BEGIN
 IF lease->>'id' IS DISTINCT FROM '10101010-0000-0000-0000-000000000001'
 OR lease->>'lease_id' IS NULL OR lease->>'lease_id'='20202020-0000-0000-0000-000000000001'
 THEN RAISE EXCEPTION 'retry failed to issue a replacement lease'; END IF;
 body:=jsonb_build_object('category','engineering','tool','git_revision','kind','evidence_review',
  'recorded_evidence',lease->'evidence','requires_review',true);
 IF NOT sal_ops.finish_evidence_job((lease->>'id')::uuid,(lease->>'lease_id')::uuid,body)
 THEN RAISE EXCEPTION 'recovered worker did not complete'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON d.job_id=j.id
  WHERE j.request_key='adapter-error' AND j.state='succeeded' AND j.attempts=2
 ) THEN RAISE EXCEPTION 'recovered deliverable missing'; END IF;
END $$;
