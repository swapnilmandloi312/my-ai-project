BEGIN;
-- The standalone evidence-chain fixture does not load CEO staging RPCs.
CREATE TABLE IF NOT EXISTS sal_ops.ceo_staging_policies (
 workspace_id uuid PRIMARY KEY REFERENCES sal_ops.workspaces(id),
 enabled_by uuid NOT NULL REFERENCES auth.users(id),
 enabled_at timestamptz NOT NULL
);
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp();
 j uuid; docs uuid;
BEGIN
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=8,attempts_used=0 WHERE workspace_id=w;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='engineering';
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','quality'],stamp+interval '1 day',8);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,4,48,1,stamp+interval '1 day');
 INSERT INTO sal_ops.service_renewal_policies(workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','quality'],stamp-interval '1 minute',stamp+interval '1 day',196,4,48,1);
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state,available_at)
 VALUES(w,'engineering','test-operations-reservation',founder,founder,'{}','workspace_operations','queued',stamp)
 RETURNING id INTO j;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'reserved headroom without founder staging permission'; END IF;
 INSERT INTO sal_ops.ceo_staging_policies VALUES(w,founder,stamp);
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>3
 THEN RAISE EXCEPTION 'fallback can consume the last approved Operations slot'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=1 WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>0
 THEN RAISE EXCEPTION 'fallback can spend the last released workspace slot'; END IF;
 UPDATE sal_ops.jobs SET available_at=stamp+interval '1 minute' WHERE id=j;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>1
 THEN RAISE EXCEPTION 'delayed job reserved a slot before eligibility'; END IF;
 UPDATE sal_ops.jobs SET available_at=stamp,approved_by=NULL WHERE id=j;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>1
 THEN RAISE EXCEPTION 'unapproved job reserved capacity'; END IF;
 UPDATE sal_ops.jobs SET approved_by=founder WHERE id=j;
 UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id=w AND category='engineering';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>1
 THEN RAISE EXCEPTION 'paused job reserved capacity'; END IF;
 -- Operations is paused by the preceding negative test.
 UPDATE sal_ops.job_limits SET attempt_limit=8 WHERE workspace_id=w;
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES('developer_relations',ARRAY['source_revision']) ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 VALUES(w,'developer_relations',false) ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state,available_at)
 VALUES(w,'developer_relations','test-docs-reservation',founder,founder,
 jsonb_build_object('source_revision',repeat('a',40)),'developer_docs_manifest','queued',stamp)
 RETURNING id INTO docs;
 UPDATE sal_ops.job_limits SET attempt_limit=1 WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>1
 THEN RAISE EXCEPTION 'absent hosted worker starved fallback of the last available slot'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=8 WHERE workspace_id=w;
 PERFORM set_config('test.docs_job',docs::text,true);
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT sal_ops.claim_hosted_operations_evidence('741:1');
RESET SESSION AUTHORIZATION;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 docs uuid:=current_setting('test.docs_job')::uuid;
 stamp timestamptz;
BEGIN
 SELECT recorded_at INTO STRICT stamp FROM sal_ops.job_events
 WHERE workspace_id=w AND job_id=docs AND event='hosted_docs_opportunity' AND detail->>'run'='741:1';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp+interval '60 seconds')<>4
 THEN RAISE EXCEPTION 'expired reservation stranded fallback capacity'; END IF;
 UPDATE sal_ops.worker_bindings SET enabled=false WHERE workspace_id=w AND role_name='sal_hourly_worker';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'disabled worker binding retained a reservation'; END IF;
 UPDATE sal_ops.worker_bindings SET enabled=true WHERE workspace_id=w AND role_name='sal_hourly_worker';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>3
 THEN RAISE EXCEPTION 'ready Docs-only lane lost its reserved slot'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='engineering';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>2
 THEN RAISE EXCEPTION 'both approved hosted routes require headroom'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=1 WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>0
 THEN RAISE EXCEPTION 'reservation must never produce negative dispatch'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=8 WHERE workspace_id=w;
 UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id=w AND category='engineering';
 UPDATE sal_ops.jobs SET available_at=stamp+interval '1 minute' WHERE id=docs;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'delayed Docs job reserved capacity'; END IF;
 UPDATE sal_ops.jobs SET available_at=stamp,approved_by=NULL WHERE id=docs;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'unapproved Docs job reserved capacity'; END IF;
 UPDATE sal_ops.jobs SET approved_by=founder,evidence='{"source_revision":"main"}' WHERE id=docs;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'malformed Docs request reserved capacity'; END IF;
 UPDATE sal_ops.jobs SET evidence=jsonb_build_object('source_revision',repeat('a',40)) WHERE id=docs;
 UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id=w AND category='developer_relations';
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'paused Docs job reserved capacity'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='developer_relations';
 DELETE FROM sal_ops.ceo_staging_policies WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'Docs reserved capacity without existing founder staging policy'; END IF;
 INSERT INTO sal_ops.ceo_staging_policies VALUES(w,founder,stamp);
 UPDATE sal_ops.jobs SET parent_id=(SELECT id FROM sal_ops.jobs WHERE workspace_id=w
  AND request_key='test-operations-reservation') WHERE id=docs;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>4
 THEN RAISE EXCEPTION 'blocked parent reserved a slot'; END IF;
 UPDATE sal_ops.job_events SET recorded_at=clock_timestamp()-interval '61 seconds'
 WHERE workspace_id=w AND job_id=docs AND event='hosted_docs_opportunity';
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_developer_docs_job() IS NOT NULL THEN RAISE EXCEPTION 'claimed blocked child'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE sal_ops.jobs SET parent_id=NULL WHERE id=current_setting('test.docs_job')::uuid;
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT sal_ops.claim_hosted_operations_evidence('741:1');
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF sal_ops.database_evidence_dispatch_headroom('11111111-1111-1111-1111-111111111111',clock_timestamp())<>4
 THEN RAISE EXCEPTION 'replayed invocation renewed the reservation'; END IF;
END $$;

-- An older malformed request must not consume a lease ahead of the ready job.
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,
 delivery_tool,state,available_at,created_at)
SELECT workspace_id,category,'test-docs-malformed-oldest',requested_by,approved_by,'{}',delivery_tool,
 'queued',available_at,created_at-interval '1 hour' FROM sal_ops.jobs WHERE id=current_setting('test.docs_job')::uuid;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_developer_docs_job()->>'id' IS DISTINCT FROM current_setting('test.docs_job')
 THEN RAISE EXCEPTION 'malformed older request preempted claimable Docs job'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
