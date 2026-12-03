BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 j constant uuid:='10101010-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp();
BEGIN
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=5,attempts_used=2 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','quality'],stamp+interval '1 day',8);
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>3
 THEN RAISE EXCEPTION 'finite authorized release headroom incorrect'; END IF;
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,2,3,1,stamp+interval '1 day');
 INSERT INTO sal_ops.service_renewal_policies(workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','quality'],stamp-interval '1 minute',stamp+interval '1 day',4,2,3,1);
 DELETE FROM sal_ops.service_rolling_attempts WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>2
 THEN RAISE EXCEPTION 'hourly headroom incorrect'; END IF;
 INSERT INTO sal_ops.service_rolling_attempts(workspace_id,job_id,category,lease_id,attempt,claimed_at)
 VALUES(w,j,'engineering',gen_random_uuid(),1,stamp-interval '10 minutes');
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>1
 THEN RAISE EXCEPTION 'existing attempt ignored'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=2 WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>0
 THEN RAISE EXCEPTION 'released workspace ceiling ignored'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=5 WHERE workspace_id=w;
 UPDATE sal_ops.service_renewal_policies SET revoked_at=stamp WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>0
 THEN RAISE EXCEPTION 'renewal revocation ignored'; END IF;
 UPDATE sal_ops.service_renewal_policies SET revoked_at=NULL WHERE workspace_id=w;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.database_evidence_dispatch_headroom(w,stamp)<>0
 THEN RAISE EXCEPTION 'stop ignored'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.database_evidence_dispatch_headroom(uuid,timestamptz)','EXECUTE')
 THEN RAISE EXCEPTION 'worker may access internal scheduler headroom'; END IF;
END $$;
ROLLBACK;
