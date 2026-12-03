BEGIN;

-- Existing scoped roles cannot add, change or read an administrator enrollment.
CREATE TABLE sal_ops.service_scope_enrollments (
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 category text NOT NULL REFERENCES sal_ops.agent_profiles(category),
 template_id uuid NOT NULL REFERENCES sal_ops.jobs(id),
 tool text NOT NULL,
 template_evidence jsonb NOT NULL,
 expires_at timestamptz NOT NULL,
 enrolled_at timestamptz NOT NULL,
 enrolled_by name NOT NULL,
 authorization_ref text NOT NULL,
 PRIMARY KEY(workspace_id,category)
);
ALTER TABLE sal_ops.service_scope_enrollments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.service_scope_enrollments
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.enrolled_service_scope_allows(
 p_workspace uuid,p_category text,p_tool text,p_template uuid,p_evidence jsonb,p_expires timestamptz
) RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT NOT EXISTS (
  SELECT FROM sal_ops.service_scope_enrollments s
  WHERE s.workspace_id=p_workspace AND s.category=p_category
   AND (s.template_id IS DISTINCT FROM p_template OR s.tool IS DISTINCT FROM p_tool
    OR s.template_evidence IS DISTINCT FROM p_evidence OR p_expires IS NULL OR s.expires_at<p_expires)
 )
$$;

-- The controller screens candidates before calling the existing grant function.
-- The table guard also pins grants made through other existing trusted paths.
CREATE FUNCTION sal_ops.guard_enrolled_service_scope()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF EXISTS (
  SELECT FROM sal_ops.jobs j
  WHERE j.id=NEW.template_id AND j.workspace_id=NEW.workspace_id
  AND NOT sal_ops.enrolled_service_scope_allows(
   NEW.workspace_id,j.category,j.delivery_tool,j.id,j.evidence,NEW.expires_at)
 ) THEN
  RAISE EXCEPTION 'Service grant does not match administrator template scope' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END
$$;
CREATE TRIGGER guard_enrolled_service_scope
 BEFORE INSERT OR UPDATE OF workspace_id,template_id,expires_at
 ON sal_ops.service_evidence_policies FOR EACH ROW EXECUTE FUNCTION sal_ops.guard_enrolled_service_scope();

-- Retries of one provider run do not count as separate scheduled receipts.
CREATE FUNCTION sal_ops.rollout_schedule_identity(p_provenance text,p_run_id text)
RETURNS text LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT CASE
  WHEN p_provenance='database_schedule' AND p_run_id ~ '^9[0-9]{18}:[1-9][0-9]{0,5}$'
  THEN 'cron:'||split_part(p_run_id,':',1)
  WHEN p_provenance='github_schedule' AND p_run_id ~ '^[1-9][0-9]{0,19}:[1-9][0-9]{0,5}$'
   AND p_run_id !~ '^9[0-9]{18}:' THEN 'github:'||split_part(p_run_id,':',1)
 END
$$;
CREATE FUNCTION sal_ops.rollout_verified_prefix(p_workspace uuid,p_order text[],p_size integer)
RETURNS integer LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT count(*)::integer
 FROM (
  SELECT b.category FROM unnest(p_order) WITH ORDINALITY b(category,ord)
  JOIN sal_ops.verified_scheduled_evidence v ON v.workspace_id=p_workspace AND v.category=b.category
  WHERE b.ord<=p_size
  GROUP BY b.category
  HAVING count(DISTINCT sal_ops.rollout_schedule_identity(v.provenance,v.run_id))>=2
 ) reviewed
$$;

-- This private, invoker-only operation records an independent administrator's
-- explicit approval. It does not pause/unpause, grant occurrences or start jobs.
CREATE FUNCTION sal_ops.enroll_service_scope(
 p_slug text,p_expected_standing text[],p_expected_rollout text[],
 p_categories text[],p_tools text[],p_templates uuid[],
 p_expected_authorized_until timestamptz,p_authorization_ref text
) RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
 w uuid;
 lim sal_ops.job_limits%ROWTYPE;
 env sal_ops.activation_envelopes%ROWTYPE;
 cap sal_ops.service_rolling_budgets%ROWTYPE;
 policy sal_ops.service_renewal_policies%ROWTYPE;
 stamp timestamptz;
 candidate record;
 reviewed_evidence jsonb;
 candidate_count integer:=cardinality(p_categories);
