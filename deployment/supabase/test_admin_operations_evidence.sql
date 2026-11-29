-- Disposable warehouse fixtures. No applicant, staff or supplier records.
CREATE TABLE sal_ops.tasks(
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 task_id text NOT NULL,
 category text NOT NULL,
 title text NOT NULL,
 priority text NOT NULL,
 status text NOT NULL,
 evidence_refs jsonb NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(workspace_id,task_id)
);
INSERT INTO sal_ops.worker_bindings(role_name,workspace_id)
VALUES('sal_hourly_worker','11111111-1111-1111-1111-111111111111');
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
SELECT category,ARRAY['snapshot'] FROM unnest(ARRAY[
 'hr_ops','recruiting','legal_ops','procurement','knowledge_ops'
]) AS profiles(category);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
SELECT '11111111-1111-1111-1111-111111111111',category,false FROM sal_ops.agent_profiles;
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=5
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs) VALUES
 ('11111111-1111-1111-1111-111111111111','recruiting-1','recruiting','fixture-private-title','P1','pending','[]'),
 ('11111111-1111-1111-1111-111111111111','recruiting-2','recruiting','fixture-private-title','P1','blocked','["fixture-private-ref"]'),
 ('11111111-1111-1111-1111-111111111111','legal-1','legal_ops','fixture-private-title','P0','pending','["fixture-private-ref"]'),
 ('11111111-1111-1111-1111-111111111111','legal-2','legal_ops','fixture-private-title','P0','completed','[]'),
 ('22222222-2222-2222-2222-222222222222','legal-other','legal_ops','fixture-private-other','P0','blocked','[]');
INSERT INTO sal_ops.company_memory(workspace_id,memory_key,revision,body,source_ref,recorded_by,recorded_at) VALUES
 ('11111111-1111-1111-1111-111111111111','old',1,'{"body":"fixture-private-memory"}','fixture-private-source',
  'aaaaaaaa-0000-0000-0000-000000000001',clock_timestamp()-interval '120 days'),
 ('11111111-1111-1111-1111-111111111111','current',1,'{"body":"fixture-private-memory"}','fixture-private-source',
  'aaaaaaaa-0000-0000-0000-000000000001',clock_timestamp()-interval '120 days'),
 ('11111111-1111-1111-1111-111111111111','current',2,'{"body":"fixture-private-memory"}','fixture-private-source',
  'aaaaaaaa-0000-0000-0000-000000000001',clock_timestamp()),
 ('22222222-2222-2222-2222-222222222222','other',1,'{"body":"fixture-private-other"}','fixture-private-source',
  'bbbbbbbb-0000-0000-0000-000000000002',clock_timestamp());
UPDATE sal_ops.spend_limits SET cap_microusd=100000,reserved_microusd=1000,settled_microusd=500
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.spend_reservations(workspace_id,request_key,ceiling_microusd,actual_microusd,receipt_ref,settled_at) VALUES
 ('11111111-1111-1111-1111-111111111111','pending',1000,NULL,NULL,NULL),
 ('11111111-1111-1111-1111-111111111111','settled',900,500,'fixture-private-receipt',clock_timestamp()),
 ('22222222-2222-2222-2222-222222222222','other',1000,NULL,NULL,NULL);

INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence,delivery_tool)
SELECT '11111111-1111-1111-1111-111111111111',category,'admin-ci-'||category,
 'aaaaaaaa-0000-0000-0000-000000000001','{"snapshot":"workspace"}','workspace_operations'
FROM sal_ops.agent_profiles;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_operations_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'approval bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SELECT set_config('test.admin_job_ids',(SELECT jsonb_agg(id)::text FROM sal_ops.jobs WHERE request_key LIKE 'admin-ci-%'),false);
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
SELECT public.sal_job_command('test-workspace','approve',jsonb_build_object('id',id))
FROM jsonb_array_elements_text(current_setting('test.admin_job_ids')::jsonb) ids(id);
RESET ROLE;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE job jsonb; source jsonb; body jsonb; i integer;
BEGIN
 FOR i IN 1..5 LOOP
  job:=sal_ops.claim_operations_evidence_job();
  IF job IS NULL THEN RAISE EXCEPTION 'approved lease missing'; END IF;
  BEGIN
   PERFORM sal_ops.admin_operations_evidence((job->>'id')::uuid,gen_random_uuid());
   RAISE EXCEPTION 'wrong lease accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  source:=sal_ops.admin_operations_evidence((job->>'id')::uuid,(job->>'lease_id')::uuid);
  body:=jsonb_build_object('category',job->>'category','tool',job->>'tool','kind','evidence_review',
   'recorded_evidence',job->'evidence','requires_review',true,'source_evidence',source);
  IF NOT sal_ops.finish_evidence_job((job->>'id')::uuid,(job->>'lease_id')::uuid,body)
  THEN RAISE EXCEPTION 'admin deliverable commit failed'; END IF;
 END LOOP;
 IF sal_ops.claim_operations_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'attempt cap exceeded'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

DO $$
DECLARE payload jsonb;
BEGIN
 SELECT jsonb_object_agg(category,body->'source_evidence') INTO payload FROM sal_ops.agent_deliverables;
 IF payload::text LIKE '%fixture-private%' OR (SELECT count(DISTINCT body->'source_evidence'->>'kind') FROM sal_ops.agent_deliverables)<>5
 OR payload->'hr_ops'->>'members' IS DISTINCT FROM '2'
 OR payload->'hr_ops'->>'single_founder_dependency' IS DISTINCT FROM 'true'
 OR payload->'recruiting'->>'tracked_tasks' IS DISTINCT FROM '2'
 OR payload->'recruiting'->>'active_without_evidence' IS DISTINCT FROM '1'
 OR payload->'legal_ops'->>'open_p0' IS DISTINCT FROM '1'
 OR payload->'legal_ops'->>'open_with_document_refs' IS DISTINCT FROM '1'
 OR payload->'legal_ops'->>'blocked_tasks' IS DISTINCT FROM '0'
 OR payload->'procurement'->>'spend_gate_enabled' IS DISTINCT FROM 'false'
 OR payload->'procurement'->>'pending_reservations' IS DISTINCT FROM '1'
 OR payload->'procurement'->>'reserved_ledger_reconciles' IS DISTINCT FROM 'true'
 OR payload->'procurement'->>'settled_ledger_reconciles' IS DISTINCT FROM 'true'
 OR payload->'knowledge_ops'->>'current_entries' IS DISTINCT FROM '2'
 OR payload->'knowledge_ops'->>'multirevision_entries' IS DISTINCT FROM '1'
 OR payload->'knowledge_ops'->>'older_than_90_days' IS DISTINCT FROM '1'
 OR (SELECT count(*) FROM sal_ops.jobs j WHERE j.state='succeeded'
     AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.job_id=j.id AND e.event='succeeded'))<>5
 OR has_function_privilege('authenticated','sal_ops.admin_operations_evidence(uuid,uuid)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.company_memory','SELECT')
 OR has_table_privilege('sal_hourly_worker','sal_ops.spend_reservations','SELECT')
 THEN RAISE EXCEPTION 'admin evidence scope, result or trace mismatch'; END IF;
END $$;
SET ROLE authenticated;
DO $$ BEGIN
 IF (SELECT jsonb_array_length(public.sal_agent_deliverable_index('test-workspace')))<>5
 THEN RAISE EXCEPTION 'dashboard index did not record each admin delivery'; END IF;
END $$;
RESET ROLE;
