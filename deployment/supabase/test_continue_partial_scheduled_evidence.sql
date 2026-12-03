-- Disposable fixture only. No network calls or production evidence.
BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 template constant uuid:='10101010-0000-0000-0000-000000000001';
 old_policy uuid; next_policy uuid; first_run uuid; second_run uuid; outcome jsonb;
BEGIN
 IF has_function_privilege('sal_hourly_worker','sal_ops.advance_production_activation(text)','EXECUTE')
 THEN RAISE EXCEPTION 'worker may manage rollout'; END IF;
 -- Remove receipts from earlier workflow steps inside this rollback-only test.
 DELETE FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
  jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review',
    'requires_review',true,'recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id=template;
 UPDATE sal_ops.jobs SET state='cancelled' WHERE workspace_id=w AND state IN ('queued','pending','running');
 UPDATE sal_ops.job_limits SET stopped=false,attempts_used=9,attempt_limit=9 WHERE workspace_id=w;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='engineering';
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','quality'],clock_timestamp()+interval '20 hours',10);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,2,4,1,clock_timestamp()+interval '20 hours');
 old_policy:=sal_ops.grant_service_evidence('test-workspace',template,6,2);
 UPDATE sal_ops.service_evidence_policies
 SET controller_grant=true,remaining=1,expires_at=clock_timestamp()-interval '1 minute' WHERE id=old_policy;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
 SELECT w,category,'partial-continuation-first-run',evidence,delivery_tool,'succeeded',old_policy
 FROM sal_ops.jobs WHERE id=template RETURNING id INTO first_run;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id)
 VALUES(w,first_run,'engineering','987650:1');
 IF (sal_ops.advance_production_activation('test-workspace')->>'grants')::int<>0
 THEN RAISE EXCEPTION 'continuation occurred without standing authority'; END IF;
 INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','quality'],clock_timestamp()-interval '1 minute',
   clock_timestamp()+interval '20 hours',8,2,4,1);
 UPDATE sal_ops.agent_controls SET paused=true WHERE workspace_id=w AND category='engineering';
 IF (sal_ops.advance_production_activation('test-workspace')->>'grants')::int<>0
 THEN RAISE EXCEPTION 'paused category continued'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='engineering';
 UPDATE sal_ops.service_evidence_policies SET revoked_at=clock_timestamp() WHERE id=old_policy;
 IF (sal_ops.advance_production_activation('test-workspace')->>'grants')::int<>0
 THEN RAISE EXCEPTION 'revoked grant continued'; END IF;
 UPDATE sal_ops.service_evidence_policies SET revoked_at=NULL WHERE id=old_policy;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.advance_production_activation('test-workspace')->>'status'<>'blocked'
 THEN RAISE EXCEPTION 'emergency stop ignored'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 outcome:=sal_ops.advance_production_activation('test-workspace');
 SELECT id INTO STRICT next_policy FROM sal_ops.service_evidence_policies
 WHERE workspace_id=w AND id<>old_policy AND controller_grant AND remaining=1;
 IF outcome->>'grants'<>'1' OR outcome->>'verified'<>'0'
 OR (SELECT attempt_limit FROM sal_ops.job_limits WHERE workspace_id=w)<>10
 OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>9
 OR NOT EXISTS (SELECT FROM sal_ops.job_events WHERE workspace_id=w
  AND event='activation_controller_grant' AND detail->>'policy_id'=next_policy::text
  AND detail->>'continuation'='true' AND detail->>'prior_policy_id'=old_policy::text)
 THEN RAISE EXCEPTION 'bounded continuation or audit miscount: %',outcome; END IF;
 IF (sal_ops.advance_production_activation('test-workspace')->>'grants')::int<>0
 THEN RAISE EXCEPTION 'active continuation duplicated'; END IF;
 UPDATE sal_ops.service_evidence_policies SET expires_at=clock_timestamp()-interval '1 second' WHERE id=next_policy;
 IF (sal_ops.advance_production_activation('test-workspace')->>'grants')::int<>0
 THEN RAISE EXCEPTION 'expired continuation without new evidence was repeated'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
 SELECT w,category,'partial-continuation-second-run',evidence,delivery_tool,'succeeded',next_policy
 FROM sal_ops.jobs WHERE id=template RETURNING id INTO second_run;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id)
 VALUES(w,second_run,'engineering','987651:1');
 UPDATE sal_ops.service_evidence_policies SET remaining=0 WHERE id=next_policy;
 outcome:=sal_ops.advance_production_activation('test-workspace');
 IF outcome->>'verified'<>'1' OR outcome->>'grants'<>'0'
 THEN RAISE EXCEPTION 'receipt was not counted or ceiling was bypassed: %',outcome; END IF;
 UPDATE sal_ops.activation_envelopes SET max_total_attempts=11 WHERE workspace_id=w;
 outcome:=sal_ops.advance_production_activation('test-workspace');
 IF outcome->>'grants'<>'1' OR NOT EXISTS (
  SELECT FROM sal_ops.service_evidence_policies WHERE workspace_id=w AND id NOT IN(old_policy,next_policy)
    AND controller_grant AND remaining=2)
 THEN RAISE EXCEPTION 'verified continuation did not restore normal renewal: %',outcome; END IF;
END $$;
ROLLBACK;
