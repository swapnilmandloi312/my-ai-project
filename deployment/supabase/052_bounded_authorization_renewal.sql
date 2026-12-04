BEGIN;

-- Administrator opt-in. No policy, grant or cron schedule is created by migration.
CREATE TABLE sal_ops.service_renewal_policies (
 workspace_id uuid PRIMARY KEY REFERENCES sal_ops.workspaces(id),
 eligible_categories text[] NOT NULL CHECK (
   cardinality(eligible_categories) BETWEEN 1 AND 40 AND array_position(eligible_categories,NULL) IS NULL),
 not_before timestamptz NOT NULL,
 authorized_until timestamptz NOT NULL CHECK (authorized_until > not_before),
 weekly_limit int NOT NULL CHECK (weekly_limit BETWEEN 1 AND 336),
 hourly_limit int NOT NULL CHECK (hourly_limit BETWEEN 1 AND 4),
 daily_limit int NOT NULL CHECK (daily_limit BETWEEN hourly_limit AND 96 AND daily_limit <= weekly_limit),
 concurrency_limit int NOT NULL CHECK (concurrency_limit BETWEEN 1 AND hourly_limit),
 authorized_by name NOT NULL DEFAULT session_user,
 revoked_at timestamptz
);
ALTER TABLE sal_ops.service_renewal_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.service_renewal_policies FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.service_budget_available(p_workspace uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE cap sal_ops.service_rolling_budgets%ROWTYPE; policy sal_ops.service_renewal_policies%ROWTYPE;
 stamp timestamptz:=clock_timestamp(); hour_used int; day_used int; week_used int;
BEGIN
 SELECT * INTO policy FROM sal_ops.service_renewal_policies WHERE workspace_id=p_workspace;
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=p_workspace;
 IF NOT FOUND THEN RETURN policy.workspace_id IS NULL; END IF;
 IF cap.revoked_at IS NOT NULL OR cap.expires_at<=stamp THEN RETURN false; END IF;
 IF policy.workspace_id IS NOT NULL AND (
   policy.revoked_at IS NOT NULL OR stamp<policy.not_before OR stamp>=policy.authorized_until
   OR cap.hourly_limit>policy.hourly_limit OR cap.daily_limit>policy.daily_limit
   OR cap.concurrency_limit>policy.concurrency_limit
   OR NOT EXISTS (
     SELECT FROM sal_ops.activation_envelopes WHERE workspace_id=p_workspace
      AND revoked_at IS NULL AND expires_at>stamp AND eligible_categories<@policy.eligible_categories)
   OR NOT EXISTS (SELECT FROM sal_ops.spend_limits WHERE workspace_id=p_workspace
     AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 ) THEN RETURN false; END IF;
 SELECT count(*) FILTER(WHERE claimed_at>stamp-interval '1 hour'),
        count(*) FILTER(WHERE claimed_at>stamp-interval '24 hours'),count(*)
 INTO hour_used,day_used,week_used FROM sal_ops.service_rolling_attempts
 WHERE workspace_id=p_workspace AND claimed_at>stamp-interval '7 days';
 RETURN hour_used<cap.hourly_limit AND day_used<cap.daily_limit
 AND (policy.workspace_id IS NULL OR week_used<policy.weekly_limit)
 AND (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=p_workspace AND service_policy_id IS NOT NULL
   AND state='running' AND lease_until>stamp)<cap.concurrency_limit;
END $$;

CREATE FUNCTION sal_ops.renew_service_authorization(p_slug text)
RETURNS text LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 cap sal_ops.service_rolling_budgets%ROWTYPE; policy sal_ops.service_renewal_policies%ROWTYPE;
 spend sal_ops.spend_limits%ROWTYPE; stamp timestamptz; next_expiry timestamptz; next_ceiling int; remaining int;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 -- Lock in the controller/dispatcher order and keep counters monotonic.
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO env FROM sal_ops.activation_envelopes WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO policy FROM sal_ops.service_renewal_policies WHERE workspace_id=w FOR UPDATE;
 IF NOT FOUND THEN RETURN 'no_policy'; END IF;
 SELECT * INTO spend FROM sal_ops.spend_limits WHERE workspace_id=w FOR UPDATE;
 stamp:=clock_timestamp();
 IF NOT FOUND OR lim.stopped OR env.workspace_id IS NULL OR cap.workspace_id IS NULL
   OR spend.cap_microusd<>0 OR spend.reserved_microusd<>0 OR spend.settled_microusd<>0
   OR policy.revoked_at IS NOT NULL OR stamp<policy.not_before OR stamp>=policy.authorized_until
   OR env.revoked_at IS NOT NULL OR cap.revoked_at IS NOT NULL
   OR env.expires_at<=stamp OR cap.expires_at<=stamp
   OR NOT (env.eligible_categories<@policy.eligible_categories)
   OR cap.hourly_limit>policy.hourly_limit OR cap.daily_limit>policy.daily_limit
   OR cap.concurrency_limit>policy.concurrency_limit
 THEN RETURN 'blocked'; END IF;

 SELECT policy.weekly_limit-count(*) INTO remaining FROM sal_ops.service_rolling_attempts
 WHERE workspace_id=w AND claimed_at>stamp-interval '7 days';
 next_expiry:=least(policy.authorized_until,stamp+interval '7 days');
 -- Existing work does not disappear when a week rolls over. The dispatch gate
 -- always checks actual use in its rolling window, across every renewal.
 next_ceiling:=least(1000,greatest(env.max_total_attempts,lim.attempts_used+greatest(0,remaining)));
 IF env.max_total_attempts-lim.attempts_used>2
    AND least(env.expires_at,cap.expires_at)>stamp+interval '24 hours'
 THEN RETURN 'current'; END IF;
 IF next_expiry<greatest(env.expires_at,cap.expires_at) THEN RETURN 'blocked'; END IF;
 IF next_expiry=env.expires_at AND next_expiry=cap.expires_at AND next_ceiling=env.max_total_attempts
 THEN RETURN 'current'; END IF;

 UPDATE sal_ops.activation_envelopes SET expires_at=next_expiry,max_total_attempts=next_ceiling
 WHERE workspace_id=w;
 UPDATE sal_ops.service_rolling_budgets SET expires_at=next_expiry WHERE workspace_id=w;
 INSERT INTO sal_ops.job_events(workspace_id,event,detail)
 VALUES(w,'service_authorization_renewed',
   jsonb_build_object('controller',session_user,'authorized_by',policy.authorized_by,
   'envelope_previous_expiry',env.expires_at,'budget_previous_expiry',cap.expires_at,
   'expires_at',next_expiry,'previous_attempt_ceiling',env.max_total_attempts,
   'attempt_ceiling',next_ceiling,'weekly_limit',policy.weekly_limit,'weekly_remaining',greatest(0,remaining)));
 RETURN 'renewed';
END $$;

REVOKE ALL ON FUNCTION sal_ops.renew_service_authorization(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
