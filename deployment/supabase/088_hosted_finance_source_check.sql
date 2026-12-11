BEGIN;

-- Compare the submitted snapshot to a fresh database read while the approved
-- lease still exists. This audit event cannot grant recurring credit.
CREATE FUNCTION sal_ops.record_hosted_finance_source_check() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE claim record; expected jsonb; supplied jsonb:=NEW.body->'source_evidence'; matched boolean;
BEGIN
 SELECT e.detail->>'run' run_key,j.attempts,e.recorded_at INTO claim
 FROM sal_ops.jobs j JOIN sal_ops.job_events e
  ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
 WHERE (j.workspace_id,j.id,j.category,j.delivery_tool)=(NEW.workspace_id,NEW.job_id,NEW.category,NEW.tool)
 AND j.approved_by IS NOT NULL AND j.state='running' AND j.lease_id=NEW.commit_lease
 AND j.lease_until>clock_timestamp() AND j.evidence='{"snapshot":"workspace"}'::jsonb
 AND e.event='hosted_operations_claim' AND e.detail->>'lease'=NEW.commit_lease::text
 AND e.detail->'attempt'=to_jsonb(j.attempts) AND e.detail->>'run' ~ '^[1-9][0-9]{0,19}:[1-9][0-9]{0,5}$';
 IF NOT FOUND THEN RETURN NEW; END IF;
 expected:=sal_ops.product_finance_evidence(NEW.job_id,NEW.commit_lease);
 -- The two reads can fall in different statements. A changed ledger, a
 -- malformed timestamp or differing values must leave the check unresolved.
 BEGIN
  matched:=supplied-'observed_at'=expected-'observed_at'
   AND jsonb_typeof(supplied->'observed_at')='string'
   AND (supplied->>'observed_at')::timestamptz BETWEEN claim.recorded_at AND NEW.stored_at;
 EXCEPTION WHEN data_exception THEN matched:=false;
 END;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(NEW.workspace_id,NEW.job_id,'hosted_finance_source_check',jsonb_build_object(
  'run',claim.run_key,'attempt',claim.attempts,'lease',NEW.commit_lease,'source_matched',matched IS TRUE,
  'source','workspace_operations','recurring_acceptance',false));
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sal_ops.record_hosted_finance_source_check()
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
CREATE TRIGGER hosted_finance_source_check AFTER INSERT ON sal_ops.agent_deliverables
 FOR EACH ROW WHEN (NEW.tool='workspace_operations' AND NEW.category IN ('finance','finance_ops'))
 EXECUTE FUNCTION sal_ops.record_hosted_finance_source_check();
COMMIT;
