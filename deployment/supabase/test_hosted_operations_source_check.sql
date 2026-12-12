-- Disposable only. Every projection runs through the production worker route.
BEGIN;
CREATE TEMP TABLE cohorts(category text PRIMARY KEY);
INSERT INTO cohorts SELECT unnest(ARRAY['product','hr_ops','recruiting','legal_ops','procurement','knowledge_ops',
 'sales_ops','growth','lead_research','partnership','customer_success','support_ops','security','privacy',
 'compliance','it_ops','observability','incident_response','integration']);
CREATE TABLE sal_ops.tasks(workspace_id uuid,category text,status text,priority text,evidence_refs jsonb,updated_at timestamptz);
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 SELECT category,ARRAY['snapshot'] FROM cohorts ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 SELECT '11111111-1111-1111-1111-111111111111',category,false FROM cohorts
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
UPDATE sal_ops.job_limits SET attempt_limit=100 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.company_memory(workspace_id,memory_key,revision,body,source_ref,recorded_by)
 SELECT '11111111-1111-1111-1111-111111111111',key,1,body,'fixture source','aaaaaaaa-0000-0000-0000-000000000001'
 FROM (VALUES
 ('outreach.run-status.2026-12-10','{"campaigns":[{"title":"Brand & Speaker Partnerships","enabled":true,"last_run":"completed"}]}'::jsonb),
 ('outreach.gmail-evidence.2026-12-10','{"threads_with_sent_label":1,"explicit_sent_thread_links":2}'),
 ('commercial.customer-success-summary.2026-12-10','{"active_accounts":1,"accounts_at_risk":0,"onboardings_open":0}'),
 ('commercial.support-summary.2026-12-10','{"open_cases":2,"overdue_cases":1}')) f(key,body);

INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 SELECT '11111111-1111-1111-1111-111111111111',category,'check-'||category||'-'||pass,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"snapshot":"workspace"}','workspace_operations','queued' FROM cohorts CROSS JOIN generate_series(1,2) pass;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE job jsonb; expected jsonb; body jsonb; j uuid; lease uuid; seen text[]:='{}';
BEGIN
 FOR i IN 1..38 LOOP
  job:=sal_ops.claim_hosted_operations_evidence((1000+i)::text||':1');
  IF job IS NULL THEN RAISE EXCEPTION 'unexpected idle'; END IF;
  j:=(job->>'id')::uuid; lease:=(job->>'lease_id')::uuid;
  expected:=sal_ops.operations_evidence(j,lease);
  IF job->>'category'=ANY(seen) THEN
   expected:=jsonb_set(expected,'{kind}','"wrong_record"');
  END IF;
  seen:=array_append(seen,job->>'category');
  body:=jsonb_build_object('category',job->>'category','tool','workspace_operations','kind','evidence_review',
   'requires_review',true,'recorded_evidence',job->'evidence','source_evidence',expected);
  IF NOT sal_ops.finish_evidence_job(j,lease,body) OR NOT sal_ops.finish_evidence_job(j,lease,body)
  THEN RAISE EXCEPTION 'finish or replay failed'; END IF;
 END LOOP;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF EXISTS (
  SELECT c.category FROM pg_temp.cohorts c LEFT JOIN (
   SELECT d.category,e.detail FROM sal_ops.job_events e JOIN sal_ops.agent_deliverables d
   ON (d.workspace_id,d.job_id)=(e.workspace_id,e.job_id)
   WHERE e.event='hosted_operations_source_check' AND e.detail->>'lease'=d.commit_lease::text
   AND e.detail->'recurring_acceptance'='false'::jsonb AND e.detail->>'source'=d.body->'source_evidence'->>'source'
  ) v USING(category) GROUP BY c.category HAVING count(v.detail)<>2
   OR count(*) FILTER(WHERE v.detail->'source_matched'='true'::jsonb)<>1
   OR count(*) FILTER(WHERE v.detail->'source_matched'='false'::jsonb)<>1
 ) THEN RAISE EXCEPTION 'wrong snapshot classification or replay'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.record_hosted_operations_source_check()','EXECUTE')
 THEN RAISE EXCEPTION 'worker can invoke verifier'; END IF;
END $$;
ROLLBACK;
