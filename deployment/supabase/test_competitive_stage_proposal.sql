-- Fresh disposable CI PostgreSQL only. No real user or production evidence.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE sal_job_worker NOLOGIN;
CREATE ROLE sal_hourly_worker NOLOGIN;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
CREATE SCHEMA sal_ops;
CREATE TABLE sal_ops.workspaces(id uuid PRIMARY KEY,slug text);
CREATE TABLE sal_ops.members(workspace_id uuid,user_id uuid,role text);
CREATE TABLE sal_ops.job_limits(workspace_id uuid,stopped bool,attempt_limit int,attempts_used int);
CREATE TABLE sal_ops.activation_envelopes(workspace_id uuid,eligible_categories text[],expires_at timestamptz,max_total_attempts int,revoked_at timestamptz);
CREATE TABLE sal_ops.service_renewal_policies(workspace_id uuid,eligible_categories text[],not_before timestamptz,authorized_until timestamptz,weekly_limit int,hourly_limit int,daily_limit int,concurrency_limit int,revoked_at timestamptz);
CREATE TABLE sal_ops.service_rolling_budgets(workspace_id uuid,hourly_limit int,daily_limit int,concurrency_limit int,expires_at timestamptz,revoked_at timestamptz);
CREATE TABLE sal_ops.spend_limits(workspace_id uuid,cap_microusd bigint,reserved_microusd bigint,settled_microusd bigint);
CREATE TABLE sal_ops.worker_bindings(workspace_id uuid,role_name name,enabled bool);
CREATE TABLE sal_ops.agent_controls(workspace_id uuid,category text);
CREATE TABLE sal_ops.jobs(id uuid,workspace_id uuid,category text,delivery_tool text,state text,approved_by uuid,evidence jsonb);
CREATE TABLE sal_ops.agent_deliverables(workspace_id uuid,job_id uuid,category text,tool text,commit_lease uuid,stored_at timestamptz);
CREATE TABLE sal_ops.verified_scheduled_evidence(workspace_id uuid,category text,run_id text);
CREATE TABLE sal_ops.service_evidence_policies(id uuid,workspace_id uuid,template_id uuid,expires_at timestamptz,revoked_at timestamptz);
CREATE FUNCTION sal_ops.service_evidence_template_supported(text,text,jsonb) RETURNS bool LANGUAGE sql STABLE AS $$
 SELECT $1='competitive_intelligence' AND $2='npm_download_comparison' AND $3='{"reviewed":true}'
$$;
CREATE FUNCTION sal_ops.service_budget_available(uuid) RETURNS bool LANGUAGE sql STABLE AS $$ SELECT true $$;

\ir 063_competitive_stage_proposal.sql
INSERT INTO sal_ops.workspaces VALUES('11111111-1111-1111-1111-111111111111','fixture'),('22222222-2222-2222-2222-222222222222','other');
INSERT INTO sal_ops.members VALUES
 ('11111111-1111-1111-1111-111111111111','aaaaaaaa-0000-0000-0000-000000000001','founder'),
 ('11111111-1111-1111-1111-111111111111','aaaaaaaa-0000-0000-0000-000000000002','member'),
 ('22222222-2222-2222-2222-222222222222','aaaaaaaa-0000-0000-0000-000000000003','founder');
INSERT INTO sal_ops.activation_envelopes VALUES('11111111-1111-1111-1111-111111111111',
 ARRAY['engineering','quality','architecture','automation','backend','devops','frontend','technical_writing','research','market_research'],now()+interval '5 days',300,NULL);
INSERT INTO sal_ops.service_renewal_policies SELECT workspace_id,eligible_categories,now()-interval '1 day',now()+interval '8 days',196,4,48,1,NULL FROM sal_ops.activation_envelopes;
INSERT INTO sal_ops.job_limits VALUES('11111111-1111-1111-1111-111111111111',false,100,80);
INSERT INTO sal_ops.service_rolling_budgets VALUES('11111111-1111-1111-1111-111111111111',4,48,1,now()+interval '5 days',NULL);
INSERT INTO sal_ops.spend_limits VALUES('11111111-1111-1111-1111-111111111111',0,0,0);
INSERT INTO sal_ops.worker_bindings VALUES('11111111-1111-1111-1111-111111111111','sal_hourly_worker',true);
INSERT INTO sal_ops.agent_controls VALUES('11111111-1111-1111-1111-111111111111','competitive_intelligence');
INSERT INTO sal_ops.jobs VALUES('88888888-8888-8888-8888-888888888888','11111111-1111-1111-1111-111111111111',
 'competitive_intelligence','npm_download_comparison','succeeded','aaaaaaaa-0000-0000-0000-000000000001','{"reviewed":true}');
