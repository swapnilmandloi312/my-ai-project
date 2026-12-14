-- Regression for displaced attempts in an isolated fixture.
BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp(); git_job uuid; research_job uuid;
 git_policy uuid; research_policy uuid; brief uuid; child uuid; sample uuid; category_name text; i int;
 outcome jsonb;
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES ('research',ARRAY['doi']),('ceo',ARRAY['snapshot']) ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused) VALUES(w,'research',false),(w,'engineering',false)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
 UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
 WHERE workspace_id=w AND state IN ('pending','queued','running');
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=8,attempts_used=0 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','research'],stamp+interval '7 hours',8);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,4,48,1,stamp+interval '7 hours');
 INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','research'],stamp-interval '1 minute',stamp+interval '7 hours',196,4,48,1);

 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'engineering','isolation-test-git',founder,founder,jsonb_build_object('source_revision',repeat('a',40)),'git_revision','succeeded')
 RETURNING id INTO git_job;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'research','isolation-test-research',founder,founder,
  '{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','succeeded')
 RETURNING id INTO research_job;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),jsonb_build_object(
    'category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id IN (git_job,research_job);
 -- Seed the two verified prerequisite identities for each first-cohort
 -- category only in this disposable database; the new deliveries below
 -- genuinely exercise the installed claim and fallback code.
 FOREACH category_name IN ARRAY ARRAY['engineering','research'] LOOP
  FOR i IN 1..2 LOOP
   INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state)
   VALUES(w,category_name,'fixture-reviewed-'||category_name||i,founder,founder,'{}','succeeded')
   RETURNING id INTO sample;
   INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
   VALUES(w,sample,category_name,'425' || i || ':1','github_schedule');
  END LOOP;
 END LOOP;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'ceo','test-isolation-brief',founder,founder,'{"snapshot":"workspace"}','workspace_operations','succeeded')
 RETURNING id INTO brief;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 VALUES(w,brief,'ceo','workspace_operations',gen_random_uuid(),jsonb_build_object('category','ceo','tool','workspace_operations','kind','evidence_review','requires_review',true,'source_evidence',
  jsonb_build_object('kind','ceo_delegation_brief','proposals',jsonb_build_array(
    jsonb_build_object('category','engineering','template_job_id',git_job),
    jsonb_build_object('category','research','template_job_id',research_job)))));
 PERFORM sal_ops.propose_ceo_delegation_for_actor(w,founder,brief,git_job);
 child:=sal_ops.propose_ceo_delegation_for_actor(w,founder,brief,research_job);
 outcome:=sal_ops.advance_production_activation('test-workspace');
 IF outcome->>'grants' IS DISTINCT FROM '2' THEN
  RAISE EXCEPTION 'pending proposals starved current controller: %',outcome;
 END IF;
 SELECT id INTO STRICT research_policy FROM sal_ops.service_evidence_policies WHERE template_id=research_job;
 SELECT id INTO STRICT git_policy FROM sal_ops.service_evidence_policies WHERE template_id=git_job;
 UPDATE sal_ops.job_limits SET attempts_used=2,attempt_limit=2 WHERE workspace_id=w;
 UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id=w AND category='research';
 PERFORM sal_ops.advance_production_activation('test-workspace');
 IF (SELECT attempt_limit FROM sal_ops.job_limits WHERE workspace_id=w)<>4 THEN RAISE EXCEPTION 'paused scope or deficit'; END IF;
 PERFORM sal_ops.advance_production_activation('test-workspace');
 IF (SELECT count(*) FROM sal_ops.job_events WHERE workspace_id=w AND event='controller_slots_reconciled')<>1 THEN RAISE EXCEPTION 'replay'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='research';
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 PERFORM sal_ops.advance_production_activation('test-workspace');
 IF (SELECT attempt_limit FROM sal_ops.job_limits WHERE workspace_id=w)<>4 THEN RAISE EXCEPTION 'stop'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 UPDATE sal_ops.activation_envelopes SET max_total_attempts=5 WHERE workspace_id=w;
 PERFORM sal_ops.advance_production_activation('test-workspace');
 IF NOT EXISTS (SELECT FROM sal_ops.job_limits WHERE workspace_id=w AND attempts_used=2 AND attempt_limit=5) THEN RAISE EXCEPTION 'envelope'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=2 WHERE workspace_id=w;
 UPDATE sal_ops.service_evidence_policies SET revoked_at=clock_timestamp() WHERE workspace_id=w;
 PERFORM sal_ops.advance_production_activation('test-workspace');
 IF (SELECT attempt_limit FROM sal_ops.job_limits WHERE workspace_id=w)<>2 THEN RAISE EXCEPTION 'revoked policy'; END IF;
END $$;
ROLLBACK;
