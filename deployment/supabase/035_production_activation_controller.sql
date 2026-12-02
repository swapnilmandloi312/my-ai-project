BEGIN;

CREATE TABLE sal_ops.activation_envelopes (
 workspace_id uuid PRIMARY KEY REFERENCES sal_ops.workspaces(id),
 eligible_categories text[] NOT NULL CHECK (cardinality(eligible_categories) BETWEEN 2 AND 40),
 expires_at timestamptz NOT NULL,
 max_total_attempts int NOT NULL CHECK (max_total_attempts BETWEEN 1 AND 1000),
 revoked_at timestamptz
);
ALTER TABLE sal_ops.service_evidence_policies ADD COLUMN controller_grant boolean NOT NULL DEFAULT false;
CREATE TABLE sal_ops.verified_scheduled_evidence (
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 job_id uuid NOT NULL REFERENCES sal_ops.jobs(id),
 run_id text NOT NULL CHECK (run_id ~ '^[0-9]{1,20}:[0-9]{1,6}$'),
 category text NOT NULL REFERENCES sal_ops.agent_profiles(category),
 verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 verified_by name NOT NULL DEFAULT session_user,
 PRIMARY KEY(workspace_id,job_id),
 UNIQUE(workspace_id,category,run_id)
);
CREATE UNIQUE INDEX verified_scheduled_distinct_run ON sal_ops.verified_scheduled_evidence
 (workspace_id,category,(split_part(run_id,':',1)));
ALTER TABLE sal_ops.activation_envelopes ENABLE ROW LEVEL SECURITY;
ALTER TABLE sal_ops.verified_scheduled_evidence ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.activation_envelopes,sal_ops.verified_scheduled_evidence
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- Call only after independently comparing the successful scheduled GitHub run and
-- pinned revision against the stored artifact. A worker cannot issue this receipt.
CREATE FUNCTION sal_ops.record_verified_scheduled_evidence(p_slug text,p_job uuid,p_run text)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE inserted int;
BEGIN
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category)
 SELECT j.workspace_id,j.id,p_run,j.category
 FROM sal_ops.workspaces w JOIN sal_ops.jobs j ON j.workspace_id=w.id
 JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
 WHERE w.slug=p_slug AND j.id=p_job AND j.state='succeeded' AND j.service_policy_id IS NOT NULL
  AND j.delivery_tool='git_revision' AND d.tool=j.delivery_tool AND d.commit_lease IS NOT NULL
  AND d.body->'recorded_evidence'=j.evidence
  AND d.body->'source_evidence'->>'commit'=j.evidence->>'source_revision'
  AND EXISTS (SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w.id AND e.job_id=j.id
    AND e.event='hosted_evidence_claim' AND e.detail->>'event'='schedule'
    AND e.detail->>'run'=p_run AND e.detail->>'lease'=d.commit_lease::text)
 ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS inserted=ROW_COUNT;
 RETURN inserted=1;
END $$;

CREATE FUNCTION sal_ops.advance_production_activation(p_slug text)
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

 -- The current production broker supports only these reviewed GitHub templates.
 -- Use the latest policy per category to honor revocation and explicit pauses.
 FOR candidate IN
  WITH eligible AS (
   SELECT DISTINCT ON (j.category) j.category,j.id,d.stored_at
   FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
   WHERE j.workspace_id=w AND j.state='succeeded' AND j.approved_by IS NOT NULL
    AND j.delivery_tool='git_revision' AND d.commit_lease IS NOT NULL
    AND j.category IN ('engineering','quality','architecture','automation','backend','devops','frontend','technical_writing')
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

CREATE OR REPLACE FUNCTION sal_ops.service_evidence_current(w uuid, policy uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS (
  SELECT FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.worker_bindings b ON b.role_name=p.worker_role AND b.workspace_id=p.workspace_id AND b.enabled
  JOIN sal_ops.spend_limits s ON s.workspace_id=p.workspace_id
  JOIN sal_ops.jobs t ON t.workspace_id=p.workspace_id AND t.id=p.template_id
  WHERE p.workspace_id=w AND p.id=policy AND p.worker_role=session_user
    AND p.revoked_at IS NULL AND p.expires_at>statement_timestamp()
    AND s.cap_microusd=0 AND s.reserved_microusd=0 AND s.settled_microusd=0
    AND (NOT p.controller_grant OR EXISTS (
      SELECT FROM sal_ops.activation_envelopes e WHERE e.workspace_id=w
      AND e.revoked_at IS NULL AND e.expires_at>statement_timestamp() AND t.category=ANY(e.eligible_categories)
    ))
 )
$$;

REVOKE ALL ON FUNCTION sal_ops.record_verified_scheduled_evidence(text,uuid,text),
 sal_ops.advance_production_activation(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
