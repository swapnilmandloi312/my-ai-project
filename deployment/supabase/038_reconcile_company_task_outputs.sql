BEGIN;
CREATE TABLE sal_ops.company_task_reviews (
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 task_id text NOT NULL,
 job_id uuid NOT NULL,
 summary jsonb NOT NULL CHECK(jsonb_typeof(summary)='object'),
 reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(workspace_id,task_id),
 FOREIGN KEY(workspace_id,job_id) REFERENCES sal_ops.agent_deliverables(workspace_id,job_id)
);
ALTER TABLE sal_ops.company_task_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.company_task_reviews FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.verify_forecast_task(a jsonb, request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 WITH training AS (
  SELECT (x->>'year')::int y,(x->>'value')::double precision v
  FROM jsonb_array_elements(a->'training') x
 ), fit AS (
  SELECT count(*) n,count(distinct y) distinct_n,min(y) first,max(y) last,
   regr_slope(v,y) slope,regr_intercept(v,y) intercept,(array_agg(v ORDER BY y DESC))[1] last_value
  FROM training
 ), holdout AS (
  SELECT (x->>'year')::int y,(x->>'actual')::double precision v,
   (x->>'linear_trend')::double precision trend,(x->>'persistence')::double precision persistence
  FROM jsonb_array_elements(a->'holdout') x
 ), check_scores AS (
  SELECT count(*) n,count(distinct y) distinct_n,min(y) first,max(y) last,
   bool_and(abs(trend-(fit.intercept+fit.slope*y))<0.001 AND persistence=fit.last_value) predictions,
   avg(abs(trend-v)) trend_mae,avg(abs(persistence-v)) persistence_mae,
   max(abs(trend-v)) trend_max,max(abs(persistence-v)) persistence_max
  FROM holdout CROSS JOIN fit
 )
 SELECT coalesce(a->>'deliverable_type'='temporal_forecast_model_evaluation'
  AND a->>'country'=request->>'country' AND a->>'indicator'=request->>'indicator'
  AND a->>'dataset_sha256'~'^[a-f0-9]{64}$'
  AND fit.n=fit.distinct_n AND fit.n=fit.last-fit.first+1
  AND fit.first=(request->>'start_year')::int AND fit.last+1=s.first
  AND s.n=3 AND s.distinct_n=3 AND s.last-s.first=2 AND s.last=(request->>'end_year')::int
  AND s.predictions
  AND abs(s.trend_mae-(a->'scores'->'linear_trend'->>'mean_absolute_error')::double precision)<0.001
  AND abs(s.persistence_mae-(a->'scores'->'persistence'->>'mean_absolute_error')::double precision)<0.001
  AND abs(s.trend_max-(a->'scores'->'linear_trend'->>'max_absolute_error')::double precision)<0.001
  AND abs(s.persistence_max-(a->'scores'->'persistence'->>'max_absolute_error')::double precision)<0.001
  AND a->>'lowest_holdout_mae'=CASE WHEN s.trend_mae<s.persistence_mae THEN 'linear_trend' ELSE 'persistence' END,false)
 FROM fit CROSS JOIN check_scores s
$$;

CREATE FUNCTION sal_ops.reconcile_company_task_outputs(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; r record; a jsonb; expected jsonb; verified boolean; completed int:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('completed',0,'status','blocked'); END IF;
 FOR r IN
  SELECT t.task_id,t.category,j.id,j.evidence,d.body,d.stored_at
  FROM sal_ops.tasks t JOIN sal_ops.jobs j ON (j.workspace_id,j.category)=(t.workspace_id,t.category)
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  WHERE t.workspace_id=w AND t.status IN ('pending','in_progress')
   AND t.task_id IN ('ceo-evidence-gap-model_eval','ceo-evidence-gap-product')
   AND t.task_id='ceo-evidence-gap-'||j.category
   AND j.state='succeeded' AND j.approved_by IS NOT NULL AND d.commit_lease IS NOT NULL
   AND d.body->'recorded_evidence'=j.evidence AND d.stored_at>=t.updated_at
   AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='succeeded')
  ORDER BY d.stored_at,j.id LIMIT 8
 LOOP
  a:=r.body->'source_evidence';
  BEGIN
   IF r.category='model_eval' THEN
    verified:=sal_ops.verify_forecast_task(a,r.evidence);
    expected:=jsonb_build_object('method','independent PostgreSQL regression and holdout recomputation',
     'winner',a->>'lowest_holdout_mae','scores',a->'scores','source_url',a->>'source_url');
   ELSE
    SELECT coalesce(jsonb_agg(category ORDER BY category),'[]'::jsonb) INTO expected
    FROM (
     SELECT DISTINCT q.category
     FROM sal_ops.jobs q JOIN sal_ops.agent_deliverables d2 ON (q.workspace_id,q.id)=(d2.workspace_id,d2.job_id)
     WHERE q.workspace_id=w AND q.approved_by IS NOT NULL AND d2.stored_at<=(a->>'observed_at')::timestamptz
      AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=q.id
        AND e.event='succeeded' AND e.recorded_at<=(a->>'observed_at')::timestamptz)
    ) categories;
    verified:=a->>'kind'='product_production_readiness' AND a->'verified_categories'=expected
     AND a->'verified_category_count'=to_jsonb(jsonb_array_length(expected))
     AND a->>'customer_adoption_status'='unmeasured'
     AND (a->>'observed_at')::timestamptz<=r.stored_at;
    expected:=jsonb_build_object('method','independent historical production category reconciliation',
     'verified_categories',expected,'customer_adoption_status','unmeasured');
   END IF;
  EXCEPTION WHEN data_exception THEN verified:=false;
  END;
  IF NOT coalesce(verified,false) THEN CONTINUE; END IF;
  INSERT INTO sal_ops.company_task_reviews(workspace_id,task_id,job_id,summary)
  VALUES(w,r.task_id,r.id,expected) ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=clock_timestamp(),
   evidence_refs=evidence_refs||jsonb_build_array(r.id::text)
  WHERE workspace_id=w AND task_id=r.task_id;
  completed:=completed+1;
 END LOOP;
 RETURN jsonb_build_object('completed',completed,'status','evaluated');
END $$;
REVOKE ALL ON FUNCTION sal_ops.verify_forecast_task(jsonb,jsonb),sal_ops.reconcile_company_task_outputs(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
