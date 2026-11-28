DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.agent_deliverables d JOIN sal_ops.jobs j ON j.id=d.job_id
 WHERE j.request_key='ceo-ci-auto-stage-brief' AND jsonb_array_length(d.body->'source_evidence'->'proposals')=5)<>1
 THEN RAISE EXCEPTION 'fresh brief missing five test candidates'; END IF;
END $$;
UPDATE sal_ops.job_limits SET attempt_limit=attempts_used WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>0 THEN RAISE EXCEPTION 'attempt cap bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE sal_ops.job_limits SET stopped=true,attempt_limit=attempts_used+5
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>0 THEN RAISE EXCEPTION 'emergency stop bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+1
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>1 THEN RAISE EXCEPTION 'remaining attempts bound ignored'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+5
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>2 THEN RAISE EXCEPTION 'tick cap failed'; END IF;
 IF sal_ops.stage_ceo_delegations()<>2 THEN RAISE EXCEPTION 'remaining recommendations not staged'; END IF;
 IF sal_ops.stage_ceo_delegations()<>0 THEN RAISE EXCEPTION 'replayed brief created more jobs'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs child JOIN sal_ops.jobs brief ON brief.id=child.parent_id
 WHERE brief.request_key='ceo-ci-auto-stage-brief'
 AND child.state='pending' AND child.attempts=0 AND child.approved_by IS NULL)<>5
 THEN RAISE EXCEPTION 'staged job bypassed approval or lost provenance'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
SELECT public.sal_set_ceo_staging('test-workspace',false);
RESET ROLE;
DO $$ BEGIN
 IF EXISTS(SELECT FROM sal_ops.ceo_staging_policies) THEN RAISE EXCEPTION 'policy opt-out not persisted'; END IF;
END $$;
