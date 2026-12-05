BEGIN;

-- A company objective may consume the results of already-authorized recurrence.
-- Assignments, independent reviews and the brief carry no execution authority.
CREATE TABLE sal_ops.research_readiness_claims (
 workspace_id uuid NOT NULL,
 task_id text NOT NULL,
 job_id uuid NOT NULL REFERENCES sal_ops.jobs(id),
 claim_event_id bigint NOT NULL UNIQUE REFERENCES sal_ops.job_events(id),
 PRIMARY KEY (workspace_id,job_id),
 FOREIGN KEY (workspace_id,task_id) REFERENCES sal_ops.tasks(workspace_id,task_id)
);
ALTER TABLE sal_ops.research_readiness_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.research_readiness_claims
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.research_readiness_inputs()
RETURNS TABLE(category text,delivery_tool text,evidence jsonb)
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 VALUES ('research'::text,'crossref_doi'::text,'{"doi":"10.1093/mind/lix.236.433"}'::jsonb),
  ('market_research','world_bank_indicator',
   '{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2024}'::jsonb)
$$;

-- Link only a pre-existing assignment, with the exact grant input and claim
-- from the running scheduler session. A broken objective must not fail a job.
CREATE FUNCTION sal_ops.link_research_readiness_claim()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 INSERT INTO sal_ops.research_readiness_claims(workspace_id,task_id,job_id,claim_event_id)
 SELECT j.workspace_id,t.task_id,j.id,NEW.id
 FROM sal_ops.jobs j
 JOIN sal_ops.research_readiness_inputs() i
   ON (i.category,i.delivery_tool,i.evidence)=(j.category,j.delivery_tool,j.evidence)
 JOIN sal_ops.tasks t ON (t.workspace_id,t.category)=(j.workspace_id,j.category)
 JOIN sal_ops.service_evidence_policies p ON p.workspace_id=j.workspace_id AND p.id=j.service_policy_id
 JOIN sal_ops.jobs template ON (template.workspace_id,template.id)=(p.workspace_id,p.template_id)
  AND (template.category,template.delivery_tool,template.evidence)=(j.category,j.delivery_tool,j.evidence)
 JOIN cron.job_run_details r ON r.runid::text=NEW.detail->>'run_id'
 JOIN cron.job c ON c.jobid=r.jobid AND c.jobname='swapnil-ai-labs-database-evidence-fallback' AND c.active
 WHERE (j.workspace_id,j.id)=(NEW.workspace_id,NEW.job_id) AND j.state='running'
  AND j.request_key='db-cron:'||r.runid||':'||j.category AND j.lease_until>clock_timestamp()
  AND j.approved_by IS NULL AND template.state='succeeded' AND template.approved_by IS NOT NULL
  AND EXISTS (SELECT FROM sal_ops.agent_controls a WHERE a.workspace_id=j.workspace_id AND a.category='ceo' AND NOT a.paused)
  AND t.task_id IN ('ceo-readiness-citation','ceo-readiness-market','ceo-readiness-market-refresh')
  AND t.status='pending' AND t.updated_at<NEW.recorded_at
  AND p.controller_grant AND p.revoked_at IS NULL AND p.expires_at>clock_timestamp()
  AND r.status='running' AND r.job_pid=pg_backend_pid() AND r.username=session_user
  AND NEW.detail->>'lease'=j.lease_id::text AND NEW.detail->>'policy_id'=p.id::text
  AND NOT EXISTS (
   SELECT FROM sal_ops.company_task_dependencies e
   JOIN sal_ops.tasks prior ON prior.workspace_id=e.workspace_id AND prior.task_id=e.prerequisite_task_id
   WHERE e.workspace_id=t.workspace_id AND e.task_id=t.task_id AND prior.status<>'completed'
  )
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'Readiness objective could not link a scheduled claim (%).',SQLSTATE;
 RETURN NEW;
END $$;
CREATE TRIGGER research_readiness_claim_link
 AFTER INSERT ON sal_ops.job_events FOR EACH ROW
 WHEN (NEW.event='database_scheduled_claim')
 EXECUTE FUNCTION sal_ops.link_research_readiness_claim();

