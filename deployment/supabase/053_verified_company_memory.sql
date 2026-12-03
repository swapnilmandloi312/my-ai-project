BEGIN;

-- Preserve references to independently reviewed work without copying worker payloads
-- into the founder-authored memory ledger or attributing an automated write to a founder.
CREATE TABLE sal_ops.verified_company_memory (
 workspace_id uuid NOT NULL,
 category text NOT NULL REFERENCES sal_ops.agent_profiles(category),
 source_job_id uuid NOT NULL,
 verified_at timestamptz NOT NULL,
 PRIMARY KEY(workspace_id,category),
 FOREIGN KEY(workspace_id,source_job_id)
   REFERENCES sal_ops.verified_scheduled_evidence(workspace_id,job_id)
);
ALTER TABLE sal_ops.verified_company_memory ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.verified_company_memory
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.refresh_verified_company_memory(p_slug text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; changed integer;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN 0; END IF;

 INSERT INTO sal_ops.verified_company_memory AS memory(workspace_id,category,source_job_id,verified_at)
 SELECT DISTINCT ON (v.category) w,v.category,v.job_id,v.verified_at
 FROM sal_ops.verified_scheduled_evidence v
 WHERE v.workspace_id=w AND v.verified_at<=clock_timestamp()
 ORDER BY v.category,v.verified_at DESC,v.job_id DESC
 ON CONFLICT(workspace_id,category) DO UPDATE
 SET source_job_id=excluded.source_job_id,verified_at=excluded.verified_at
 WHERE (memory.verified_at,memory.source_job_id)<(excluded.verified_at,excluded.source_job_id);
 GET DIAGNOSTICS changed=ROW_COUNT;
 RETURN changed;
END $$;

-- The existing recovery cron can call this wrapper on its current cadence.
CREATE FUNCTION sal_ops.run_company_recovery_and_memory(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE recovery jsonb; refreshed integer;
BEGIN
 recovery:=sal_ops.review_company_recovery(p_slug);
 refreshed:=sal_ops.refresh_verified_company_memory(p_slug);
 RETURN jsonb_build_object('recovery',recovery,'memory_categories_updated',refreshed);
END $$;

CREATE FUNCTION public.sal_read_verified_company_memory(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; memory jsonb;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m
 JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=auth.uid() AND m.role IN ('founder','operator');
 IF w IS NULL THEN RAISE EXCEPTION 'memory access denied' USING ERRCODE='42501'; END IF;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'category',v.category,'source_job_id',v.job_id,'source_kind','verified_scheduled_evidence',
  'run_id',v.run_id,'provenance',v.provenance,'verified_at',v.verified_at,
  'stale',v.verified_at<statement_timestamp()-interval '72 hours'
 ) ORDER BY v.category),'[]'::jsonb) INTO memory
 FROM sal_ops.verified_company_memory m
 JOIN sal_ops.verified_scheduled_evidence v ON (v.workspace_id,v.job_id)=(m.workspace_id,m.source_job_id)
 WHERE m.workspace_id=w;
 RETURN memory;
END $$;

REVOKE ALL ON FUNCTION sal_ops.refresh_verified_company_memory(text),
 sal_ops.run_company_recovery_and_memory(text),public.sal_read_verified_company_memory(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_read_verified_company_memory(text) TO authenticated;
COMMIT;
