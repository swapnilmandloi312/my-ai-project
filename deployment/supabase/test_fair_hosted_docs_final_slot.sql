-- Disposable only. Exercise the existing hosted Operations and Docs RPCs.
BEGIN;
UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
 WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND state IN ('queued','running','pending');
DELETE FROM sal_ops.service_rolling_attempts WHERE workspace_id='11111111-1111-1111-1111-111111111111';
UPDATE sal_ops.job_limits SET stopped=false,attempts_used=0,attempt_limit=12
 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES('11111111-1111-1111-1111-111111111111',ARRAY['engineering','quality'],clock_timestamp()+interval '1 day',12)
 ON CONFLICT(workspace_id) DO UPDATE SET eligible_categories=excluded.eligible_categories,
 expires_at=excluded.expires_at,max_total_attempts=12,revoked_at=NULL;
INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES('11111111-1111-1111-1111-111111111111',4,48,1,clock_timestamp()+interval '1 day')
 ON CONFLICT(workspace_id) DO UPDATE SET hourly_limit=4,daily_limit=48,concurrency_limit=1,
 expires_at=excluded.expires_at,revoked_at=NULL;
INSERT INTO sal_ops.service_renewal_policies(workspace_id,eligible_categories,not_before,authorized_until,
 weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES('11111111-1111-1111-1111-111111111111',ARRAY['engineering','quality'],clock_timestamp()-interval '1 minute',
 clock_timestamp()+interval '1 day',196,4,48,1)
 ON CONFLICT(workspace_id) DO UPDATE SET eligible_categories=excluded.eligible_categories,
 not_before=excluded.not_before,authorized_until=excluded.authorized_until,weekly_limit=196,
 hourly_limit=4,daily_limit=48,concurrency_limit=1,revoked_at=NULL;
INSERT INTO sal_ops.ceo_staging_policies(workspace_id,enabled_by,enabled_at)
 VALUES('11111111-1111-1111-1111-111111111111','aaaaaaaa-0000-0000-0000-000000000001',clock_timestamp())
 ON CONFLICT(workspace_id) DO UPDATE SET enabled_by=excluded.enabled_by;
INSERT INTO sal_ops.agent_profiles VALUES('knowledge_ops',ARRAY['snapshot']),('developer_relations',ARRAY['source_revision'])
 ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 SELECT '11111111-1111-1111-1111-111111111111',x.category,false
 FROM (VALUES('knowledge_ops'),('developer_relations')) x(category)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 SELECT '11111111-1111-1111-1111-111111111111','knowledge_ops','fair-hosted-ops-'||n,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"snapshot":"workspace"}','workspace_operations','queued' FROM generate_series(1,6) n;

CREATE FUNCTION pg_temp.finish_fair_fixture(j jsonb) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF j IS NULL OR NOT sal_ops.finish_evidence_job((j->>'id')::uuid,(j->>'lease_id')::uuid,
  jsonb_build_object('category',j->'category','tool',j->'tool','kind','evidence_review',
   'requires_review',true,'recorded_evidence',j->'evidence'))
 THEN RAISE EXCEPTION 'expected active lease accepted'; END IF;
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_operations_evidence('761:1'));
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_operations_evidence('762:1'));
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_operations_evidence('763:1'));
RESET SESSION AUTHORIZATION;

INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 SELECT '11111111-1111-1111-1111-111111111111','developer_relations','fair-hosted-docs-'||n,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 jsonb_build_object('source_revision',repeat('a',40)),'developer_docs_manifest','queued' FROM generate_series(1,2) n;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_hosted_operations_evidence('764:1') IS NOT NULL
 OR sal_ops.claim_hosted_operations_evidence('764:1') IS NOT NULL
 THEN RAISE EXCEPTION 'Operations consumed the last contested slot or replay broke handoff'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111'; at_time timestamptz:=clock_timestamp();
BEGIN
 IF (SELECT count(*) FROM sal_ops.job_events WHERE workspace_id=w AND event='hosted_docs_opportunity'
  AND detail='{"run":"764:1","last_slot_yield":true}'::jsonb)<>1
 OR sal_ops.database_evidence_dispatch_headroom(w,at_time)<>0
 OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>3
 THEN RAISE EXCEPTION 'handoff was not bounded, metered, and protected'; END IF;
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_developer_docs_evidence('764:1'));
DO $$ BEGIN
 IF sal_ops.claim_hosted_operations_evidence('764:1') IS NOT NULL
 OR sal_ops.claim_hosted_developer_docs_evidence('764:2') IS NOT NULL
 THEN RAISE EXCEPTION 'dual spend or hosted Docs run replay'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

-- Age one existing attempt out of the hourly window without creating new allowance.
CREATE FUNCTION pg_temp.window_slides() RETURNS void LANGUAGE sql AS $$
 UPDATE sal_ops.service_rolling_attempts SET claimed_at=clock_timestamp()-interval '61 minutes'
 WHERE (workspace_id,job_id,attempt)=(SELECT workspace_id,job_id,attempt FROM sal_ops.service_rolling_attempts
  WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND claimed_at>clock_timestamp()-interval '1 hour'
  ORDER BY claimed_at,job_id,attempt LIMIT 1)
$$;
SELECT pg_temp.window_slides();
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_operations_evidence('765:1'));
DO $$ BEGIN
 IF sal_ops.claim_hosted_developer_docs_evidence('765:1') IS NOT NULL
 THEN RAISE EXCEPTION 'Docs took the Operations turn'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SELECT pg_temp.window_slides();
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_hosted_operations_evidence('766:1') IS NOT NULL
 THEN RAISE EXCEPTION 'no Docs turn after Operations claimed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
-- Simulate a Docs idle between the two RPCs, then restore eligibility.
UPDATE sal_ops.agent_controls SET paused=true
 WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND category='developer_relations';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_hosted_developer_docs_evidence('766:1') IS NOT NULL
 THEN RAISE EXCEPTION 'paused Docs unexpectedly claimed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE sal_ops.agent_controls SET paused=false
 WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND category='developer_relations';
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT pg_temp.finish_fair_fixture(sal_ops.claim_hosted_operations_evidence('767:1'));
RESET SESSION AUTHORIZATION;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
BEGIN
 IF (SELECT count(*) FROM sal_ops.service_rolling_attempts
   WHERE workspace_id=w AND claimed_at>clock_timestamp()-interval '1 hour')<>4
 OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>6
 OR EXISTS (SELECT FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w AND run_id IN ('764:1','765:1','766:1','767:1'))
 OR has_function_privilege('authenticated','sal_ops.claim_hosted_operations_evidence(text)','EXECUTE')
 THEN RAISE EXCEPTION 'wrong accounting, privilege, or invented recurring evidence'; END IF;
END $$;
ROLLBACK;
