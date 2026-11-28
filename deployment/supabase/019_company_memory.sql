-- Workspace-scoped, revisioned company memory with explicit provenance.
BEGIN;
CREATE TABLE sal_ops.company_memory (
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 memory_key text NOT NULL CHECK (memory_key ~ '^[a-z0-9][a-z0-9._-]{0,79}$'),
 revision integer NOT NULL CHECK (revision > 0),
 body jsonb NOT NULL CHECK (jsonb_typeof(body)='object' AND octet_length(body::text)<=8192),
 source_ref text NOT NULL CHECK (length(btrim(source_ref)) BETWEEN 1 AND 240 AND source_ref !~ '[[:cntrl:]]'),
 source_job_id uuid,
 recorded_by uuid NOT NULL REFERENCES auth.users(id),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (workspace_id,memory_key,revision),
 FOREIGN KEY (workspace_id,source_job_id)
   REFERENCES sal_ops.agent_deliverables(workspace_id,job_id)
);
ALTER TABLE sal_ops.company_memory ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.company_memory
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION public.sal_record_company_memory(
 p_slug text,p_key text,p_expected_revision integer,p_body jsonb,p_source_ref text,p_job uuid DEFAULT NULL
) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; actor uuid:=auth.uid(); latest sal_ops.company_memory%ROWTYPE;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m
 JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=actor AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 IF p_key IS NULL OR p_key !~ '^[a-z0-9][a-z0-9._-]{0,79}$'
 OR p_expected_revision IS NULL OR p_expected_revision NOT BETWEEN 0 AND 2147483646
 OR jsonb_typeof(p_body) IS DISTINCT FROM 'object' OR octet_length(p_body::text)>8192
 OR p_source_ref IS NULL OR length(btrim(p_source_ref)) NOT BETWEEN 1 AND 240
 OR length(p_source_ref)>240 OR p_source_ref ~ '[[:cntrl:]]' THEN
  RAISE EXCEPTION 'invalid memory record' USING ERRCODE='22023';
 END IF;
 IF p_job IS NOT NULL AND NOT EXISTS (
  SELECT FROM sal_ops.agent_deliverables WHERE workspace_id=w AND job_id=p_job
 ) THEN RAISE EXCEPTION 'source deliverable unavailable' USING ERRCODE='42501'; END IF;

 -- Serialize edits to this key so concurrent retries can reuse the committed revision.
 PERFORM pg_advisory_xact_lock(hashtextextended('sal_company_memory:'||w::text||':'||p_key,0));
 SELECT * INTO latest FROM sal_ops.company_memory
 WHERE workspace_id=w AND memory_key=p_key ORDER BY revision DESC LIMIT 1;
 IF latest.revision=p_expected_revision+1
    AND latest.body=p_body AND latest.source_ref=p_source_ref
    AND latest.source_job_id IS NOT DISTINCT FROM p_job
    AND latest.recorded_by=actor THEN
  RETURN latest.revision;
 END IF;
 IF coalesce(latest.revision,0)<>p_expected_revision THEN
  RAISE EXCEPTION 'memory revision conflict' USING ERRCODE='40001';
 END IF;
 INSERT INTO sal_ops.company_memory(workspace_id,memory_key,revision,body,source_ref,source_job_id,recorded_by)
 VALUES(w,p_key,p_expected_revision+1,p_body,p_source_ref,p_job,actor);
 RETURN p_expected_revision+1;
END $$;

CREATE FUNCTION public.sal_read_company_memory(
 p_slug text,p_key text,p_revision integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; memory jsonb;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m
 JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=auth.uid() AND m.role IN ('founder','operator');
 IF w IS NULL THEN RAISE EXCEPTION 'memory access denied' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object(
  'key',d.memory_key,'revision',d.revision,'body',d.body,'source_ref',d.source_ref,
  'source_kind',CASE WHEN d.source_job_id IS NULL THEN 'founder_note' ELSE 'agent_deliverable' END,
  'source_job_id',d.source_job_id,'recorded_by',d.recorded_by,'recorded_at',d.recorded_at
 ) INTO memory FROM sal_ops.company_memory d
 WHERE d.workspace_id=w AND d.memory_key=p_key AND (p_revision IS NULL OR d.revision=p_revision)
 ORDER BY d.revision DESC LIMIT 1;
 RETURN memory;
END $$;
REVOKE ALL ON FUNCTION public.sal_record_company_memory(text,text,integer,jsonb,text,uuid),
 public.sal_read_company_memory(text,text,integer)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_record_company_memory(text,text,integer,jsonb,text,uuid),
 public.sal_read_company_memory(text,text,integer) TO authenticated;
COMMIT;
