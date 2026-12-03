BEGIN;

-- Admit only literal, small public requests. URL components contain no raw
-- escaping, delimiters, credentials, arbitrary hostnames, or user content.
CREATE FUNCTION sal_ops.public_evidence_url(p_category text,p_tool text,p_request jsonb)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE
  WHEN p_category='research' AND p_tool='crossref_doi'
   AND jsonb_typeof(p_request->'doi')='string'
   AND p_request=jsonb_build_object('doi',p_request->>'doi')
   AND p_request->>'doi' ~* '^10[.][0-9]{4,9}/[-._/0-9a-z]{1,152}$'
   AND p_request->>'doi' !~ '(^|/)[.]{1,2}(/|$)'
  THEN 'https://api.crossref.org/works/'||replace(p_request->>'doi','/','%2F')
  WHEN p_category='market_research' AND p_tool='world_bank_indicator'
   AND p_request=jsonb_build_object('country',p_request->'country','indicator',p_request->'indicator',
     'start_year',p_request->'start_year','end_year',p_request->'end_year')
   AND jsonb_typeof(p_request->'country')='string' AND p_request->>'country' ~ '^[A-Z]{3}$'
   AND p_request->>'indicator' IN ('SP.POP.TOTL','IT.NET.USER.ZS','NY.GDP.PCAP.CD')
   AND CASE WHEN jsonb_typeof(p_request->'start_year')='number' AND jsonb_typeof(p_request->'end_year')='number'
     AND p_request->>'start_year' ~ '^[0-9]{4}$' AND p_request->>'end_year' ~ '^[0-9]{4}$'
    THEN (p_request->>'start_year')::int>=1960 AND (p_request->>'end_year')::int<=2100
     AND (p_request->>'end_year')::int-(p_request->>'start_year')::int BETWEEN 0 AND 9
    ELSE false END
  THEN 'https://api.worldbank.org/v2/country/'||(p_request->>'country')||'/indicator/'||
   (p_request->>'indicator')||'?date='||(p_request->>'start_year')||':'||(p_request->>'end_year')||'&format=json&per_page=10&source=2'
 END
$$;