BEGIN
 IF candidate_count IS NULL OR candidate_count NOT BETWEEN 1 AND 38
  OR candidate_count IS DISTINCT FROM cardinality(p_tools)
  OR candidate_count IS DISTINCT FROM cardinality(p_templates)
  OR array_ndims(p_categories) IS DISTINCT FROM 1
  OR array_ndims(p_tools) IS DISTINCT FROM 1 OR array_ndims(p_templates) IS DISTINCT FROM 1
  OR p_authorization_ref IS NULL OR p_authorization_ref !~ '^[A-Za-z0-9][A-Za-z0-9._:/#-]{0,119}$'
  OR (SELECT count(DISTINCT category) FROM unnest(p_categories) c(category))<>candidate_count
 THEN RAISE EXCEPTION 'Invalid scope enrollment request' USING ERRCODE='22023'; END IF;

 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 -- Match the lock order of enrollment, dispatch and renewal.
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO STRICT env FROM sal_ops.activation_envelopes WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO STRICT cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO STRICT policy FROM sal_ops.service_renewal_policies WHERE workspace_id=w FOR UPDATE;
 IF session_user IS DISTINCT FROM policy.authorized_by OR current_user IS DISTINCT FROM session_user
 THEN RAISE EXCEPTION 'Standing policy administrator required' USING ERRCODE='42501'; END IF;

 stamp:=clock_timestamp();
 IF p_expected_standing IS DISTINCT FROM policy.eligible_categories
  OR p_expected_rollout IS DISTINCT FROM env.eligible_categories
  OR p_expected_authorized_until IS DISTINCT FROM policy.authorized_until
  OR NOT (env.eligible_categories<@policy.eligible_categories)
  OR cardinality(policy.eligible_categories)+candidate_count>40
  OR p_categories && policy.eligible_categories
 THEN RAISE EXCEPTION 'Standing or rollout scope differs from the requested append' USING ERRCODE='22023'; END IF;

 IF lim.stopped OR env.revoked_at IS NOT NULL OR cap.revoked_at IS NOT NULL
  OR policy.revoked_at IS NOT NULL OR policy.not_before>stamp
  OR least(env.expires_at,cap.expires_at,policy.authorized_until)<stamp+interval '6 hours 1 minute'
  OR NOT sal_ops.service_budget_available(w)
  OR NOT EXISTS (
   SELECT FROM sal_ops.worker_bindings
   WHERE workspace_id=w AND role_name='sal_hourly_worker' AND enabled
  )
 THEN RAISE EXCEPTION 'Current runtime budget, worker or policy is unavailable' USING ERRCODE='55000'; END IF;

 IF (cardinality(env.eligible_categories)+candidate_count>10
      AND sal_ops.rollout_verified_prefix(w,env.eligible_categories,10)<>10)
   OR (cardinality(env.eligible_categories)+candidate_count>20
      AND sal_ops.rollout_verified_prefix(w,env.eligible_categories,20)<>20)
 THEN RAISE EXCEPTION 'Prior rollout cohort has not verified two distinct scheduled runs per category'
       USING ERRCODE='55000'; END IF;

 FOR candidate IN
  SELECT * FROM unnest(p_categories,p_tools,p_templates) c(category,tool,template)
 LOOP
  IF NOT EXISTS (
   SELECT FROM sal_ops.agent_controls a WHERE a.workspace_id=w AND a.category=candidate.category
  ) OR EXISTS (
   SELECT FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.category=candidate.category
    AND j.state IN ('pending','queued','running')
  ) OR EXISTS (
   SELECT FROM sal_ops.service_evidence_policies p JOIN sal_ops.jobs j
    ON (j.workspace_id,j.id)=(p.workspace_id,p.template_id)
   WHERE p.workspace_id=w AND j.category=candidate.category
    AND (p.revoked_at IS NOT NULL OR p.expires_at>stamp)
  ) THEN RAISE EXCEPTION 'Category control, outstanding work or previous grant blocks scope enrollment'
     USING ERRCODE='55000'; END IF;

  SELECT j.evidence INTO reviewed_evidence
  FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
   ON (d.workspace_id,d.job_id,d.category,d.tool)=(j.workspace_id,j.id,j.category,j.delivery_tool)
  WHERE (j.workspace_id,j.category,j.delivery_tool,j.id)=(w,candidate.category,candidate.tool,candidate.template)
   AND j.state='succeeded' AND j.approved_by IS NOT NULL AND d.commit_lease IS NOT NULL
   AND d.body->'recorded_evidence'=j.evidence
   AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence);
  IF NOT FOUND THEN
   RAISE EXCEPTION 'Reviewed leased template does not match the requested category and tool' USING ERRCODE='22023';
  END IF;

  INSERT INTO sal_ops.service_scope_enrollments(
   workspace_id,category,template_id,tool,template_evidence,expires_at,enrolled_at,enrolled_by,authorization_ref
  ) VALUES(w,candidate.category,candidate.template,candidate.tool,reviewed_evidence,
   policy.authorized_until,stamp,session_user,p_authorization_ref);

  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,candidate.template,'service_scope_enrolled',
   jsonb_build_object('category',candidate.category,'tool',candidate.tool,'actor',session_user,
    'authorization_ref',p_authorization_ref,'expires_at',policy.authorized_until));
 END LOOP;

 UPDATE sal_ops.service_renewal_policies SET eligible_categories=eligible_categories||p_categories WHERE workspace_id=w;
 UPDATE sal_ops.activation_envelopes SET eligible_categories=eligible_categories||p_categories WHERE workspace_id=w;
 RETURN candidate_count;
