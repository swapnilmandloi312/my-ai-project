-- Disposable integration fixture; no production scheduler or claims.
BEGIN;
DO $test$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 other_w constant uuid:='22222222-2222-2222-2222-222222222222';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 other_founder constant uuid:='bbbbbbbb-0000-0000-0000-000000000002';
 parent uuid:=gen_random_uuid(); child uuid:=gen_random_uuid(); template uuid:=gen_random_uuid();
 fn regprocedure; definition text;
BEGIN
 -- Retire pre-existing fixture work for this category only.
 UPDATE sal_ops.jobs SET state='cancelled' WHERE workspace_id=w AND category='engineering' AND state IN ('pending','queued','running');
 INSERT INTO sal_ops.agent_profiles(category,required_evidence) VALUES('ceo',ARRAY['objective']) ON CONFLICT(category) DO NOTHING;
 INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,state)
 VALUES(parent,w,'ceo','test-proposal-parent',founder,founder,'{}','succeeded');
 INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(template,w,'engineering','test-proposal-template',founder,founder,
   jsonb_build_object('source_revision',repeat('a',40)),'git_revision','succeeded');
 INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,parent_id,requested_by,evidence,delivery_tool)
 VALUES(child,w,'engineering','ceo-delegation:'||parent||':'||template,parent,founder,
   jsonb_build_object('source_revision',repeat('a',40)),'git_revision');
 IF sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'unapproved proposal blocked authorized recurring eligibility'; END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.jobs WHERE id=child AND state='pending' AND approved_by IS NULL AND attempts=0 AND service_policy_id IS NULL)
 THEN RAISE EXCEPTION 'proposal changed'; END IF;

 UPDATE sal_ops.jobs SET approved_by=founder,state='queued' WHERE id=child;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'approved queued job ignored'; END IF;
 UPDATE sal_ops.jobs SET state='running',attempts=1,lease_id=gen_random_uuid(),lease_until=clock_timestamp()+interval '1 minute' WHERE id=child;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'running job ignored'; END IF;
 UPDATE sal_ops.jobs SET state='pending',approved_by=NULL,attempts=0,lease_id=NULL,lease_until=NULL WHERE id=child;
 UPDATE sal_ops.jobs SET state='failed' WHERE id=parent;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'failed parent accepted'; END IF;
 UPDATE sal_ops.jobs SET state='succeeded' WHERE id=parent;
 UPDATE sal_ops.jobs SET request_key='ordinary-pending' WHERE id=child;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'ordinary pending job ignored'; END IF;
 UPDATE sal_ops.jobs SET request_key='ceo-delegation:'||parent||':'||template||'::extra' WHERE id=child;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'malformed key ignored'; END IF;
 UPDATE sal_ops.jobs SET request_key='ceo-delegation:'||parent||':'||template,evidence='{}' WHERE id=child;
 IF NOT sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'mismatched template allowed'; END IF;
 UPDATE sal_ops.jobs SET evidence=jsonb_build_object('source_revision',repeat('a',40)) WHERE id=child;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence)
 VALUES(other_w,'engineering','test-other-tenant-pending',other_founder,'{}');
 IF sal_ops.recurring_category_has_blocking_job(w,'engineering') THEN RAISE EXCEPTION 'cross-tenant queue interference'; END IF;
 IF NOT sal_ops.recurring_category_has_blocking_job(other_w,'engineering') THEN RAISE EXCEPTION 'other tenant pending work ignored'; END IF;
 UPDATE sal_ops.jobs SET parent_id=parent,request_key='ceo-delegation:'||parent||':'||template WHERE workspace_id=other_w AND request_key='test-other-tenant-pending';
 IF NOT sal_ops.recurring_category_has_blocking_job(other_w,'engineering') THEN RAISE EXCEPTION 'cross-tenant parent accepted'; END IF;

 FOREACH fn IN ARRAY ARRAY['sal_ops.materialize_service_evidence(uuid)'::regprocedure,'sal_ops.advance_production_activation(text)'::regprocedure,'sal_ops.run_database_evidence_fallback(text)'::regprocedure]
 LOOP
  definition:=pg_get_functiondef(fn);
  IF position('sal_ops.recurring_category_has_blocking_job' IN definition)=0 THEN RAISE EXCEPTION 'missing scheduler integration: %',fn; END IF;
 END LOOP;
 IF position('>=100' IN pg_get_functiondef('sal_ops.materialize_service_evidence(uuid)'::regprocedure))=0 THEN RAISE EXCEPTION 'workspace queue bound missing'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.recurring_category_has_blocking_job(uuid,text)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.recurring_category_has_blocking_job(uuid,text)','EXECUTE')
 OR has_function_privilege('anon','sal_ops.recurring_category_has_blocking_job(uuid,text)','EXECUTE')
 THEN RAISE EXCEPTION 'private queue predicate exposed'; END IF;
END $test$;
ROLLBACK;
