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
 j uuid;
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
END $$;
ROLLBACK;
