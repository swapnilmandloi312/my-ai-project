-- This fixture commits so independent worker sessions can contend for its lease.
BEGIN;
SELECT current_database() = 'sal_claim_race' AS disposable \gset
\if :disposable
\else
  \quit 1
\endif
INSERT INTO sal_ops.workspaces(id,slug) VALUES
 ('33333333-3333-3333-3333-333333333333','claim-race-fixture'),
 ('44444444-4444-4444-4444-444444444444','claim-race-neighbor');
SELECT '33333333-3333-3333-3333-333333333333'::uuid AS w,
 '44444444-4444-4444-4444-444444444444'::uuid AS neighbor,
 'aaaaaaaa-0000-0000-0000-000000000001'::uuid AS founder \gset

INSERT INTO sal_ops.job_limits(workspace_id,stopped,attempt_limit) VALUES(:'w',false,4),(:'neighbor',false,4);
INSERT INTO sal_ops.spend_limits(workspace_id) VALUES(:'w');
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(:'w',ARRAY['engineering','quality'],now()+interval '1 day',4);
INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(:'w',2,2,1,now()+interval '1 day');
INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(:'w',ARRAY['engineering','quality'],now()-interval '1 hour',now()+interval '1 day',2,2,2,1);
INSERT INTO sal_ops.worker_bindings(role_name,workspace_id)
 VALUES('sal_hourly_worker',:'w') ON CONFLICT(role_name) DO UPDATE SET workspace_id=excluded.workspace_id,enabled=true;

INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 SELECT key, ARRAY(SELECT jsonb_array_elements_text(value)) FROM jsonb_each(:'profiles'::jsonb)
 ON CONFLICT(category) DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 SELECT :'w',key,key NOT IN ('engineering','quality') FROM jsonb_object_keys(:'profiles'::jsonb) AS key;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused) VALUES(:'neighbor','engineering',false);
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state,created_at)
 SELECT workspace_id,category,'race-fixture-'||category,:'founder',:'founder',
  jsonb_build_object('source_revision',repeat('a',40)),'git_revision','queued',
  CASE WHEN workspace_id=:'neighbor' OR paused THEN now()-interval '2 days'
       WHEN category='engineering' THEN now()-interval '1 day' ELSE now() END
 FROM sal_ops.agent_controls WHERE workspace_id IN (:'w',:'neighbor');
COMMIT;
