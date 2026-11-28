-- Opt-in automation only stages pending assignments. Human job approval still
-- grants every execution, and the scoped worker cannot change its own policy.
BEGIN;

CREATE TABLE sal_ops.ceo_staging_policies (
 workspace_id uuid PRIMARY KEY REFERENCES sal_ops.workspaces(id),
 enabled_by uuid NOT NULL REFERENCES auth.users(id),
 enabled_at timestamptz NOT NULL
);
ALTER TABLE sal_ops.ceo_staging_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.ceo_staging_policies
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.propose_ceo_delegation_for_actor(w uuid,who uuid,p_brief uuid,p_template uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE lim sal_ops.job_limits%ROWTYPE;
        template sal_ops.jobs%ROWTYPE; child sal_ops.jobs%ROWTYPE; request text;
BEGIN
 IF NOT EXISTS (SELECT FROM sal_ops.members WHERE workspace_id=w AND user_id=who AND role='founder')
 THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO template FROM sal_ops.jobs
 WHERE workspace_id=w AND id=p_template AND state='succeeded' AND approved_by IS NOT NULL
 AND category<>'ceo' AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi');
 IF NOT FOUND THEN RAISE EXCEPTION 'approved live template required'; END IF;

 request:='ceo-delegation:'||p_brief||':'||p_template;
 SELECT * INTO child FROM sal_ops.jobs WHERE workspace_id=w AND request_key=request;
 IF FOUND THEN
  IF child.parent_id IS DISTINCT FROM p_brief OR child.category IS DISTINCT FROM template.category
     OR child.evidence IS DISTINCT FROM template.evidence
     OR child.delivery_tool IS DISTINCT FROM template.delivery_tool
  THEN RAISE EXCEPTION 'delegation key conflict'; END IF;
  RETURN child.id;
 END IF;

 IF lim.stopped OR lim.attempts_used>=lim.attempt_limit THEN
  RAISE EXCEPTION 'workspace stopped or out of attempts';
 END IF;
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
  ON d.workspace_id=j.workspace_id AND d.job_id=j.id AND d.category=j.category
  WHERE j.workspace_id=w AND j.id=p_brief AND j.category='ceo'
  AND j.state='succeeded' AND j.approved_by IS NOT NULL AND d.tool='workspace_operations'
  AND d.stored_at>=statement_timestamp()-interval '24 hours'
  AND d.body->'source_evidence'->>'kind'='ceo_delegation_brief'
  AND d.body->'source_evidence'->'proposals' @>
    jsonb_build_array(jsonb_build_object('category',template.category,'template_job_id',p_template))
 ) THEN RAISE EXCEPTION 'current CEO recommendation required'; END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND category=template.category AND NOT paused)
 THEN RAISE EXCEPTION 'delegated category paused'; END IF;
 IF EXISTS (SELECT FROM sal_ops.jobs
            WHERE workspace_id=w AND category=template.category AND state IN ('pending','queued','running'))
 THEN RAISE EXCEPTION 'delegated category already has active work'; END IF;
 IF (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state IN ('pending','queued','running'))>=100
 THEN RAISE EXCEPTION 'queue full'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,parent_id,requested_by,evidence,delivery_tool)
 VALUES(w,template.category,request,p_brief,who,template.evidence,template.delivery_tool)
 RETURNING id INTO child.id;
 RETURN child.id;
END $$;

