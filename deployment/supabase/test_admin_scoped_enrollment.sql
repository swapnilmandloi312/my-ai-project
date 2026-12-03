-- Run only in a fresh disposable PostgreSQL database.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE sal_job_worker NOLOGIN;
CREATE ROLE sal_hourly_worker NOLOGIN;
CREATE SCHEMA sal_ops;
CREATE TABLE sal_ops.workspaces(id uuid PRIMARY KEY, slug text UNIQUE);
CREATE TABLE sal_ops.agent_profiles(category text PRIMARY KEY);
CREATE TABLE sal_ops.job_limits(workspace_id uuid PRIMARY KEY, stopped bool, attempt_limit int, attempts_used int);
CREATE TABLE sal_ops.activation_envelopes(workspace_id uuid PRIMARY KEY,eligible_categories text[],expires_at timestamptz,max_total_attempts int,revoked_at timestamptz);
CREATE TABLE sal_ops.service_renewal_policies(workspace_id uuid PRIMARY KEY,eligible_categories text[],not_before timestamptz,authorized_until timestamptz,weekly_limit int,hourly_limit int,daily_limit int,concurrency_limit int,revoked_at timestamptz,authorized_by name);
CREATE TABLE sal_ops.service_rolling_budgets(workspace_id uuid PRIMARY KEY,hourly_limit int,daily_limit int,concurrency_limit int,expires_at timestamptz,revoked_at timestamptz);
CREATE TABLE sal_ops.spend_limits(workspace_id uuid PRIMARY KEY,cap_microusd bigint,reserved_microusd bigint,settled_microusd bigint);
CREATE TABLE sal_ops.worker_bindings(workspace_id uuid,role_name name,enabled bool);
CREATE TABLE sal_ops.agent_controls(workspace_id uuid,category text,paused bool,revision int,updated_at timestamptz);
CREATE TABLE sal_ops.jobs(id uuid PRIMARY KEY,workspace_id uuid,category text,delivery_tool text,state text,approved_by uuid,evidence jsonb,service_policy_id uuid);
CREATE TABLE sal_ops.agent_deliverables(workspace_id uuid,job_id uuid,category text,tool text,commit_lease uuid,stored_at timestamptz,body jsonb);
CREATE TABLE sal_ops.verified_scheduled_evidence(workspace_id uuid,job_id uuid,category text,run_id text,provenance text);
CREATE TABLE sal_ops.service_evidence_policies(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),workspace_id uuid,template_id uuid,expires_at timestamptz,revoked_at timestamptz,remaining int,controller_grant bool);
CREATE TABLE sal_ops.job_events(workspace_id uuid,job_id uuid,event text,detail jsonb);
CREATE FUNCTION sal_ops.service_evidence_template_supported(text,text,jsonb) RETURNS bool LANGUAGE sql IMMUTABLE AS $$
 SELECT ($1,$2) IN (('competitive_intelligence','npm_download_comparison'),
  ('data_engineering','world_bank_quality'),('model_eval','world_bank_forecast'))
 AND $3 ? 'source'
$$;
CREATE FUNCTION sal_ops.service_budget_available(uuid) RETURNS bool LANGUAGE sql STABLE AS $$
 SELECT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=$1
  AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
$$;
CREATE FUNCTION sal_ops.grant_service_evidence(text,uuid,integer,integer) RETURNS uuid LANGUAGE sql AS $$
 INSERT INTO sal_ops.service_evidence_policies(workspace_id,template_id,expires_at,remaining,controller_grant)
 SELECT id,$2,clock_timestamp()+make_interval(hours=>$3),$4,false FROM sal_ops.workspaces WHERE slug=$1
 RETURNING id
$$;

\ir 066_admin_scoped_enrollment.sql

INSERT INTO sal_ops.workspaces VALUES('11111111-1111-1111-1111-111111111111','fixture'),
 ('22222222-2222-2222-2222-222222222222','other');
INSERT INTO sal_ops.agent_profiles VALUES('engineering'),('quality'),('competitive_intelligence'),('data_engineering'),('model_eval');
INSERT INTO sal_ops.job_limits SELECT id,false,80,8 FROM sal_ops.workspaces;
INSERT INTO sal_ops.activation_envelopes SELECT id,ARRAY['engineering','quality'],now()+interval '5 days',100,NULL FROM sal_ops.workspaces;
INSERT INTO sal_ops.service_rolling_budgets SELECT id,4,48,1,now()+interval '5 days',NULL FROM sal_ops.workspaces;
INSERT INTO sal_ops.service_renewal_policies SELECT id,ARRAY['engineering','quality'],now()-interval '1 day',
 '2099-01-01Z',196,4,48,1,NULL,session_user FROM sal_ops.workspaces;
