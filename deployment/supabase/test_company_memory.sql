-- Disposable PostgreSQL only.
INSERT INTO auth.users VALUES ('cccccccc-0000-0000-0000-000000000003');
INSERT INTO sal_ops.members VALUES
 ('11111111-1111-1111-1111-111111111111','cccccccc-0000-0000-0000-000000000003','operator');
INSERT INTO sal_ops.agent_profiles VALUES ('research',ARRAY['hypothesis']) ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,state)
VALUES ('dddddddd-0000-0000-0000-000000000004','11111111-1111-1111-1111-111111111111',
 'research','company-memory-source','aaaaaaaa-0000-0000-0000-000000000001',
 'aaaaaaaa-0000-0000-0000-000000000001','{}','succeeded');
INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body)
VALUES('11111111-1111-1111-1111-111111111111','dddddddd-0000-0000-0000-000000000004',
 'research','research_export','{"category":"research","tool":"research_export","kind":"evidence_review","requires_review":true}');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$
DECLARE row jsonb;
BEGIN
 IF public.sal_record_company_memory('test-workspace','research.findings',0,'{"revision":1}','paper:1')<>1
 OR public.sal_record_company_memory('test-workspace','research.findings',0,'{"revision":1}','paper:1')<>1 THEN
  RAISE EXCEPTION 'first write or retry failed';
 END IF;
 BEGIN
  PERFORM public.sal_record_company_memory('test-workspace','research.findings',0,'{"changed":true}','paper:1');
  RAISE EXCEPTION 'stale revision was accepted';
 EXCEPTION WHEN serialization_failure THEN NULL;
 END;
 IF public.sal_record_company_memory('test-workspace','research.findings',1,'{"revision":2}','review:2',
  'dddddddd-0000-0000-0000-000000000004')<>2 THEN
  RAISE EXCEPTION 'second revision was not written';
 END IF;
 row:=public.sal_read_company_memory('test-workspace','research.findings');
 IF row->>'source_job_id' IS DISTINCT FROM 'dddddddd-0000-0000-0000-000000000004'
 OR row->>'source_kind' IS DISTINCT FROM 'agent_deliverable' OR row->>'revision' IS DISTINCT FROM '2' THEN
  RAISE EXCEPTION 'deliverable provenance missing';
 END IF;
 row:=public.sal_read_company_memory('test-workspace','research.findings',1);
 IF row->>'source_kind' IS DISTINCT FROM 'founder_note' OR row->'body' IS DISTINCT FROM '{"revision":1}'::jsonb THEN
  RAISE EXCEPTION 'historical revision missing';
 END IF;
END $$;

SELECT set_config('request.jwt.claim.sub','cccccccc-0000-0000-0000-000000000003',false);
DO $$ BEGIN
 IF public.sal_read_company_memory('test-workspace','research.findings')->>'revision' IS DISTINCT FROM '2' THEN
  RAISE EXCEPTION 'operator could not read assigned workspace';
 END IF;
 BEGIN
  PERFORM public.sal_record_company_memory('test-workspace','research.findings',2,'{"revision":3}','operator');
  RAISE EXCEPTION 'operator write succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;

SELECT set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002',false);
DO $$ BEGIN
 IF public.sal_read_company_memory('other-workspace','research.findings') IS NOT NULL THEN
  RAISE EXCEPTION 'read crossed workspace';
 END IF;
 BEGIN
  PERFORM public.sal_read_company_memory('test-workspace','research.findings');
  RAISE EXCEPTION 'viewer read private body';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 BEGIN
  PERFORM public.sal_record_company_memory('other-workspace','foreign',0,'{}','foreign',
     'dddddddd-0000-0000-0000-000000000004');
  RAISE EXCEPTION 'cross-workspace provenance was accepted';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 BEGIN
  PERFORM 1 FROM sal_ops.company_memory;
  RAISE EXCEPTION 'authenticated table read succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
RESET ROLE;

DELETE FROM sal_ops.members WHERE user_id='cccccccc-0000-0000-0000-000000000003';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','cccccccc-0000-0000-0000-000000000003',false);
DO $$ BEGIN
 BEGIN
  PERFORM public.sal_read_company_memory('test-workspace','research.findings');
  RAISE EXCEPTION 'revoked membership retained access';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF has_function_privilege('sal_hourly_worker','public.sal_read_company_memory(text,text,integer)','EXECUTE')
 OR has_function_privilege('anon','public.sal_read_company_memory(text,text,integer)','EXECUTE') THEN
  RAISE EXCEPTION 'worker or anonymous RPC access enabled';
 END IF;
END $$;
RESET ROLE;
SELECT 'company memory provenance and access verified';
