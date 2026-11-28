DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON d.job_id=j.id AND d.workspace_id=j.workspace_id
 WHERE j.request_key='npm-ci' AND j.state='succeeded' AND j.attempts=1 AND j.approved_by IS NOT NULL
 AND d.tool='npm_download_comparison' AND d.body#>>'{source_evidence,packages,0,package}'='react'
 AND d.body#>>'{source_evidence,packages,1,package}'='preact'
 AND (d.body#>>'{source_evidence,packages,0,downloads}')::int>0
 AND (d.body#>>'{source_evidence,packages,1,downloads}')::int>0
 AND EXISTS (SELECT FROM sal_ops.job_events e WHERE e.job_id=j.id AND e.event='succeeded'))
 THEN RAISE EXCEPTION 'missing real npm deliverable or success event'; END IF;
 IF has_function_privilege('authenticated','sal_ops.claim_npm_evidence_job()','EXECUTE')
 THEN RAISE EXCEPTION 'dashboard can claim npm jobs'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$ BEGIN
 IF (SELECT count(*) FROM jsonb_array_elements(public.sal_agent_deliverable_index('test-workspace')) d
 WHERE d->>'tool'='npm_download_comparison' AND d->>'category'='competitive_intelligence')<>1
 THEN RAISE EXCEPTION 'npm deliverable absent from authenticated index'; END IF;
END $$;
RESET ROLE;