INSERT INTO sal_ops.spend_limits SELECT id,0,0,0 FROM sal_ops.workspaces;
INSERT INTO sal_ops.worker_bindings SELECT id,'sal_hourly_worker',true FROM sal_ops.workspaces;
INSERT INTO sal_ops.agent_controls SELECT id,category,true,1,now()
 FROM sal_ops.workspaces CROSS JOIN sal_ops.agent_profiles;
INSERT INTO sal_ops.jobs VALUES
 ('88888888-8888-8888-8888-888888888881','11111111-1111-1111-1111-111111111111','competitive_intelligence',
  'npm_download_comparison','succeeded',gen_random_uuid(),'{"source":"npm"}',NULL),
 ('88888888-8888-8888-8888-888888888882','11111111-1111-1111-1111-111111111111','data_engineering',
  'world_bank_quality','succeeded',gen_random_uuid(),'{"source":"data engineering"}',NULL),
 ('88888888-8888-8888-8888-888888888883','11111111-1111-1111-1111-111111111111','model_eval',
  'world_bank_forecast','succeeded',gen_random_uuid(),'{"source":"model evaluation"}',NULL),
 ('88888888-8888-8888-8888-888888888884','22222222-2222-2222-2222-222222222222','model_eval',
  'world_bank_forecast','succeeded',gen_random_uuid(),'{"source":"other workspace"}',NULL);
INSERT INTO sal_ops.agent_deliverables
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),now(),jsonb_build_object('recorded_evidence',evidence)
 FROM sal_ops.jobs;

DO $$
DECLARE
 old_scope text[]:=ARRAY['engineering','quality'];
 categories text[]:=ARRAY['competitive_intelligence','data_engineering','model_eval'];
 tools text[]:=ARRAY['npm_download_comparison','world_bank_quality','world_bank_forecast'];
 templates uuid[]:=ARRAY['88888888-8888-8888-8888-888888888881','88888888-8888-8888-8888-888888888882',
  '88888888-8888-8888-8888-888888888883']::uuid[];
 cross_workspace uuid[]:=ARRAY['88888888-8888-8888-8888-888888888881','88888888-8888-8888-8888-888888888882',
  '88888888-8888-8888-8888-888888888884']::uuid[];
 w uuid:='11111111-1111-1111-1111-111111111111';
