-- Disposable CI only. Uses the private queue fixture and rolls back every row.
BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 cutoff timestamptz:=clock_timestamp()+interval '3 days';
 historical_job uuid; outcome text;
BEGIN
 IF sal_ops.renew_service_authorization('test-workspace')<>'no_policy'
 OR has_function_privilege('sal_hourly_worker','sal_ops.renew_service_authorization(text)','EXECUTE')
 OR has_function_privilege('sal_job_worker','sal_ops.renew_service_authorization(text)','EXECUTE')
 OR has_table_privilege('service_role','sal_ops.service_renewal_policies','INSERT')
 THEN RAISE EXCEPTION 'renewal is not administrator opt-in'; END IF;

 UPDATE sal_ops.job_limits SET stopped=false,attempts_used=10,attempt_limit=10 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','quality'],clock_timestamp()+interval '8 hours',10);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,1,1,1,clock_timestamp()+interval '8 hours');
 INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','quality'],clock_timestamp()-interval '1 minute',cutoff,1,1,1,1);
 outcome:=sal_ops.renew_service_authorization('test-workspace');
 IF outcome<>'renewed'
 OR (SELECT expires_at FROM sal_ops.activation_envelopes WHERE workspace_id=w) IS DISTINCT FROM cutoff
 OR (SELECT expires_at FROM sal_ops.service_rolling_budgets WHERE workspace_id=w) IS DISTINCT FROM cutoff
 OR (SELECT max_total_attempts FROM sal_ops.activation_envelopes WHERE workspace_id=w)<>11
 OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>10
 OR NOT sal_ops.service_budget_available(w)
 THEN RAISE EXCEPTION 'authorized renewal failed or changed cumulative consumption (outcome %)',outcome; END IF;

 SELECT id INTO historical_job FROM sal_ops.jobs WHERE workspace_id=w AND category='engineering' LIMIT 1;
 IF historical_job IS NULL THEN
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence)
  VALUES(w,'engineering','test-renewal-accounting','aaaaaaaa-0000-0000-0000-000000000001','{}')
  RETURNING id INTO historical_job;
 END IF;
 INSERT INTO sal_ops.service_rolling_attempts(workspace_id,job_id,category,lease_id,attempt,claimed_at)
 VALUES(w,historical_job,'engineering',gen_random_uuid(),3,clock_timestamp()-interval '2 days');
 IF sal_ops.service_budget_available(w) OR sal_ops.renew_service_authorization('test-workspace')<>'current'
 OR (SELECT count(*) FROM sal_ops.job_events WHERE workspace_id=w AND event='service_authorization_renewed')<>1
 THEN RAISE EXCEPTION 'weekly attempt history or idempotent audit was lost'; END IF;
 UPDATE sal_ops.service_rolling_attempts SET claimed_at=clock_timestamp()-interval '8 days'
 WHERE workspace_id=w AND job_id=historical_job AND attempt=3;
 IF NOT sal_ops.service_budget_available(w) THEN RAISE EXCEPTION 'old attempt did not roll out'; END IF;

 UPDATE sal_ops.activation_envelopes SET eligible_categories=ARRAY['engineering','sales'] WHERE workspace_id=w;
 IF sal_ops.renew_service_authorization('test-workspace')<>'blocked' OR sal_ops.service_budget_available(w)
 THEN RAISE EXCEPTION 'category expansion authorized by renewal'; END IF;
 UPDATE sal_ops.activation_envelopes SET eligible_categories=ARRAY['engineering','quality'] WHERE workspace_id=w;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.renew_service_authorization('test-workspace')<>'blocked'
 THEN RAISE EXCEPTION 'emergency stop ignored'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 UPDATE sal_ops.spend_limits SET cap_microusd=1 WHERE workspace_id=w;
 IF sal_ops.renew_service_authorization('test-workspace')<>'blocked' OR sal_ops.service_budget_available(w)
 THEN RAISE EXCEPTION 'nonzero cost cap authorized'; END IF;
 UPDATE sal_ops.spend_limits SET cap_microusd=0 WHERE workspace_id=w;
 UPDATE sal_ops.service_rolling_budgets SET expires_at=clock_timestamp()-interval '1 second' WHERE workspace_id=w;
 IF sal_ops.renew_service_authorization('test-workspace')<>'blocked' OR sal_ops.service_budget_available(w)
 THEN RAISE EXCEPTION 'expired authorization revived'; END IF;
 UPDATE sal_ops.service_rolling_budgets SET expires_at=cutoff WHERE workspace_id=w;
 UPDATE sal_ops.service_renewal_policies SET revoked_at=clock_timestamp() WHERE workspace_id=w;
 IF sal_ops.renew_service_authorization('test-workspace')<>'blocked' OR sal_ops.service_budget_available(w)
 THEN RAISE EXCEPTION 'revoked authorization revived'; END IF;
END $$;
ROLLBACK;
