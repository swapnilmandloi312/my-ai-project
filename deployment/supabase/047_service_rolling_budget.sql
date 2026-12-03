BEGIN;

-- Administrator-owned additive caps. The existing workspace stop, absolute
-- attempt ceiling, source policy, expiry and revocation remain authoritative.
CREATE TABLE sal_ops.service_rolling_budgets (
 workspace_id uuid PRIMARY KEY REFERENCES sal_ops.workspaces(id),
 hourly_limit int NOT NULL CHECK (hourly_limit BETWEEN 1 AND 4),
 daily_limit int NOT NULL CHECK (daily_limit BETWEEN hourly_limit AND 96),
 concurrency_limit int NOT NULL CHECK (concurrency_limit BETWEEN 1 AND hourly_limit),
 expires_at timestamptz NOT NULL,
 revoked_at timestamptz,
 configured_by name NOT NULL DEFAULT session_user
);
CREATE TABLE sal_ops.service_rolling_attempts (
 workspace_id uuid NOT NULL,
 job_id uuid NOT NULL,
 category text NOT NULL,
 lease_id uuid NOT NULL,
 attempt int NOT NULL CHECK (attempt BETWEEN 1 AND 3),
 claimed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (workspace_id,job_id,attempt),
 CONSTRAINT service_rolling_attempts_job_fkey FOREIGN KEY (workspace_id,job_id,category)
  REFERENCES sal_ops.jobs(workspace_id,id,category) DEFERRABLE INITIALLY DEFERRED
);
CREATE INDEX service_rolling_attempts_window ON sal_ops.service_rolling_attempts(workspace_id,claimed_at);
ALTER TABLE sal_ops.service_rolling_budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE sal_ops.service_rolling_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.service_rolling_budgets,sal_ops.service_rolling_attempts
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.service_budget_available(p_workspace uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE cap sal_ops.service_rolling_budgets%ROWTYPE; stamp timestamptz:=clock_timestamp(); hour_used int; day_used int;
BEGIN
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=p_workspace;
 IF NOT FOUND THEN RETURN true; END IF;
 IF cap.revoked_at IS NOT NULL OR cap.expires_at<=stamp THEN RETURN false; END IF;
 SELECT count(*) FILTER(WHERE claimed_at>stamp-interval '1 hour'),count(*)
 INTO hour_used,day_used FROM sal_ops.service_rolling_attempts
 WHERE workspace_id=p_workspace AND claimed_at>stamp-interval '24 hours';
 RETURN hour_used<cap.hourly_limit AND day_used<cap.daily_limit
 AND (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=p_workspace AND service_policy_id IS NOT NULL
   AND state='running' AND lease_until>stamp)<cap.concurrency_limit;
END $$;

CREATE FUNCTION sal_ops.account_service_budget_attempt()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NEW.service_policy_id IS NULL OR NEW.state<>'running' THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' THEN
  IF OLD.state='running' AND NEW.lease_id IS NOT DISTINCT FROM OLD.lease_id
    AND NEW.attempts=OLD.attempts THEN RETURN NEW; END IF;
 END IF;
 IF NEW.lease_id IS NULL OR NEW.lease_until IS NULL OR NEW.attempts NOT BETWEEN 1 AND 3
 THEN RAISE EXCEPTION 'invalid service lease' USING ERRCODE='22023'; END IF;
 -- The broker holds this same workspace lock before charging or claiming.
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=NEW.workspace_id AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'workspace stopped' USING ERRCODE='42501'; END IF;
 IF NOT sal_ops.service_budget_available(NEW.workspace_id)
 THEN RAISE EXCEPTION 'service rolling budget unavailable' USING ERRCODE='54000'; END IF;
 INSERT INTO sal_ops.service_rolling_attempts(workspace_id,job_id,category,lease_id,attempt)
 VALUES(NEW.workspace_id,NEW.id,NEW.category,NEW.lease_id,NEW.attempts);
 RETURN NEW;
END $$;
-- A direct running insert needs its job row visible to the ledger foreign key.
-- Account before the row write so the new lease is outside the concurrency
-- count, and defer the ledger foreign key until transaction commit.
CREATE TRIGGER account_service_budget_attempt
 BEFORE INSERT OR UPDATE OF state,attempts,lease_id ON sal_ops.jobs
 FOR EACH ROW EXECUTE FUNCTION sal_ops.account_service_budget_attempt();

REVOKE ALL ON FUNCTION sal_ops.service_budget_available(uuid),sal_ops.account_service_budget_attempt()
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