BEGIN
 IF EXISTS (
  SELECT FROM unnest(ARRAY['anon','authenticated','service_role','sal_job_worker','sal_hourly_worker']) r(role_name)
  WHERE has_function_privilege(role_name,
   'sal_ops.enroll_service_scope(text,text[],text[],text[],text[],uuid[],timestamptz,text)','EXECUTE')
   OR has_table_privilege(role_name,'sal_ops.service_scope_enrollments','SELECT')
 ) THEN RAISE EXCEPTION 'Scoped roles can use the administrator enrollment'; END IF;

 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,ARRAY['quality','engineering'],
   categories,tools,templates,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Incorrect expected rollout order accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,cross_workspace,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Cross-workspace template accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,templates,'2099-02-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Changed policy expiry accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF EXISTS(SELECT FROM sal_ops.service_scope_enrollments) OR EXISTS(SELECT FROM sal_ops.job_events)
 THEN RAISE EXCEPTION 'Failed request wrote partial enrollment'; END IF;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,templates,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Emergency stop ignored';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 UPDATE sal_ops.service_renewal_policies SET authorized_by='sal_hourly_worker' WHERE workspace_id=w;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,templates,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Mismatched standing administrator accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE sal_ops.service_renewal_policies SET authorized_by=session_user WHERE workspace_id=w;

 INSERT INTO sal_ops.service_evidence_policies(workspace_id,template_id,expires_at,revoked_at)
 VALUES(w,templates[1],now()+interval '1 hour',now());
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,templates,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Revoked prior grant accepted';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 DELETE FROM sal_ops.service_evidence_policies;

 UPDATE sal_ops.jobs SET state='queued' WHERE id=templates[3];
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,
   categories,tools,templates,'2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Conflicting queued job accepted';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 UPDATE sal_ops.jobs SET state='succeeded' WHERE id=templates[3];

 IF sal_ops.enroll_service_scope('fixture',old_scope,old_scope,categories,tools,templates,
  '2099-01-01Z','founder-authorization-1')<>3
 THEN RAISE EXCEPTION 'Expected a three-category append'; END IF;
 IF (SELECT eligible_categories FROM sal_ops.activation_envelopes WHERE workspace_id=w) IS DISTINCT FROM old_scope||categories
 OR (SELECT eligible_categories FROM sal_ops.service_renewal_policies WHERE workspace_id=w) IS DISTINCT FROM old_scope||categories
 OR (SELECT eligible_categories FROM sal_ops.activation_envelopes WHERE workspace_id<>w) IS DISTINCT FROM old_scope
 OR EXISTS(SELECT FROM sal_ops.agent_controls WHERE NOT paused)
 OR EXISTS(SELECT FROM sal_ops.service_evidence_policies)
 OR (SELECT count(*) FROM sal_ops.job_events WHERE event='service_scope_enrolled')<>3
 OR EXISTS(SELECT FROM sal_ops.job_limits WHERE attempt_limit<>80 OR attempts_used<>8)
 OR EXISTS(SELECT FROM sal_ops.activation_envelopes WHERE expires_at<now()+interval '4 days' OR max_total_attempts<>100)
 OR EXISTS(SELECT FROM sal_ops.service_renewal_policies
  WHERE authorized_until<>'2099-01-01Z' OR hourly_limit<>4 OR daily_limit<>48 OR concurrency_limit<>1 OR weekly_limit<>196)
 OR EXISTS(SELECT FROM sal_ops.service_rolling_budgets WHERE hourly_limit<>4 OR daily_limit<>48 OR concurrency_limit<>1)
 THEN RAISE EXCEPTION 'Enrollment unexpectedly changed controls, other scope, approvals or budget'; END IF;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('fixture',old_scope,old_scope,categories,tools,templates,
   '2099-01-01Z','founder-authorization-1');
  RAISE EXCEPTION 'Stale compare-and-append replay accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END
$$;

-- A new, independently approved template must not silently replace the pin.
INSERT INTO sal_ops.jobs SELECT '88888888-8888-8888-8888-888888888885',
 workspace_id,category,delivery_tool,'succeeded',gen_random_uuid(),'{"source":"another reviewed input"}',NULL
 FROM sal_ops.jobs WHERE id='88888888-8888-8888-8888-888888888881';
INSERT INTO sal_ops.agent_deliverables
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),now()+interval '1 second',
  jsonb_build_object('recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id='88888888-8888-8888-8888-888888888885';
INSERT INTO sal_ops.verified_scheduled_evidence SELECT id,gen_random_uuid(),category,run,'github_schedule'
 FROM sal_ops.workspaces CROSS JOIN unnest(ARRAY['engineering','quality']) c(category)
 CROSS JOIN unnest(ARRAY['51:1','52:1']) r(run) WHERE slug='fixture';
DO $$
DECLARE result jsonb;
BEGIN
 BEGIN
  PERFORM sal_ops.grant_service_evidence('fixture','88888888-8888-8888-8888-888888888885',6,2);
  RAISE EXCEPTION 'Other approved template escaped pin';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  INSERT INTO sal_ops.service_evidence_policies(workspace_id,template_id,expires_at)
  VALUES('11111111-1111-1111-1111-111111111111','88888888-8888-8888-8888-888888888881','2099-01-02Z');
  RAISE EXCEPTION 'Grant escaped standing expiry';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 result:=sal_ops.advance_production_activation('fixture');
 IF (result->>'grants')::integer<>3
 OR EXISTS(SELECT FROM sal_ops.service_evidence_policies WHERE template_id='88888888-8888-8888-8888-888888888885')
 THEN RAISE EXCEPTION 'Controller did not use the pinned reviewed templates: %',result; END IF;
END
$$;

-- Base ordinals are durable even when the first ten templates are missing.
-- A future eligible category cannot move from ordinal 11 into stages 2/5/10.
INSERT INTO sal_ops.agent_profiles VALUES ('architecture'),('automation'),('backend'),('devops'),
 ('frontend'),('technical_writing'),('research'),('market_research');
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused,revision,updated_at)
 SELECT w.id,p.category,true,1,now() FROM sal_ops.workspaces w CROSS JOIN sal_ops.agent_profiles p
 WHERE w.slug='other' AND p.category IN ('architecture','automation','backend','devops','frontend','technical_writing','research','market_research');
