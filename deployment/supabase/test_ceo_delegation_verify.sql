DO $$
DECLARE brief uuid; payload jsonb;
BEGIN
 SELECT j.id,d.body->'source_evidence' INTO STRICT brief,payload
 FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON d.job_id=j.id AND d.workspace_id=j.workspace_id
 WHERE j.request_key='ceo-ci-brief' AND j.state='succeeded';
 IF payload->>'kind' IS DISTINCT FROM 'ceo_delegation_brief'
 OR jsonb_array_length(payload->'proposals') NOT BETWEEN 1 AND 5
 OR NOT EXISTS(SELECT FROM sal_ops.job_events WHERE job_id=brief AND event='succeeded')
 THEN RAISE EXCEPTION 'missing CEO brief or execution evidence'; END IF;
 PERFORM set_config('test.ceo_brief',brief::text,false);
 PERFORM set_config('test.ceo_template',payload->'proposals'->0->>'template_job_id',false);
 IF has_function_privilege('sal_hourly_worker','public.sal_propose_ceo_delegation(text,uuid,uuid)','EXECUTE')
 OR has_function_privilege('anon','public.sal_propose_ceo_delegation(text,uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'proposal grants too broad'; END IF;
END $$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002',false);
DO $$ BEGIN
 BEGIN
  PERFORM public.sal_propose_ceo_delegation('test-workspace',current_setting('test.ceo_brief')::uuid,current_setting('test.ceo_template')::uuid);
  RAISE EXCEPTION 'viewer could delegate';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;

SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$
DECLARE brief uuid:=current_setting('test.ceo_brief')::uuid;
        template uuid:=current_setting('test.ceo_template')::uuid; child uuid;
BEGIN
 BEGIN
  PERFORM public.sal_propose_ceo_delegation('test-workspace',gen_random_uuid(),template);
  RAISE EXCEPTION 'missing brief accepted';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM<>'current CEO recommendation required' THEN RAISE; END IF;
 END;
 child:=public.sal_propose_ceo_delegation('test-workspace',brief,template);
 IF child IS DISTINCT FROM public.sal_propose_ceo_delegation('test-workspace',brief,template)
 THEN RAISE EXCEPTION 'request replay created another job'; END IF;
 PERFORM set_config('test.ceo_child',child::text,false);
END $$;
RESET ROLE;

DO $$ BEGIN
 IF NOT EXISTS(
  SELECT FROM sal_ops.jobs child JOIN sal_ops.jobs template ON template.id=current_setting('test.ceo_template')::uuid
  WHERE child.id=current_setting('test.ceo_child')::uuid AND child.parent_id=current_setting('test.ceo_brief')::uuid
  AND child.state='pending' AND child.attempts=0 AND child.approved_by IS NULL
  AND child.delivery_tool=template.delivery_tool AND child.evidence=template.evidence
 ) THEN RAISE EXCEPTION 'delegated job bypassed approval or lost provenance'; END IF;
END $$;
SET ROLE authenticated;
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM jsonb_array_elements(public.sal_agent_deliverable_index('test-workspace')) d
 WHERE d->>'job_id'=current_setting('test.ceo_brief') AND d->>'category'='ceo')
 THEN RAISE EXCEPTION 'CEO dashboard record missing'; END IF;
END $$;
RESET ROLE;