INSERT INTO sal_ops.agent_deliverables SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),now() FROM sal_ops.jobs;
INSERT INTO sal_ops.verified_scheduled_evidence SELECT workspace_id,category,run
 FROM sal_ops.activation_envelopes CROSS JOIN lateral unnest(eligible_categories) x(category)
 CROSS JOIN lateral unnest(CASE WHEN category='research' THEN ARRAY['51:1','51:2'] ELSE ARRAY['51:1','52:1'] END) y(run);
DO $$ BEGIN
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','service_role','sal_job_worker','sal_hourly_worker']) roles(role)
 WHERE has_function_privilege(role,'public.sal_competitive_intelligence_stage_proposal(text)','execute'))
 THEN RAISE EXCEPTION 'noninteractive role can invoke founder RPC'; END IF;
END $$;
SET ROLE authenticated;
DO $$ BEGIN
  BEGIN
   PERFORM public.sal_competitive_intelligence_stage_proposal('fixture');
   RAISE EXCEPTION 'anonymous call did not fail';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000002',false);
  BEGIN
   PERFORM public.sal_competitive_intelligence_stage_proposal('fixture');
   RAISE EXCEPTION 'ordinary member read private settings';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000003',false);
  BEGIN
   PERFORM public.sal_competitive_intelligence_stage_proposal('fixture');
   RAISE EXCEPTION 'cross-workspace founder read private settings';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$ DECLARE info jsonb; BEGIN
 info:=public.sal_competitive_intelligence_stage_proposal('fixture');
 IF info->>'status' IS DISTINCT FROM 'blocked' OR info->>'baseline_recurring_verified' IS DISTINCT FROM '9'
 OR NOT (info->'blockers' ? 'baseline_recurring_unverified')
 THEN RAISE EXCEPTION 'same scheduler ID retry counted as second distinct run: %',info; END IF;
END $$;
RESET ROLE;
INSERT INTO sal_ops.verified_scheduled_evidence VALUES('11111111-1111-1111-1111-111111111111','research','52:1');
SET ROLE authenticated;
BEGIN READ ONLY;
DO $$ DECLARE info jsonb; BEGIN
 info:=public.sal_competitive_intelligence_stage_proposal('fixture');
 IF info->>'status' IS DISTINCT FROM 'eligible_to_request_approval'
 OR info->>'separate_scope_authorization_required' IS DISTINCT FROM 'true'
 OR info#>'{requested_diff,append_to_standing}' IS DISTINCT FROM '["competitive_intelligence"]'::jsonb
 OR info#>'{requested_diff,append_to_rollout}' IS DISTINCT FROM '["competitive_intelligence"]'::jsonb
 OR info#>>'{unchanged_limits,weekly}' IS DISTINCT FROM '196'
 OR info->>'applies_changes' IS DISTINCT FROM 'false'
 OR info->>'creates_grant' IS DISTINCT FROM 'false'
 OR info->>'starts_work' IS DISTINCT FROM 'false'
 THEN RAISE EXCEPTION 'founder-safe advisory shape incorrect %',info; END IF;
END $$;
COMMIT;
RESET ROLE;
DO $$ BEGIN
 IF EXISTS(SELECT FROM sal_ops.activation_envelopes WHERE 'competitive_intelligence'=ANY(eligible_categories))
 OR EXISTS(SELECT FROM sal_ops.service_renewal_policies WHERE 'competitive_intelligence'=ANY(eligible_categories))
 OR EXISTS(SELECT FROM sal_ops.service_evidence_policies)
 THEN RAISE EXCEPTION 'preview expanded scope or issued authority'; END IF;
END $$;
UPDATE sal_ops.job_limits SET stopped=true;
UPDATE sal_ops.service_renewal_policies SET revoked_at=now();
UPDATE sal_ops.spend_limits SET cap_microusd=1;
UPDATE sal_ops.jobs SET approved_by=NULL;
SET ROLE authenticated;
DO $$ DECLARE info jsonb; BEGIN
 info:=public.sal_competitive_intelligence_stage_proposal('fixture');
 IF info->>'status' IS DISTINCT FROM 'blocked'
 OR NOT (info->'blockers' ?& ARRAY['emergency_stop_or_controls_missing','inactive_or_ending_standing_policy','zero_spend_not_confirmed','reviewed_template_missing'])
 THEN RAISE EXCEPTION 'gates not honored %',info; END IF;
END $$;
RESET ROLE;