UPDATE sal_ops.activation_envelopes
 SET eligible_categories=ARRAY['engineering','quality','architecture','automation','backend','devops',
   'frontend','technical_writing','research','market_research']
 WHERE workspace_id='22222222-2222-2222-2222-222222222222';
UPDATE sal_ops.service_renewal_policies p SET eligible_categories=e.eligible_categories
 FROM sal_ops.activation_envelopes e WHERE p.workspace_id=e.workspace_id
   AND p.workspace_id='22222222-2222-2222-2222-222222222222';
INSERT INTO sal_ops.verified_scheduled_evidence
 SELECT e.workspace_id,gen_random_uuid(),c.category,r.run_id,r.provenance
 FROM sal_ops.activation_envelopes e CROSS JOIN LATERAL unnest(e.eligible_categories) c(category)
 CROSS JOIN (VALUES('9000000000000000051:1','database_schedule'),('9000000000000000051:2','database_schedule'),
   ('9000000000000000052:1','github_schedule'),('52:1','github_schedule')) r(run_id,provenance)
 WHERE e.workspace_id='22222222-2222-2222-2222-222222222222'
 AND (c.category<>'research' OR r.run_id<>'52:1');
DO $$
DECLARE w constant uuid:='22222222-2222-2222-2222-222222222222';
 baseline text[]; result jsonb;
BEGIN
 SELECT eligible_categories INTO baseline FROM sal_ops.activation_envelopes WHERE workspace_id=w;
 IF sal_ops.rollout_verified_prefix(w,baseline,10)<>9
 OR sal_ops.rollout_schedule_identity('database_schedule','9000000000000000051:1') IS DISTINCT FROM 'cron:9000000000000000051'
 OR sal_ops.rollout_schedule_identity('github_schedule','52:1') IS DISTINCT FROM 'github:52'
 OR sal_ops.rollout_schedule_identity('github_schedule','9000000000000000052:1') IS NOT NULL
 OR sal_ops.rollout_schedule_identity('database_schedule','52:1') IS NOT NULL
 OR sal_ops.rollout_schedule_identity('manual','52:1') IS NOT NULL
 THEN RAISE EXCEPTION 'provider run provenance or retry rules regressed'; END IF;
 BEGIN
  PERFORM sal_ops.enroll_service_scope('other',baseline,baseline,
   ARRAY['model_eval'],ARRAY['world_bank_forecast'],ARRAY['88888888-8888-8888-8888-888888888884']::uuid[],
   '2099-01-01Z','founder-authorization-2');
  RAISE EXCEPTION 'Enrolled ordinal 11 before all baseline schedules verified';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF EXISTS(SELECT FROM sal_ops.service_scope_enrollments WHERE workspace_id=w)
 THEN RAISE EXCEPTION 'Rejected package changed state'; END IF;
 -- Simulate an already-scoped legacy row without accepting it.
 UPDATE sal_ops.activation_envelopes SET eligible_categories=baseline||ARRAY['model_eval'] WHERE workspace_id=w;
 UPDATE sal_ops.service_renewal_policies SET eligible_categories=baseline||ARRAY['model_eval'] WHERE workspace_id=w;
 result:=sal_ops.advance_production_activation('other');
 IF result->>'target'<>'10' OR result->>'grants'<>'0'
 THEN RAISE EXCEPTION 'Ordinal 11 moved into stage 10 when earlier templates were missing: %',result; END IF;
 UPDATE sal_ops.activation_envelopes SET eligible_categories=baseline WHERE workspace_id=w;
 UPDATE sal_ops.service_renewal_policies SET eligible_categories=baseline WHERE workspace_id=w;
 INSERT INTO sal_ops.verified_scheduled_evidence VALUES(w,gen_random_uuid(),'research','52:1','github_schedule');
 IF sal_ops.enroll_service_scope('other',baseline,baseline,
   ARRAY['model_eval'],ARRAY['world_bank_forecast'],ARRAY['88888888-8888-8888-8888-888888888884']::uuid[],
   '2099-01-01Z','founder-authorization-2')<>1
 THEN RAISE EXCEPTION 'Approved append with ten independently verified categories failed'; END IF;
 result:=sal_ops.advance_production_activation('other');
 IF result->>'target'<>'11' OR result->>'grants'<>'1'
 THEN RAISE EXCEPTION 'Ordinal 11 did not activate after two distinct receipts for all 10 categories: %',result; END IF;
END $$;
