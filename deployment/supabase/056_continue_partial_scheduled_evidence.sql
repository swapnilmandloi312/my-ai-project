BEGIN;

-- Preserve the two-receipt gate while allowing a bounded, audited continuation.
CREATE OR REPLACE FUNCTION sal_ops.advance_production_activation(p_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 verified int; target int; candidate record; grants int:=0; category_count int; policy_id uuid; units int; allocated int:=0; continuation boolean;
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
   IF verified<2 THEN CONTINUE; END IF;
  ELSE
   IF candidate.paused OR candidate.revoked_at IS NOT NULL OR candidate.expires_at>clock_timestamp() THEN CONTINUE; END IF;
   SELECT count(*) INTO category_count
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
     ) AND (SELECT count(*) FROM sal_ops.verified_scheduled_evidence v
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
