DO $$ BEGIN
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON d.job_id=j.id AND d.workspace_id=j.workspace_id
  WHERE j.request_key='data-forecast-ci' AND j.state='succeeded' AND j.attempts=1 AND j.approved_by IS NOT NULL
    AND d.tool='world_bank_forecast'
    AND d.body->'source_evidence'->>'deliverable_type'='temporal_forecast_model_evaluation'
    AND d.body->'source_evidence'->>'dataset_sha256' ~ '^[0-9a-f]{64}$'
    AND jsonb_array_length(d.body->'source_evidence'->'training')=7
    AND jsonb_array_length(d.body->'source_evidence'->'holdout')=3
    AND (d.body->'source_evidence'->'holdout'->0->>'actual')::numeric>1000000000
    AND d.body->'source_evidence'->'scores' ?& ARRAY['persistence','linear_trend']
    AND EXISTS (SELECT FROM sal_ops.job_events e WHERE e.job_id=j.id AND e.event='succeeded')
 ) THEN RAISE EXCEPTION 'missing real model benchmark or success event'; END IF;
 IF has_function_privilege('authenticated','sal_ops.claim_world_bank_forecast_job()','EXECUTE')
 THEN RAISE EXCEPTION 'dashboard can claim Model Evaluation jobs'; END IF;
END $$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$ BEGIN
 IF (SELECT count(*) FROM jsonb_array_elements(public.sal_agent_deliverable_index('test-workspace')) d
 WHERE d->>'tool'='world_bank_forecast' AND d->>'category'='model_eval')<>1
 THEN RAISE EXCEPTION 'model benchmark absent from authenticated index'; END IF;
END $$;
RESET ROLE;