CREATE FUNCTION sal_ops.service_evidence_template_supported(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(
  (p_tool='git_revision' AND p_category IN ('engineering','architecture','automation','backend',
   'devops','frontend','quality','technical_writing')
   AND p_request=jsonb_build_object('source_revision',p_request->>'source_revision')
   AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$')
  OR sal_ops.public_evidence_url(p_category,p_tool,p_request) IS NOT NULL,false)
$$;

-- Keep source normalization pure so the same contract can be tested without
-- network credentials. Re-fetch and compare these facts at verification time.
CREATE FUNCTION sal_ops.normalize_public_evidence(p_category text,p_tool text,p_request jsonb,p_response jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE url text; record jsonb; title text; year text; series jsonb; latest jsonb;
 first_year int; last_year int; item jsonb; data_year int; seen int[]:=ARRAY[]::int[];
BEGIN
 url:=sal_ops.public_evidence_url(p_category,p_tool,p_request);
 IF url IS NULL THEN RETURN NULL; END IF;
 IF p_tool='crossref_doi' THEN
  record:=p_response->'message';
  IF p_response->>'status' IS DISTINCT FROM 'ok' OR
    lower(record->>'DOI') IS DISTINCT FROM lower(p_request->>'doi') THEN RETURN NULL; END IF;
  IF jsonb_typeof(record->'title'->0) IS DISTINCT FROM 'string' THEN RETURN NULL; END IF;
  title:=btrim(regexp_replace(left(record->'title'->>0,500),'[[:cntrl:]]','','g'));
  IF title='' THEN RETURN NULL; END IF;
  year:=record->'issued'->'date-parts'->0->>0;
  RETURN jsonb_build_object('deliverable_type','bibliographic_record','source','crossref',
   'doi',lower(p_request->>'doi'),'citation_url','https://doi.org/'||lower(p_request->>'doi'),
   'title',title,'publication',left(coalesce(record->'container-title'->>0,''),500),
   'publication_year',CASE WHEN year ~ '^[0-9]{1,4}$' AND year<>'0' THEN year::int ELSE NULL END,
   'work_type',left(coalesce(record->>'type',''),64));
 END IF;

 IF jsonb_typeof(p_response) IS DISTINCT FROM 'array' OR jsonb_array_length(p_response)<>2
  OR p_response->0->>'pages' IS DISTINCT FROM '1'
  OR jsonb_typeof(p_response->1) IS DISTINCT FROM 'array' OR jsonb_array_length(p_response->1)>10
 THEN RETURN NULL; END IF;
 first_year:=(p_request->>'start_year')::int;
 last_year:=(p_request->>'end_year')::int;
 FOR item IN SELECT value FROM jsonb_array_elements(p_response->1) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object'
   OR item->>'countryiso3code' IS DISTINCT FROM p_request->>'country'
   OR item->'indicator'->>'id' IS DISTINCT FROM p_request->>'indicator'
   OR (item->>'date' ~ '^[0-9]{4}$') IS DISTINCT FROM true
   OR jsonb_typeof(item->'value') IS NULL OR jsonb_typeof(item->'value') NOT IN ('number','null')
  THEN RETURN NULL; END IF;
  data_year:=(item->>'date')::int;
  IF data_year NOT BETWEEN first_year AND last_year OR data_year=ANY(seen)
   OR (jsonb_typeof(item->'value')='number' AND (item->>'value')::numeric NOT BETWEEN 0 AND 1e16)
  THEN RETURN NULL; END IF;
  seen:=array_append(seen,data_year);
 END LOOP;
 IF cardinality(seen)=0 THEN RETURN NULL; END IF;
 SELECT jsonb_agg(jsonb_build_object('year',y,'value',x.entry->'value') ORDER BY y) INTO series
 FROM generate_series(first_year,last_year) y
 LEFT JOIN LATERAL (SELECT value entry FROM jsonb_array_elements(p_response->1) WHERE value->>'date'=y::text) x ON true;
 SELECT value INTO latest FROM jsonb_array_elements(series) WITH ORDINALITY r(value,n)
 WHERE jsonb_typeof(value->'value')='number' ORDER BY n DESC LIMIT 1;
 IF latest IS NULL THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('deliverable_type','market_indicator_series','source','World Bank World Development Indicators',
  'source_url',url,'country',p_request->>'country','indicator',p_request->>'indicator',
  'label',CASE p_request->>'indicator' WHEN 'SP.POP.TOTL' THEN 'Population'
   WHEN 'IT.NET.USER.ZS' THEN 'Internet use' ELSE 'GDP per capita' END,
  'unit',CASE p_request->>'indicator' WHEN 'SP.POP.TOTL' THEN 'people'
   WHEN 'IT.NET.USER.ZS' THEN 'percent of population' ELSE 'current USD' END,
  'observations',series,'latest_observed',latest);
EXCEPTION WHEN data_exception THEN RETURN NULL;
END $$;

CREATE FUNCTION sal_ops.database_scheduled_source(p_category text,p_tool text,p_request jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE url text; response record;
BEGIN
 IF NOT sal_ops.service_evidence_template_supported(p_category,p_tool,p_request) THEN RETURN NULL; END IF;
 IF p_tool='git_revision' THEN
  RETURN sal_ops.database_pilot_source(p_category,p_request->>'source_revision');
 END IF;
 url:=sal_ops.public_evidence_url(p_category,p_tool,p_request);
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 SELECT * INTO response FROM sal_github_http.http(('GET',url,
  ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
 IF response.status IS DISTINCT FROM 200 OR octet_length(response.content)>2097152 THEN RETURN NULL; END IF;
 RETURN sal_ops.normalize_public_evidence(p_category,p_tool,p_request,response.content::jsonb);
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION sal_ops.public_evidence_url(text,text,jsonb),
 sal_ops.service_evidence_template_supported(text,text,jsonb),
 sal_ops.normalize_public_evidence(text,text,jsonb,jsonb),
 sal_ops.database_scheduled_source(text,text,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

ALTER TABLE sal_ops.jobs DROP CONSTRAINT jobs_request_identity,
 ADD CONSTRAINT jobs_request_identity CHECK (
  (requested_by IS NOT NULL AND service_policy_id IS NULL)
  OR (requested_by IS NULL AND service_policy_id IS NOT NULL AND approved_by IS NULL AND
    ((category IN ('engineering','architecture','automation','backend','devops','frontend','quality','technical_writing')
       AND delivery_tool IS NOT DISTINCT FROM 'git_revision')
     OR (category='research' AND delivery_tool IS NOT DISTINCT FROM 'crossref_doi')
     OR (category='market_research' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_indicator')))
 );

CREATE OR REPLACE FUNCTION sal_ops.grant_service_evidence(p_slug text,p_template uuid,p_hours int,p_runs int)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE w uuid; grant_id uuid;
BEGIN
 IF p_hours IS NULL OR p_hours NOT BETWEEN 1 AND 24 OR p_runs IS NULL OR p_runs NOT BETWEEN 1 AND 24
 THEN RAISE EXCEPTION 'invalid service policy bounds'; END IF;
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  WHERE j.workspace_id=w AND j.id=p_template AND j.state='succeeded' AND j.approved_by IS NOT NULL
  AND d.tool=j.delivery_tool AND d.commit_lease IS NOT NULL
  AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
 ) THEN RAISE EXCEPTION 'reviewed public evidence template required'; END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.worker_bindings WHERE role_name='sal_hourly_worker' AND workspace_id=w AND enabled)
 THEN RAISE EXCEPTION 'enabled scoped worker binding required'; END IF;
 IF EXISTS (SELECT FROM sal_ops.service_evidence_policies WHERE workspace_id=w AND template_id=p_template
   AND revoked_at IS NULL AND expires_at>clock_timestamp())
 THEN RAISE EXCEPTION 'active service policy already exists'; END IF;
 INSERT INTO sal_ops.service_evidence_policies(workspace_id,template_id,worker_role,expires_at,remaining)
 VALUES(w,p_template,'sal_hourly_worker',clock_timestamp()+make_interval(hours=>p_hours),p_runs)
 RETURNING id INTO grant_id;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,p_template,'service_authorization_granted',jsonb_build_object('policy_id',grant_id,'actor',session_user,
   'worker','sal_hourly_worker','hours',p_hours,'maximum_occurrences',p_runs,'additional_spend_cap',0));
 RETURN grant_id;
END $$;

CREATE OR REPLACE FUNCTION sal_ops.advance_production_activation(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 verified int; target int; candidate record; grants int:=0; category_count int; policy_id uuid;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO env FROM sal_ops.activation_envelopes WHERE workspace_id=w FOR UPDATE;
 IF NOT FOUND OR env.revoked_at IS NOT NULL OR env.expires_at<=clock_timestamp() OR lim.stopped
 OR lim.attempts_used>=env.max_total_attempts
 OR NOT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=w
   AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN jsonb_build_object('status','blocked','grants',0); END IF;

 SELECT count(*) INTO verified FROM (
  SELECT category FROM sal_ops.verified_scheduled_evidence
  WHERE workspace_id=w AND category=ANY(env.eligible_categories) GROUP BY category HAVING count(*)>=2
 ) per_category;
 target:=least(cardinality(env.eligible_categories),
   CASE WHEN verified>=20 THEN 40 WHEN verified>=10 THEN 20 WHEN verified>=5 THEN 10 WHEN verified>=2 THEN 5 ELSE 2 END);
 IF env.expires_at<clock_timestamp()+interval '6 hours' THEN
  RETURN jsonb_build_object('status','envelope_ending','verified',verified,'target',target,'grants',0);
 END IF;

 -- The current production broker supports only reviewed public templates.
 -- Use the latest policy per category to honor revocation and explicit pauses.
 FOR candidate IN
  WITH eligible AS (
   SELECT DISTINCT ON (j.category) j.category,j.id,d.stored_at
   FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
   WHERE j.workspace_id=w AND j.state='succeeded' AND j.approved_by IS NOT NULL
    AND d.commit_lease IS NOT NULL AND d.tool=j.delivery_tool
    AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
    AND j.category=ANY(env.eligible_categories)
   ORDER BY j.category,d.stored_at DESC,j.id
  ), ranked AS (
   SELECT e.*,row_number() OVER(ORDER BY array_position(env.eligible_categories,e.category)) rank
   FROM eligible e
  )
  SELECT r.*,a.paused,prior.id prior_id,prior.revoked_at,prior.expires_at
  FROM ranked r JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=r.category
  LEFT JOIN LATERAL (
   SELECT p.id,p.revoked_at,p.expires_at FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.jobs t ON t.workspace_id=p.workspace_id AND t.id=p.template_id
   WHERE p.workspace_id=w AND t.category=r.category ORDER BY p.expires_at DESC,p.id LIMIT 1
  ) prior ON true
  WHERE r.rank<=target
  ORDER BY r.rank
 LOOP
  EXIT WHEN lim.attempts_used+2*(grants+1)>env.max_total_attempts;
  IF EXISTS(SELECT FROM sal_ops.jobs WHERE workspace_id=w AND category=candidate.category AND state IN ('pending','queued','running'))
  THEN CONTINUE; END IF;
  IF candidate.prior_id IS NULL THEN
   IF verified<2 THEN CONTINUE; END IF;
  ELSE
   IF candidate.paused OR candidate.revoked_at IS NOT NULL OR candidate.expires_at>clock_timestamp() THEN CONTINUE; END IF;
   SELECT count(*) INTO category_count
   FROM sal_ops.verified_scheduled_evidence v JOIN sal_ops.jobs j ON j.id=v.job_id AND j.workspace_id=v.workspace_id
   WHERE v.workspace_id=w AND j.service_policy_id=candidate.prior_id;
   IF category_count<2 THEN CONTINUE; END IF;
  END IF;
  policy_id:=sal_ops.grant_service_evidence(p_slug,candidate.id,6,2);
  UPDATE sal_ops.service_evidence_policies SET controller_grant=true WHERE id=policy_id;
  UPDATE sal_ops.agent_controls SET paused=false,revision=revision+1,updated_at=clock_timestamp()
  WHERE workspace_id=w AND category=candidate.category AND paused;
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,candidate.id,'activation_controller_grant',
    jsonb_build_object('actor',session_user,'category',candidate.category,'target',target,'maximum_occurrences',2));
  grants:=grants+1;
 END LOOP;
 IF grants>0 THEN
  UPDATE sal_ops.job_limits SET attempt_limit=least(env.max_total_attempts,greatest(attempt_limit,attempts_used)+2*grants)
  WHERE workspace_id=w;
 END IF;
 RETURN jsonb_build_object('status','evaluated','verified',verified,'target',target,'grants',grants);
END $$;

CREATE OR REPLACE FUNCTION sal_ops.run_database_evidence_fallback(p_slug text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; item record; v_run bigint; v_job uuid; lease uuid; payload jsonb; completed int:=0;
BEGIN
 SELECT r.runid INTO v_run FROM cron.job_run_details r JOIN cron.job c USING(jobid)
 WHERE c.jobname='swapnil-ai-labs-database-evidence-fallback' AND c.active
  AND r.status='running' AND r.job_pid=pg_backend_pid() AND r.username=session_user
 ORDER BY r.runid DESC LIMIT 1;
 IF NOT FOUND THEN RETURN 0; END IF;
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=w
   AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN 0; END IF;
 FOR item IN
  SELECT candidate.id,candidate.category,candidate.evidence,candidate.delivery_tool FROM (
  SELECT DISTINCT ON (j.category) p.id,j.category,j.evidence,j.delivery_tool,p.next_due
  FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.worker_bindings b ON b.role_name=p.worker_role AND b.workspace_id=w AND b.enabled
  JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
  JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=j.category AND NOT a.paused
  JOIN sal_ops.activation_envelopes e ON e.workspace_id=w AND e.revoked_at IS NULL
    AND e.expires_at>clock_timestamp() AND j.category=ANY(e.eligible_categories)
  WHERE p.workspace_id=w AND p.revoked_at IS NULL AND p.remaining>0 AND p.expires_at>clock_timestamp()
   AND p.next_due<=clock_timestamp()
   AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
   AND (j.delivery_tool<>'git_revision' OR NOT EXISTS(
    SELECT FROM sal_ops.job_events WHERE workspace_id=w AND event='hosted_evidence_claim'
    AND detail->>'event'='schedule' AND recorded_at>clock_timestamp()-interval '90 minutes'))
   AND NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN ('queued','running','pending'))
  ORDER BY j.category,p.next_due,p.id
  ) candidate ORDER BY candidate.next_due,candidate.id LIMIT 4
 LOOP
  UPDATE sal_ops.job_limits SET attempts_used=attempts_used+1
  WHERE workspace_id=w AND NOT stopped AND attempts_used<attempt_limit
  AND attempts_used<(SELECT max_total_attempts FROM sal_ops.activation_envelopes WHERE workspace_id=w);
  EXIT WHEN NOT FOUND;
  lease:=gen_random_uuid();
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id,attempts,lease_id,lease_until)
  VALUES(w,item.category,'db-cron:'||v_run||':'||item.category,item.evidence,item.delivery_tool,'running',item.id,1,lease,clock_timestamp()+interval '20 seconds')
  RETURNING id INTO v_job;
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,v_job,'database_scheduled_claim',jsonb_build_object('run_id',v_run,'lease',lease,'actor',session_user,'policy_id',item.id));
  payload:=sal_ops.database_scheduled_source(item.category,item.delivery_tool,item.evidence);
  IF payload IS NULL OR NOT EXISTS(SELECT FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.activation_envelopes e ON e.workspace_id=p.workspace_id
   WHERE p.id=item.id AND p.revoked_at IS NULL AND p.expires_at>clock_timestamp()
    AND e.revoked_at IS NULL AND e.expires_at>clock_timestamp())
   OR NOT EXISTS(SELECT FROM sal_ops.jobs WHERE id=v_job AND state='running' AND lease_id=lease AND lease_until>clock_timestamp())
  THEN
   UPDATE sal_ops.jobs SET state='failed',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
   INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
   VALUES(w,v_job,'evidence_attempt_failure',jsonb_build_object('reason','database_fallback_source_unavailable','attempt',1));
   CONTINUE;
  END IF;
  UPDATE sal_ops.service_evidence_policies SET remaining=remaining-1,next_due=clock_timestamp()+interval '55 minutes' WHERE id=item.id;
  INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
  VALUES(w,v_job,item.category,item.delivery_tool,jsonb_build_object('category',item.category,'tool',item.delivery_tool,'kind','evidence_review',
    'requires_review',true,'recorded_evidence',item.evidence,'source_evidence',payload),lease);
  UPDATE sal_ops.jobs SET state='succeeded',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
  completed:=completed+1;
 END LOOP;
 RETURN completed;
END $$;

CREATE OR REPLACE FUNCTION sal_ops.verify_database_evidence_fallback(p_slug text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE x record; verified int:=0;
BEGIN
 FOR x IN
  SELECT j.workspace_id,j.id,j.category,j.evidence,j.delivery_tool,d.body,e.detail->>'run_id' run_id
  FROM sal_ops.workspaces w JOIN sal_ops.jobs j ON j.workspace_id=w.id
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  JOIN sal_ops.job_events e ON e.workspace_id=w.id AND e.job_id=j.id AND e.event='database_scheduled_claim'
  JOIN cron.job_run_details r ON r.runid::text=e.detail->>'run_id' AND r.status='succeeded'
  JOIN cron.job c ON c.jobid=r.jobid AND c.jobname='swapnil-ai-labs-database-evidence-fallback'
  WHERE w.slug=p_slug AND j.state='succeeded' AND j.service_policy_id IS NOT NULL
   AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
   AND d.tool=j.delivery_tool
   AND e.detail->>'lease'=d.commit_lease::text AND d.stored_at BETWEEN r.start_time AND r.end_time
   AND d.body->'recorded_evidence'=j.evidence
   AND NOT EXISTS(SELECT FROM sal_ops.verified_scheduled_evidence v WHERE v.workspace_id=w.id AND v.job_id=j.id)
  ORDER BY d.stored_at LIMIT 4
 LOOP
  IF sal_ops.database_scheduled_source(x.category,x.delivery_tool,x.evidence) IS DISTINCT FROM x.body->'source_evidence'
  THEN CONTINUE; END IF;
  INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
  VALUES(x.workspace_id,x.id,x.category,'9'||lpad(x.run_id,18,'0')||':1','database_schedule') ON CONFLICT DO NOTHING;
  IF FOUND THEN verified:=verified+1; END IF;
 END LOOP;
 RETURN verified;
END $$;

COMMIT;
