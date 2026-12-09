-- Preserve the 100-job workspace queue bound and all approval/claim gates.
-- A never-attempted, unapproved CEO delegation is a proposal, not an
-- executable workload. Independently authorized recurring jobs may proceed.
BEGIN;

CREATE OR REPLACE FUNCTION sal_ops.recurring_category_has_blocking_job(p_workspace uuid,p_category text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT EXISTS(
  SELECT FROM sal_ops.jobs q
  WHERE q.workspace_id=p_workspace AND q.category=p_category
   AND q.state IN ('pending','queued','running')
   AND NOT COALESCE(
    q.state='pending' AND q.approved_by IS NULL AND q.service_policy_id IS NULL
    AND q.attempts=0 AND q.lease_id IS NULL AND q.lease_until IS NULL
    AND q.parent_id IS NOT NULL
    AND q.request_key='ceo-delegation:'||q.parent_id::text||':'||split_part(q.request_key,':',3)
    AND EXISTS(SELECT FROM sal_ops.jobs template
     WHERE template.workspace_id=q.workspace_id AND template.id=CASE WHEN split_part(q.request_key,':',3)
       ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       THEN split_part(q.request_key,':',3)::uuid END
      AND template.category=q.category AND template.state='succeeded' AND template.approved_by IS NOT NULL
      AND template.delivery_tool=q.delivery_tool AND template.evidence=q.evidence)
    AND EXISTS(SELECT FROM sal_ops.jobs parent
     WHERE parent.workspace_id=q.workspace_id AND parent.id=q.parent_id
      AND parent.category='ceo' AND parent.state='succeeded' AND parent.approved_by IS NOT NULL),false)
 )
$$;
REVOKE ALL ON FUNCTION sal_ops.recurring_category_has_blocking_job(uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- Patch only the three reviewed predicates. Abort the whole transaction if
-- the installed implementation differs; preserve ownership, ACL and routing.
DO $patch$
DECLARE target record; definition text; patched text;
BEGIN
 FOR target IN SELECT * FROM (VALUES
  ('sal_ops.materialize_service_evidence(uuid)'::regprocedure,
   'NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN (''pending'',''queued'',''running''))',
   'NOT sal_ops.recurring_category_has_blocking_job(w,j.category)'),
  ('sal_ops.advance_production_activation(text)'::regprocedure,
   'EXISTS(SELECT FROM sal_ops.jobs WHERE workspace_id=w AND category=candidate.category AND state IN (''pending'',''queued'',''running''))',
   'sal_ops.recurring_category_has_blocking_job(w,candidate.category)'),
  ('sal_ops.run_database_evidence_fallback(text)'::regprocedure,
   'NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN (''queued'',''running'',''pending''))',
   'NOT sal_ops.recurring_category_has_blocking_job(w,j.category)')
 ) AS t(fn,old_predicate,new_predicate)
 LOOP
  definition:=pg_get_functiondef(target.fn);
  IF (length(definition)-length(replace(definition,target.old_predicate,'')))<>length(target.old_predicate)
  THEN
   IF position(target.old_predicate IN definition)=0
      AND (length(definition)-length(replace(definition,target.new_predicate,'')))=length(target.new_predicate)
   THEN CONTINUE; END IF;
   RAISE EXCEPTION 'unexpected recurring collision predicate in %',target.fn;
  END IF;
  patched:=replace(definition,target.old_predicate,target.new_predicate);
  EXECUTE patched;
 END LOOP;
END $patch$;
COMMIT;
