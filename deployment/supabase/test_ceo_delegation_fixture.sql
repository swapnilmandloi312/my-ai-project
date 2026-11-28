INSERT INTO sal_ops.agent_profiles(category,required_evidence) VALUES ('ceo',ARRAY['snapshot'])
ON CONFLICT (category) DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','ceo',false)
ON CONFLICT (workspace_id,category) DO UPDATE SET paused=false;
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+5
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
SELECT public.sal_job_command('test-workspace','approve',jsonb_build_object('id',
 public.sal_submit_evidence_job('test-workspace','ceo','ceo-ci-brief','{"snapshot":"workspace"}')));
RESET ROLE;
