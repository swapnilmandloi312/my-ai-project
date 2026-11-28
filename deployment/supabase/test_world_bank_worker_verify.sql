DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON d.job_id=j.id AND d.workspace_id=j.workspace_id
 WHERE j.request_key='world-bank-ci' AND j.state='succeeded' AND j.attempts=1 AND j.approved_by IS NOT NULL
 AND d.tool='world_bank_indicator'
 AND d.body->'source_evidence'->>'country'='IND'
 AND d.body->'source_evidence'->>'indicator'='SP.POP.TOTL'
 AND d.body->'source_evidence'->'latest_observed'->>'year'='2023'
 AND (d.body->'source_evidence'->'latest_observed'->>'value')::numeric>1300000000
 AND EXISTS (SELECT FROM sal_ops.job_events e WHERE e.job_id=j.id AND e.event='succeeded'))
 THEN RAISE EXCEPTION 'missing real World Bank deliverable or success event'; END IF;
 IF has_function_privilege('authenticated','sal_ops.claim_world_bank_evidence_job()','EXECUTE')
 THEN RAISE EXCEPTION 'dashboard can claim World Bank jobs'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$ BEGIN
 IF (SELECT count(*) FROM jsonb_array_elements(public.sal_agent_deliverable_index('test-workspace')) d
 WHERE d->>'tool'='world_bank_indicator' AND d->>'category'='market_research')<>1
 THEN RAISE EXCEPTION 'World Bank deliverable absent from authenticated index'; END IF;
END $$;
RESET ROLE;