CREATE FUNCTION sal_ops.run_research_readiness_objective(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog SET lock_timeout='250ms' AS $$
DECLARE w uuid; claim record; citation record; market record; prior_market record;
 facts jsonb; brief jsonb; stamp timestamptz:=clock_timestamp(); added int:=0; reviewed int:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','stopped'); END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND category='ceo' AND NOT paused)
 THEN RETURN jsonb_build_object('status','paused'); END IF;

 -- Plan only against approved templates under the live standing envelope.
 -- Short controller grants need not overlap: assignment gives no permission.
 -- The claim trigger still requires a current grant from the real scheduler.
 IF EXISTS (
  SELECT FROM sal_ops.activation_envelopes e JOIN sal_ops.spend_limits s USING(workspace_id)
  JOIN sal_ops.service_renewal_policies sr USING(workspace_id)
  WHERE e.workspace_id=w AND e.revoked_at IS NULL AND e.expires_at>stamp
   AND ARRAY['research','market_research'] <@ e.eligible_categories
   AND e.eligible_categories <@ sr.eligible_categories
   AND sr.revoked_at IS NULL AND stamp>=sr.not_before AND stamp<sr.authorized_until
   AND (s.cap_microusd,s.reserved_microusd,s.settled_microusd)=(0,0,0)
 ) AND NOT EXISTS (
  SELECT FROM sal_ops.research_readiness_inputs() i
  WHERE NOT EXISTS (
   SELECT FROM sal_ops.jobs j
   JOIN sal_ops.agent_controls a ON (a.workspace_id,a.category)=(j.workspace_id,j.category)
   JOIN LATERAL (
    SELECT p.controller_grant,p.revoked_at
    FROM sal_ops.service_evidence_policies p
    JOIN sal_ops.jobs prior ON (prior.workspace_id,prior.id)=(p.workspace_id,p.template_id)
    WHERE p.workspace_id=w AND prior.category=j.category
    ORDER BY p.expires_at DESC,p.id DESC LIMIT 1
   ) last_policy ON last_policy.controller_grant AND last_policy.revoked_at IS NULL
   WHERE j.workspace_id=w AND j.state='succeeded' AND j.approved_by IS NOT NULL AND NOT a.paused
    AND (i.category,i.delivery_tool,i.evidence)=(j.category,j.delivery_tool,j.evidence)
  )
 ) THEN
  INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs,updated_at)
  VALUES
   (w,'ceo-readiness-brief','ceo','Record a private AI readiness source brief','P1','blocked','[]',stamp),
   (w,'ceo-readiness-citation','research','Check citation provenance for the AI readiness source brief','P1','pending','[]',stamp),
   (w,'ceo-readiness-market','market_research','Check the India Internet-use baseline for the AI readiness source brief','P1','pending','[]',stamp)
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS added=ROW_COUNT;
  INSERT INTO sal_ops.company_task_dependencies(workspace_id,task_id,prerequisite_task_id)
  VALUES (w,'ceo-readiness-brief','ceo-readiness-citation'),(w,'ceo-readiness-brief','ceo-readiness-market')
  ON CONFLICT DO NOTHING;
 END IF;

 FOR claim IN
  SELECT DISTINCT ON(t.task_id) t.task_id,t.category,j.id,v.run_id,v.verified_at,
   d.body->'source_evidence' artifact
  FROM sal_ops.research_readiness_claims b
  JOIN sal_ops.tasks t ON (t.workspace_id,t.task_id)=(b.workspace_id,b.task_id)
  JOIN sal_ops.jobs j ON (j.workspace_id,j.id,j.category)=(b.workspace_id,b.job_id,t.category)
  JOIN sal_ops.job_events e ON (e.id,e.workspace_id,e.job_id)=(b.claim_event_id,b.workspace_id,b.job_id)
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  JOIN sal_ops.verified_scheduled_evidence v ON (v.workspace_id,v.job_id,v.category)=(j.workspace_id,j.id,j.category)
  WHERE b.workspace_id=w AND t.status='pending'
   AND j.state='succeeded' AND v.provenance='database_schedule' AND d.tool=j.delivery_tool
   AND j.service_policy_id IS NOT NULL AND d.body->'recorded_evidence'=j.evidence
   AND e.event='database_scheduled_claim' AND e.detail->>'lease'=d.commit_lease::text
   AND e.detail->>'policy_id'=j.service_policy_id::text
   AND e.recorded_at>t.updated_at AND e.recorded_at<=d.stored_at
   AND v.verified_at BETWEEN d.stored_at AND stamp
   AND v.run_id='9'||lpad(e.detail->>'run_id',18,'0')||':1'
   AND (t.task_id<>'ceo-readiness-market-refresh' OR EXISTS (
    SELECT FROM sal_ops.company_task_reviews prior
    WHERE prior.workspace_id=w AND prior.task_id='ceo-readiness-market'
     AND split_part(v.run_id,':',1)<>split_part(prior.summary->>'run_id',':',1)
   ))
  ORDER BY t.task_id,v.verified_at,j.id
 LOOP
  IF claim.category='research' THEN
   facts:=jsonb_build_object('doi',claim.artifact->'doi','title',claim.artifact->'title',
    'publication_year',claim.artifact->'publication_year');
  ELSE
   facts:=jsonb_build_object('source_url',claim.artifact->'source_url',
    'latest_observed',claim.artifact->'latest_observed','unit',claim.artifact->'unit');
  END IF;
  IF claim.task_id='ceo-readiness-market-refresh' THEN
   SELECT summary INTO STRICT prior_market FROM sal_ops.company_task_reviews
   WHERE workspace_id=w AND task_id='ceo-readiness-market';
   facts:=facts||jsonb_build_object('prior_run_id',prior_market.summary->'run_id',
    'latest_observation_changed',facts->'latest_observed' IS DISTINCT FROM prior_market.summary->'facts'->'latest_observed');
  END IF;
  INSERT INTO sal_ops.company_task_reviews(workspace_id,task_id,job_id,summary,reviewed_at)
  VALUES(w,claim.task_id,claim.id,jsonb_build_object('method','independent scheduled source verification',
   'run_id',claim.run_id,'verified_at',claim.verified_at,'facts',facts),stamp)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=stamp,
   evidence_refs=jsonb_build_array(claim.id::text)
  WHERE workspace_id=w AND task_id=claim.task_id;
  reviewed:=reviewed+1;
 END LOOP;

 SELECT job_id,summary INTO citation FROM sal_ops.company_task_reviews WHERE workspace_id=w AND task_id='ceo-readiness-citation';
 SELECT job_id,summary INTO market FROM sal_ops.company_task_reviews WHERE workspace_id=w AND task_id='ceo-readiness-market';
 IF citation.job_id IS NOT NULL AND market.job_id IS NOT NULL THEN
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=stamp,
   evidence_refs=jsonb_build_array(citation.job_id::text,market.job_id::text)
  WHERE workspace_id=w AND task_id='ceo-readiness-brief' AND status='blocked';
  IF FOUND THEN
   brief:=jsonb_build_object('kind','ai_readiness_source_brief','citation',citation.summary,
    'india_internet_use_baseline',market.summary,
    'interpretation','Internet use measures connectivity; the historical citation and series do not establish AI adoption.');
   INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
   VALUES(w,'database_cron','ceo-readiness-source-brief','ceo','success','actual_operations',brief,stamp,stamp)
   ON CONFLICT DO NOTHING;
   INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs,updated_at)
   VALUES(w,'ceo-readiness-market-refresh','market_research','Check a later World Bank response for revisions to the recorded baseline',
    'P1','pending',jsonb_build_array('run-report:ceo-readiness-source-brief',market.job_id::text),stamp) ON CONFLICT DO NOTHING;
   INSERT INTO sal_ops.company_task_dependencies(workspace_id,task_id,prerequisite_task_id)
   VALUES(w,'ceo-readiness-market-refresh','ceo-readiness-brief') ON CONFLICT DO NOTHING;
  END IF;
 END IF;
 RETURN jsonb_build_object('status','evaluated','tasks_created',added,'reviews_added',reviewed);