END
$$;

REVOKE ALL ON FUNCTION
 sal_ops.enrolled_service_scope_allows(uuid,text,text,uuid,jsonb,timestamptz),
 sal_ops.guard_enrolled_service_scope(),
 sal_ops.rollout_schedule_identity(text,text),
 sal_ops.rollout_verified_prefix(uuid,text[],integer),
 sal_ops.enroll_service_scope(text,text[],text[],text[],text[],uuid[],timestamptz,text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- Keep the existing cohort and review controls; a category added through the
-- administrator must use its pinned template and existing standing expiry.
CREATE OR REPLACE FUNCTION sal_ops.advance_production_activation(p_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 verified int; first_two int; first_five int; first_ten int; first_twenty int; target int; candidate record; grants int:=0; category_count int; policy_id uuid; units int; allocated int:=0; continuation boolean;
 stamp timestamptz:=clock_timestamp();
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO env FROM sal_ops.activation_envelopes WHERE workspace_id=w FOR UPDATE;
 IF NOT FOUND OR env.revoked_at IS NOT NULL OR env.expires_at<=clock_timestamp() OR lim.stopped
 OR lim.attempts_used>=env.max_total_attempts
 OR NOT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=w
   AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN jsonb_build_object('status','blocked','grants',0); END IF;

 verified:=sal_ops.rollout_verified_prefix(w,env.eligible_categories,cardinality(env.eligible_categories));
 first_two:=sal_ops.rollout_verified_prefix(w,env.eligible_categories,2);
 first_five:=sal_ops.rollout_verified_prefix(w,env.eligible_categories,5);
 first_ten:=sal_ops.rollout_verified_prefix(w,env.eligible_categories,10);
 first_twenty:=sal_ops.rollout_verified_prefix(w,env.eligible_categories,20);
 target:=least(cardinality(env.eligible_categories), CASE
   WHEN first_twenty=20 AND first_ten=10 AND first_five=5 AND first_two=2 THEN 40
   WHEN first_ten=10 AND first_five=5 AND first_two=2 THEN 20
   WHEN first_five=5 AND first_two=2 THEN 10 WHEN first_two=2 THEN 5 ELSE 2 END);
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
    AND sal_ops.enrolled_service_scope_allows(w,j.category,j.delivery_tool,j.id,j.evidence,
      clock_timestamp()+interval '6 hours 1 minute')
    AND j.category=ANY(env.eligible_categories)
   ORDER BY j.category,d.stored_at DESC,j.id
  ), ranked AS (
   SELECT e.*,array_position(env.eligible_categories,e.category) rank
   FROM eligible e
  )
  SELECT r.*,a.paused,prior.id prior_id,prior.revoked_at,prior.expires_at,prior.remaining,prior.controller_grant
  FROM ranked r JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=r.category
  LEFT JOIN LATERAL (
   SELECT p.id,p.revoked_at,p.expires_at,p.remaining,p.controller_grant FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.jobs t ON t.workspace_id=p.workspace_id AND t.id=p.template_id
   WHERE p.workspace_id=w AND t.category=r.category ORDER BY p.expires_at DESC,p.id LIMIT 1
  ) prior ON true
  WHERE r.rank<=target
  ORDER BY r.rank
 LOOP
  units:=2;
  continuation:=false;
  IF EXISTS(SELECT FROM sal_ops.jobs WHERE workspace_id=w AND category=candidate.category AND state IN ('pending','queued','running'))
  THEN CONTINUE; END IF;
  IF candidate.prior_id IS NULL THEN
   IF first_two<2 THEN CONTINUE; END IF;
  ELSE
   IF candidate.paused OR candidate.revoked_at IS NOT NULL OR candidate.expires_at>clock_timestamp() THEN CONTINUE; END IF;
   SELECT count(DISTINCT sal_ops.rollout_schedule_identity(v.provenance,v.run_id)) INTO category_count
   FROM sal_ops.verified_scheduled_evidence v JOIN sal_ops.jobs j ON j.id=v.job_id AND j.workspace_id=v.workspace_id
   WHERE v.workspace_id=w AND j.service_policy_id=candidate.prior_id;
   IF category_count<2 THEN
    -- Do not restart failed or unverified pilots. Continue only the unused
    -- occurrence of an expired controller grant with a verified first run,
    -- and only under an active founder renewal policy and rolling limits.
    IF category_count=1 AND candidate.remaining=1 AND candidate.controller_grant
      AND EXISTS (SELECT FROM sal_ops.service_renewal_policies p
       WHERE p.workspace_id=w AND p.revoked_at IS NULL AND p.not_before<=stamp
       AND p.authorized_until>=stamp+interval '6 hours'
       AND candidate.category=ANY(p.eligible_categories))
      AND sal_ops.service_budget_available(w)
    THEN
     units:=1;
     continuation:=true;
    ELSIF NOT (category_count=1 AND candidate.remaining=0 AND EXISTS (
      SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w
      AND e.event='activation_controller_grant'
      AND e.detail->>'policy_id'=candidate.prior_id::text
      AND e.detail->>'continuation'='true'
     ) AND (SELECT count(DISTINCT sal_ops.rollout_schedule_identity(v.provenance,v.run_id)) FROM sal_ops.verified_scheduled_evidence v
      WHERE v.workspace_id=w AND v.category=candidate.category)>=2)
    THEN CONTINUE;
    END IF;
   END IF;
  END IF;
  IF lim.attempts_used+allocated+units>env.max_total_attempts THEN CONTINUE; END IF;
  policy_id:=sal_ops.grant_service_evidence(p_slug,candidate.id,6,units);
  UPDATE sal_ops.service_evidence_policies SET controller_grant=true WHERE id=policy_id;
  UPDATE sal_ops.agent_controls SET paused=false,revision=revision+1,updated_at=clock_timestamp()
  WHERE workspace_id=w AND category=candidate.category AND paused;
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,candidate.id,'activation_controller_grant',
    jsonb_build_object('actor',session_user,'category',candidate.category,'target',target,'maximum_occurrences',units,'policy_id',policy_id,'continuation',continuation,
      'prior_policy_id',candidate.prior_id));
  allocated:=allocated+units;
  grants:=grants+1;
 END LOOP;
 IF grants>0 THEN
  UPDATE sal_ops.job_limits SET attempt_limit=least(env.max_total_attempts,greatest(attempt_limit,attempts_used)+allocated)
  WHERE workspace_id=w;
 END IF;
 RETURN jsonb_build_object('status','evaluated','verified',verified,'target',target,'grants',grants);
END $function$;

COMMIT;
