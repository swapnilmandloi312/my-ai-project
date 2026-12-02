BEGIN;
CREATE TABLE sal_ops.customer_registry_snapshots (
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 observed_on date NOT NULL,
 source_ref text NOT NULL CHECK(length(source_ref) BETWEEN 1 AND 240 AND source_ref !~ '[[:cntrl:]]'),
 recorded_by uuid NOT NULL REFERENCES auth.users(id),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(workspace_id,observed_on)
);
CREATE TABLE sal_ops.customer_registry_accounts (
 workspace_id uuid NOT NULL,
 observed_on date NOT NULL,
 account_key uuid NOT NULL,
 lifecycle text NOT NULL CHECK(lifecycle IN ('active','onboarding','closed')),
 at_risk boolean NOT NULL CHECK(NOT at_risk OR lifecycle='active'),
 open_cases int NOT NULL CHECK(open_cases BETWEEN 0 AND 100000),
 overdue_cases int NOT NULL CHECK(overdue_cases BETWEEN 0 AND open_cases),
 PRIMARY KEY(workspace_id,observed_on,account_key),
 FOREIGN KEY(workspace_id,observed_on) REFERENCES sal_ops.customer_registry_snapshots(workspace_id,observed_on)
);
ALTER TABLE sal_ops.customer_registry_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE sal_ops.customer_registry_accounts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.customer_registry_snapshots,sal_ops.customer_registry_accounts
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION public.sal_ingest_customer_registry(p_slug text,p_observed date,p_source text,p_confirmed boolean,p_accounts jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; actor uuid:=auth.uid(); rows_written int; customer jsonb; support jsonb; existing jsonb; supplied jsonb; current_source text; replay boolean;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=actor AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 IF p_confirmed IS DISTINCT FROM true OR p_observed IS NULL OR p_observed NOT BETWEEN current_date-31 AND current_date
 OR p_source IS NULL OR length(btrim(p_source)) NOT BETWEEN 1 AND 240 OR p_source ~ '[[:cntrl:]]'
 OR jsonb_typeof(p_accounts) IS DISTINCT FROM 'array' OR jsonb_array_length(p_accounts)>500
 THEN RAISE EXCEPTION 'confirmed source snapshot required' USING ERRCODE='22023'; END IF;
 IF EXISTS (
  SELECT FROM jsonb_array_elements(p_accounts) r(value)
  WHERE jsonb_typeof(value) IS DISTINCT FROM 'object'
  OR value IS DISTINCT FROM jsonb_build_object('account_key',value->'account_key','lifecycle',value->'lifecycle',
    'at_risk',value->'at_risk','open_cases',value->'open_cases','overdue_cases',value->'overdue_cases')
  OR (value->>'account_key' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') IS DISTINCT FROM true
  OR jsonb_typeof(value->'at_risk') IS DISTINCT FROM 'boolean'
  OR jsonb_typeof(value->'open_cases') IS DISTINCT FROM 'number'
  OR jsonb_typeof(value->'overdue_cases') IS DISTINCT FROM 'number'
  OR (value->>'open_cases' ~ '^[0-9]{1,6}$' AND value->>'overdue_cases' ~ '^[0-9]{1,6}$') IS DISTINCT FROM true
 ) THEN RAISE EXCEPTION 'invalid pseudonymous registry entry' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('sal_customer_registry:'||w::text||':'||p_observed,0));
 SELECT source_ref INTO current_source FROM sal_ops.customer_registry_snapshots WHERE workspace_id=w AND observed_on=p_observed;
 replay:=FOUND;
 IF replay THEN
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.account_key),'[]'::jsonb) INTO existing FROM (
   SELECT account_key,lifecycle,at_risk,open_cases,overdue_cases FROM sal_ops.customer_registry_accounts
   WHERE workspace_id=w AND observed_on=p_observed
  ) x;
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.account_key),'[]'::jsonb) INTO supplied
  FROM jsonb_to_recordset(p_accounts) AS x(account_key uuid,lifecycle text,at_risk boolean,open_cases int,overdue_cases int);
  IF current_source IS DISTINCT FROM btrim(p_source) OR existing IS DISTINCT FROM supplied
  THEN RAISE EXCEPTION 'registry snapshot conflict' USING ERRCODE='40001'; END IF;
  rows_written:=jsonb_array_length(existing);
 ELSE
 INSERT INTO sal_ops.customer_registry_snapshots(workspace_id,observed_on,source_ref,recorded_by)
 VALUES(w,p_observed,btrim(p_source),actor);
 INSERT INTO sal_ops.customer_registry_accounts(workspace_id,observed_on,account_key,lifecycle,at_risk,open_cases,overdue_cases)
 SELECT w,p_observed,account_key,lifecycle,at_risk,open_cases,overdue_cases
 FROM jsonb_to_recordset(p_accounts) AS x(account_key uuid,lifecycle text,at_risk boolean,open_cases int,overdue_cases int);
 GET DIAGNOSTICS rows_written=ROW_COUNT;
 END IF;
 SELECT jsonb_build_object('active_accounts',count(*) FILTER(WHERE lifecycle='active'),
   'accounts_at_risk',count(*) FILTER(WHERE at_risk),
   'onboardings_open',count(*) FILTER(WHERE lifecycle='onboarding')),
  jsonb_build_object('open_cases',coalesce(sum(open_cases),0),'overdue_cases',coalesce(sum(overdue_cases),0))
 INTO customer,support
 FROM sal_ops.customer_registry_accounts WHERE workspace_id=w AND observed_on=p_observed;
 IF NOT replay THEN
  PERFORM public.sal_record_company_memory(p_slug,'commercial.customer-success-summary.'||p_observed,0,customer,btrim(p_source));
  PERFORM public.sal_record_company_memory(p_slug,'commercial.support-summary.'||p_observed,0,support,btrim(p_source));
 END IF;
 RETURN jsonb_build_object('source_status','confirmed','observed_on',p_observed,'registered_accounts',rows_written,
   'customer_success',customer,'support',support);
END $$;

CREATE FUNCTION public.sal_customer_registry_status(p_slug text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; s sal_ops.customer_registry_snapshots%ROWTYPE; n integer;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces ws ON ws.id=m.workspace_id
 WHERE ws.slug=p_slug AND m.user_id=auth.uid() AND m.role IN ('founder','operator');
 IF w IS NULL THEN RAISE EXCEPTION 'registry access denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM sal_ops.customer_registry_snapshots WHERE workspace_id=w ORDER BY observed_on DESC LIMIT 1;
 IF NOT FOUND THEN RETURN jsonb_build_object('source_status','unavailable','registered_accounts',NULL); END IF;
 SELECT count(*) INTO n FROM sal_ops.customer_registry_accounts WHERE workspace_id=w AND observed_on=s.observed_on;
 RETURN jsonb_build_object('source_status',CASE WHEN s.observed_on<current_date-31 THEN 'stale' ELSE 'confirmed' END,
  'registered_accounts',n,'observed_on',s.observed_on);
END $$;
REVOKE ALL ON FUNCTION public.sal_ingest_customer_registry(text,date,text,boolean,jsonb),public.sal_customer_registry_status(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_ingest_customer_registry(text,date,text,boolean,jsonb),public.sal_customer_registry_status(text) TO authenticated;
COMMIT;
