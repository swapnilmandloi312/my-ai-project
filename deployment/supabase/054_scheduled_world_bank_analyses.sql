BEGIN;

CREATE FUNCTION sal_ops.is_world_bank_analysis(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE
  WHEN sal_ops.public_evidence_url('market_research','world_bank_indicator',p_request) IS NULL THEN false
  WHEN p_category='data_engineering' AND p_tool='world_bank_quality' THEN true
  WHEN p_category='model_eval' AND p_tool='world_bank_forecast'
  THEN (p_request->>'end_year')::int-(p_request->>'start_year')::int BETWEEN 7 AND 9
  ELSE false
 END
$$;

CREATE OR REPLACE FUNCTION sal_ops.service_evidence_template_supported(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(
  (p_tool='git_revision' AND p_category IN ('engineering','architecture','automation','backend',
   'devops','frontend','quality','technical_writing')
   AND p_request=jsonb_build_object('source_revision',p_request->>'source_revision')
   AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$')
  OR sal_ops.public_evidence_url(p_category,p_tool,p_request) IS NOT NULL,false)
  OR sal_ops.is_world_bank_analysis(p_category,p_tool,p_request)
$$;

CREATE FUNCTION sal_ops.project_world_bank_analysis(p_category text,p_tool text,p_request jsonb,p_series jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE
 context jsonb; observations jsonb; missing_years jsonb; invalid_years jsonb;
 observed int; expected int; training jsonb; holdout jsonb; scores jsonb;
 slope numeric; intercept numeric; last_value numeric; persistence_mae numeric; trend_mae numeric;
BEGIN
 IF NOT sal_ops.is_world_bank_analysis(p_category,p_tool,p_request)
  OR p_series IS NULL OR jsonb_typeof(p_series->'observations') IS DISTINCT FROM 'array'
 THEN RETURN NULL; END IF;
 observations:=p_series->'observations';
 expected:=jsonb_array_length(observations);
 context:=jsonb_build_object('source',p_series->>'source','source_url',p_series->>'source_url',
  'country',p_series->>'country','indicator',p_series->>'indicator','unit',p_series->>'unit');
 SELECT count(value),coalesce(jsonb_agg(year ORDER BY year) FILTER(WHERE value IS NULL),'[]'),
  coalesce(jsonb_agg(year ORDER BY year) FILTER(WHERE
   (p_request->>'indicator'='SP.POP.TOTL' AND value<>trunc(value))
   OR (p_request->>'indicator'='IT.NET.USER.ZS' AND value>100)),'[]')
 INTO observed,missing_years,invalid_years
 FROM jsonb_to_recordset(observations) AS x(year int,value numeric);

 IF p_category='data_engineering' THEN
  RETURN context||jsonb_build_object('deliverable_type','world_bank_series_quality_audit',
   'period',jsonb_build_object('start_year',p_request->'start_year','end_year',p_request->'end_year'),
   'expected_observations',expected,'observed',observed,'missing_years',missing_years,
   'invalid_value_years',invalid_years,
   'quality_status',CASE WHEN missing_years='[]' AND invalid_years='[]' THEN 'checks_passed' ELSE 'review_required' END);
 END IF;
 IF observed<>expected OR expected NOT BETWEEN 8 AND 10 OR invalid_years<>'[]' THEN RETURN NULL; END IF;

 -- Fit on the training partition only. Use numeric arithmetic so independent
 -- re-fetches produce the same projection and holdout errors.
 SELECT jsonb_agg(jsonb_build_object('year',year,'value',actual) ORDER BY year),
  (count(*)*sum(x*actual)-sum(x)*sum(actual))/(count(*)*sum(x*x)-sum(x)*sum(x)),
  (array_agg(actual ORDER BY year DESC))[1]
 INTO training,slope,last_value
 FROM (
  SELECT year,value actual,(year-(p_request->>'start_year')::int)::numeric x
  FROM jsonb_to_recordset(observations) AS row(year int,value numeric)
  WHERE year<=(p_request->>'end_year')::int-3
 ) data;
 SELECT avg(value-slope*(year-(p_request->>'start_year')::int))
 INTO intercept FROM jsonb_to_recordset(training) AS row(year int,value numeric);
 SELECT jsonb_agg(jsonb_build_object('year',year,'actual',actual,
   'persistence',last_value,'linear_trend',trend) ORDER BY year),
  avg(abs(last_value-actual)),avg(abs(trend-actual)),
  jsonb_build_object(
   'persistence',jsonb_build_object('mean_absolute_error',avg(abs(last_value-actual)),
    'max_absolute_error',max(abs(last_value-actual))),
   'linear_trend',jsonb_build_object('mean_absolute_error',avg(abs(trend-actual)),
    'max_absolute_error',max(abs(trend-actual))))
 INTO holdout,persistence_mae,trend_mae,scores
 FROM (
  SELECT year,value actual,intercept+slope*(year-(p_request->>'start_year')::int) trend
  FROM jsonb_to_recordset(observations) AS row(year int,value numeric)
  WHERE year>(p_request->>'end_year')::int-3
 ) data;
 RETURN context||jsonb_build_object('deliverable_type','temporal_forecast_model_evaluation',
  'training',training,'holdout',holdout,'linear_trend_per_year',slope,'scores',scores,
  'dataset_sha256',encode(sha256(convert_to(observations::text,'UTF8')),'hex'),
  'lowest_holdout_mae',CASE WHEN trend_mae<persistence_mae THEN 'linear_trend' ELSE 'persistence' END,
  'selection_rule','Lowest mean absolute error on three held-out years; ties favor persistence.',
  'scope','One historical series and one fixed holdout; results may change when the source revises data.');
END $$;

CREATE OR REPLACE FUNCTION sal_ops.database_scheduled_source(p_category text,p_tool text,p_request jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE url text; response record;
BEGIN
 IF NOT sal_ops.service_evidence_template_supported(p_category,p_tool,p_request) THEN RETURN NULL; END IF;
 IF p_tool='git_revision' THEN
  RETURN sal_ops.database_pilot_source(p_category,p_request->>'source_revision');
 END IF;
 IF sal_ops.is_world_bank_analysis(p_category,p_tool,p_request) THEN
  RETURN sal_ops.project_world_bank_analysis(p_category,p_tool,p_request,
   sal_ops.database_scheduled_source('market_research','world_bank_indicator',p_request));
 END IF;
 url:=sal_ops.public_evidence_url(p_category,p_tool,p_request);
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 SELECT * INTO response FROM sal_github_http.http(('GET',url,
  ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
 IF response.status IS DISTINCT FROM 200 OR octet_length(response.content)>2097152 THEN RETURN NULL; END IF;
 RETURN sal_ops.normalize_public_evidence(p_category,p_tool,p_request,response.content::jsonb);
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION sal_ops.is_world_bank_analysis(text,text,jsonb),
 sal_ops.project_world_bank_analysis(text,text,jsonb,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

ALTER TABLE sal_ops.jobs DROP CONSTRAINT jobs_request_identity,
 ADD CONSTRAINT jobs_request_identity CHECK (
  (requested_by IS NOT NULL AND service_policy_id IS NULL)
  OR (requested_by IS NULL AND service_policy_id IS NOT NULL AND approved_by IS NULL AND
    ((category IN ('engineering','architecture','automation','backend','devops','frontend','quality','technical_writing')
       AND delivery_tool IS NOT DISTINCT FROM 'git_revision')
     OR (category='research' AND delivery_tool IS NOT DISTINCT FROM 'crossref_doi')
     OR (category='market_research' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_indicator')
     OR (category='data_engineering' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_quality')
     OR (category='model_eval' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_forecast')))
 );

COMMIT;