END $$;

CREATE OR REPLACE FUNCTION sal_ops.run_company_recovery_and_memory(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE recovery jsonb; refreshed integer; repeatability jsonb; readiness jsonb;
BEGIN
 recovery:=sal_ops.review_company_recovery(p_slug);
 refreshed:=sal_ops.refresh_verified_company_memory(p_slug);
 -- The optional observer must not undo already completed recovery or memory.
 BEGIN
  repeatability:=sal_ops.review_model_eval_repeatability(p_slug);
 EXCEPTION WHEN OTHERS THEN
  repeatability:=jsonb_build_object('status','partial','compared',0,'followups',0,'sqlstate',SQLSTATE);
 END;
 BEGIN
  readiness:=sal_ops.run_research_readiness_objective(p_slug);
 EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'Readiness objective failed without interrupting recovery and memory refresh (%).',SQLSTATE;
  readiness:=jsonb_build_object('status','failed');
 END;
 RETURN jsonb_build_object('recovery',recovery,'memory_categories_updated',refreshed,
   'model_eval_repeatability',repeatability,'research_readiness',readiness);
END $$;

REVOKE ALL ON FUNCTION sal_ops.research_readiness_inputs(),sal_ops.link_research_readiness_claim(),
 sal_ops.run_research_readiness_objective(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