CREATE OR REPLACE FUNCTION public.sal_propose_ceo_delegation(p_slug text,p_brief uuid,p_template uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid;
BEGIN
 SELECT id INTO w FROM sal_ops.workspaces WHERE slug=p_slug;
 RETURN sal_ops.propose_ceo_delegation_for_actor(w,auth.uid(),p_brief,p_template);
END $$;

CREATE FUNCTION public.sal_set_ceo_staging(p_slug text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid();
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL THEN RAISE EXCEPTION 'explicit policy required'; END IF;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF p_enabled THEN
  INSERT INTO sal_ops.ceo_staging_policies (workspace_id,enabled_by,enabled_at)
  VALUES(w,who,clock_timestamp())
  ON CONFLICT(workspace_id) DO UPDATE SET enabled_by=EXCLUDED.enabled_by,enabled_at=EXCLUDED.enabled_at
  WHERE sal_ops.ceo_staging_policies.enabled_by IS DISTINCT FROM EXCLUDED.enabled_by;
 ELSE
  DELETE FROM sal_ops.ceo_staging_policies WHERE workspace_id=w;
 END IF;
 RETURN p_enabled;
END $$;

CREATE FUNCTION sal_ops.stage_ceo_delegations()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; policy sal_ops.ceo_staging_policies%ROWTYPE;
        snapshot sal_ops.agent_deliverables%ROWTYPE; item record; staged integer:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF lim.stopped OR lim.attempts_used>=lim.attempt_limit THEN RETURN 0; END IF;
 SELECT p.* INTO policy FROM sal_ops.ceo_staging_policies p
 JOIN sal_ops.members m ON m.workspace_id=p.workspace_id AND m.user_id=p.enabled_by AND m.role='founder'
 WHERE p.workspace_id=w;
 IF NOT FOUND OR NOT EXISTS (
  SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND category='ceo' AND NOT paused
 ) THEN RETURN 0; END IF;

 SELECT d.* INTO snapshot FROM sal_ops.agent_deliverables d
 JOIN sal_ops.jobs j ON j.workspace_id=d.workspace_id AND j.id=d.job_id AND j.category=d.category
 WHERE d.workspace_id=w AND d.category='ceo' AND d.tool='workspace_operations'
 AND d.stored_at>=greatest(policy.enabled_at,statement_timestamp()-interval '24 hours')
 AND j.state='succeeded' AND j.approved_by IS NOT NULL
 AND d.body->'source_evidence'->>'kind'='ceo_delegation_brief'
 ORDER BY d.stored_at DESC,d.job_id LIMIT 1;
 IF NOT FOUND OR jsonb_typeof(snapshot.body->'source_evidence'->'proposals') IS DISTINCT FROM 'array'
 THEN RETURN 0; END IF;

 FOR item IN
  SELECT t.id
  FROM jsonb_array_elements(snapshot.body->'source_evidence'->'proposals') WITH ORDINALITY p(proposal,position)
  JOIN sal_ops.jobs t ON t.workspace_id=w AND t.id::text=p.proposal->>'template_job_id'
     AND t.category=p.proposal->>'category'
  JOIN sal_ops.agent_controls a ON a.workspace_id=t.workspace_id AND a.category=t.category
  WHERE p.position<=5 AND t.state='succeeded' AND t.approved_by IS NOT NULL AND NOT a.paused
  AND t.category<>'ceo' AND t.delivery_tool IN ('git_revision','workspace_operations','crossref_doi')
  AND NOT EXISTS (SELECT FROM sal_ops.jobs j WHERE j.workspace_id=w
                  AND j.request_key='ceo-delegation:'||snapshot.job_id||':'||t.id)
  AND NOT EXISTS (SELECT FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.category=t.category
                  AND j.state IN ('pending','queued','running'))
  GROUP BY t.id ORDER BY min(p.position),t.id LIMIT least(2,lim.attempt_limit-lim.attempts_used)
 LOOP
  EXIT WHEN (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w
             AND state IN ('pending','queued','running'))>=100;
  PERFORM sal_ops.propose_ceo_delegation_for_actor(w,policy.enabled_by,snapshot.job_id,item.id);
  staged:=staged+1;
 END LOOP;
 RETURN staged;
END $$;

REVOKE ALL ON FUNCTION sal_ops.propose_ceo_delegation_for_actor(uuid,uuid,uuid,uuid),
 public.sal_set_ceo_staging(text,boolean),sal_ops.stage_ceo_delegations()
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_set_ceo_staging(text,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION sal_ops.stage_ceo_delegations() TO sal_hourly_worker;
COMMIT;
