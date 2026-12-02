BEGIN;
CREATE OR REPLACE FUNCTION sal_ops.database_pilot_source(p_category text,p_revision text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE response record; payload jsonb; files jsonb; tests jsonb; output jsonb; components jsonb; workflow_paths jsonb; python_paths jsonb; sql_paths jsonb; base constant text:='https://api.github.com/repos/swapnilmandloi312/my-ai-project';
BEGIN
 IF p_category NOT IN ('engineering','quality','architecture','automation','backend','devops','frontend','technical_writing') OR (p_revision ~ '^[a-f0-9]{40}$') IS DISTINCT FROM true THEN RETURN NULL; END IF;
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 SELECT * INTO response FROM sal_github_http.http(('GET',base||'/commits/'||p_revision||'?per_page=30',
  ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
 IF response.status<>200 THEN RETURN NULL; END IF;
 payload:=response.content::jsonb;
 IF payload->>'sha' IS DISTINCT FROM p_revision OR jsonb_typeof(payload->'files') IS DISTINCT FROM 'array'
 OR jsonb_typeof(payload->'stats'->'additions') IS DISTINCT FROM 'number'
 OR jsonb_typeof(payload->'stats'->'deletions') IS DISTINCT FROM 'number'
 OR EXISTS(SELECT FROM unnest(response.headers) h WHERE lower(h.field)='link' AND h.value LIKE '%rel="next"%')
 THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(f->'filename' ORDER BY n),'[]'::jsonb),
  coalesce(jsonb_agg(f->'filename' ORDER BY n) FILTER
   (WHERE f->>'filename'~'(^|/)test_[^/]*$|(_test[.]py|-test[.]mjs|[.]test[.]js)$|(^|/)tests/'),'[]'::jsonb)
 INTO files,tests FROM jsonb_array_elements(payload->'files') WITH ORDINALITY x(f,n);
 WITH changed AS (
  SELECT p,n,p~'(^|/)test_[^/]*$|(_test[.]py|-test[.]mjs|[.]test[.]js)$|(^|/)tests/' is_test
  FROM jsonb_array_elements_text(files) WITH ORDINALITY x(p,n)
 )
 SELECT coalesce(jsonb_agg(p ORDER BY n) FILTER (WHERE p LIKE '.github/workflows/%' OR p~'(_worker[.]py|workflow[.]json)$'),'[]'::jsonb),
  coalesce(jsonb_agg(p ORDER BY n) FILTER(WHERE p LIKE '%.py' AND NOT is_test),'[]'::jsonb),
  coalesce(jsonb_agg(p ORDER BY n) FILTER(WHERE p LIKE '%.sql' AND NOT is_test),'[]'::jsonb)
 INTO workflow_paths,python_paths,sql_paths FROM changed;
 SELECT coalesce(jsonb_object_agg(component,files_changed),'{}'::jsonb) INTO components FROM (
  SELECT CASE WHEN strpos(p,'/')>0 THEN split_part(p,'/',1) ELSE '(repository root)' END component,count(*) files_changed
  FROM jsonb_array_elements_text(files) x(p) GROUP BY 1
 ) groups;
 output:=CASE p_category
 WHEN 'architecture' THEN jsonb_build_object('deliverable_type','component_impact_inventory',
  'changed_paths_by_component',components,'cross_component_review_needed',(SELECT count(*) FROM jsonb_object_keys(components))>1)
 WHEN 'automation' THEN jsonb_build_object('deliverable_type','automation_change_inventory',
  'changed_workflow_and_worker_paths',workflow_paths)
 WHEN 'backend' THEN jsonb_build_object('deliverable_type','backend_release_review',
  'python_source_paths',python_paths,'database_paths',sql_paths,'migration_review_needed',jsonb_array_length(sql_paths)>0)
 WHEN 'devops' THEN (
  SELECT jsonb_build_object('deliverable_type','deployment_change_inventory',
   'release_control_paths',coalesce(jsonb_agg(f ORDER BY n),'[]'::jsonb),'rollback_review_needed',count(*)>0)
  FROM jsonb_array_elements_text(files) WITH ORDINALITY x(f,n)
  WHERE f LIKE '.github/workflows/%' OR f LIKE 'deployment/%' OR f~'(^|/)(Dockerfile|vercel[.]json|netlify[.]toml)$')
 WHEN 'frontend' THEN (
  SELECT jsonb_build_object('deliverable_type','frontend_regression_scope',
   'changed_interface_paths',coalesce(jsonb_agg(f ORDER BY n),'[]'::jsonb),
   'suggested_checks',CASE WHEN count(*)>0 THEN jsonb_build_array('keyboard navigation','narrow viewport','session handling') ELSE '[]'::jsonb END)
  FROM jsonb_array_elements_text(files) WITH ORDINALITY x(f,n)
  WHERE f~'[.](html|css|tsx|jsx|vue)$' OR f~'^(control-center|website)/.*[.](js|mjs)$')
 WHEN 'technical_writing' THEN (
  SELECT jsonb_build_object('deliverable_type','documentation_coverage_review',
   'documentation_paths',coalesce(jsonb_agg(f ORDER BY n),'[]'::jsonb),
   'other_paths_reviewed',jsonb_array_length(files)-count(*))
  FROM jsonb_array_elements_text(files) WITH ORDINALITY x(f,n)
  WHERE lower(f) LIKE 'docs/%' OR lower(f)~'[.](md|rst|adoc)$')
 WHEN 'engineering' THEN jsonb_build_object('deliverable_type','change_impact_review',
  'changed_paths',files,'line_changes',jsonb_build_object('additions',payload->'stats'->'additions','deletions',payload->'stats'->'deletions'))
 ELSE jsonb_build_object('deliverable_type','test_change_inventory','changed_test_paths',tests,
  'other_paths_reviewed',jsonb_array_length(files)-jsonb_array_length(tests)) END;
 RETURN jsonb_build_object('repository','swapnilmandloi312/my-ai-project','commit',p_revision,
  'source_url','https://github.com/swapnilmandloi312/my-ai-project/commit/'||p_revision,'paths_truncated',false)||output;
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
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
 OR EXISTS(SELECT FROM sal_ops.job_events WHERE workspace_id=w AND event='hosted_evidence_claim'
    AND detail->>'event'='schedule' AND recorded_at>clock_timestamp()-interval '90 minutes')
 THEN RETURN 0; END IF;
 FOR item IN
  SELECT candidate.id,candidate.category,candidate.evidence FROM (
  SELECT DISTINCT ON (j.category) p.id,j.category,j.evidence,p.next_due
  FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.worker_bindings b ON b.role_name=p.worker_role AND b.workspace_id=w AND b.enabled
  JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
  JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=j.category AND NOT a.paused
  JOIN sal_ops.activation_envelopes e ON e.workspace_id=w AND e.revoked_at IS NULL
    AND e.expires_at>clock_timestamp() AND j.category=ANY(e.eligible_categories)
  WHERE p.workspace_id=w AND p.revoked_at IS NULL AND p.remaining>0 AND p.expires_at>clock_timestamp()
   AND p.next_due<=clock_timestamp() AND j.category IN ('engineering','quality','architecture','automation','backend','devops','frontend','technical_writing') AND j.delivery_tool='git_revision'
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
  VALUES(w,item.category,'db-cron:'||v_run||':'||item.category,item.evidence,'git_revision','running',item.id,1,lease,clock_timestamp()+interval '20 seconds')
  RETURNING id INTO v_job;
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,v_job,'database_scheduled_claim',jsonb_build_object('run_id',v_run,'lease',lease,'actor',session_user,'policy_id',item.id));
  payload:=sal_ops.database_pilot_source(item.category,item.evidence->>'source_revision');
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
  VALUES(w,v_job,item.category,'git_revision',jsonb_build_object('category',item.category,'tool','git_revision','kind','evidence_review',
    'requires_review',true,'recorded_evidence',item.evidence,'source_evidence',payload),lease);
  UPDATE sal_ops.jobs SET state='succeeded',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
  completed:=completed+1;
 END LOOP;
 RETURN completed;
END $$;

COMMIT;
