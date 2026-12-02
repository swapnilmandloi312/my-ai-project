BEGIN;

CREATE FUNCTION sal_ops.sales_evidence_count(p_value jsonb) RETURNS integer
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN jsonb_typeof(p_value)='number' AND (p_value #>> '{}') ~ '^(0|[1-9][0-9]{0,7})$'
             THEN (p_value #>> '{}')::integer END;
$$;

CREATE FUNCTION sal_ops.sales_department_snapshot(p_workspace uuid,p_category text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog AS $$
DECLARE campaigns sal_ops.company_memory%ROWTYPE; gmail sal_ops.company_memory%ROWTYPE;
 customer sal_ops.company_memory%ROWTYPE; support sal_ops.company_memory%ROWTYPE;
 enabled integer; completed integer; partner_completed boolean;
 sent integer; reported integer; active_accounts integer;
 risks integer; onboardings integer; open_cases integer; overdue integer;
 result jsonb; provenance jsonb;
BEGIN
 SELECT * INTO campaigns FROM sal_ops.company_memory WHERE workspace_id=p_workspace
  AND memory_key ~ '^outreach\.run-status\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  ORDER BY memory_key DESC,revision DESC LIMIT 1;
 SELECT * INTO gmail FROM sal_ops.company_memory WHERE workspace_id=p_workspace
  AND memory_key ~ '^outreach\.gmail-evidence\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'
  ORDER BY memory_key DESC,revision DESC LIMIT 1;
 IF jsonb_typeof(campaigns.body->'campaigns')='array' THEN
  SELECT count(*) FILTER (WHERE item->'enabled'='true'::jsonb),
         count(*) FILTER (WHERE item->>'last_run'='completed'),
         bool_or(item->>'last_run'='completed') FILTER (WHERE item->>'title'='Brand & Speaker Partnerships')
  INTO enabled,completed,partner_completed
  FROM jsonb_array_elements(campaigns.body->'campaigns') AS item;
 END IF;
 sent:=sal_ops.sales_evidence_count(gmail.body->'threads_with_sent_label');
 reported:=sal_ops.sales_evidence_count(gmail.body->'explicit_sent_thread_links');

 CASE p_category
 WHEN 'sales_ops' THEN
  IF enabled IS NULL AND sent IS NULL THEN RAISE EXCEPTION 'validated sales aggregate required' USING ERRCODE='22023'; END IF;
  result:=jsonb_build_object('kind','outbound_pipeline_evidence','enabled_campaigns',enabled,
   'completed_campaign_runs',completed,'gmail_sent_threads',sent,'verified_pipeline_value',NULL,
   'stage_basis','campaign operation and Gmail sent-label coverage');
  provenance:=jsonb_build_array(
   jsonb_build_object('key',campaigns.memory_key,'revision',campaigns.revision),
   jsonb_build_object('key',gmail.memory_key,'revision',gmail.revision));
 WHEN 'growth' THEN
  IF reported IS NULL OR sent IS NULL OR sent>reported THEN
   RAISE EXCEPTION 'validated sent-evidence coverage required' USING ERRCODE='22023';
  END IF;
  result:=jsonb_build_object('kind','outbound_growth_measurement','reported_sent_links',reported,
   'gmail_sent_threads',sent,'send_evidence_coverage_pct',
   CASE WHEN reported>0 AND sent BETWEEN 0 AND reported THEN round(100.0*sent/reported,2) END,
   'verified_deliveries',NULL,'verified_conversions',NULL,'conversion_rate',NULL);
  provenance:=jsonb_build_array(jsonb_build_object('key',gmail.memory_key,'revision',gmail.revision));
 WHEN 'lead_research' THEN
  IF completed IS NULL AND reported IS NULL THEN RAISE EXCEPTION 'validated source coverage required' USING ERRCODE='22023'; END IF;
  result:=jsonb_build_object('kind','lead_source_coverage_audit','campaigns_enabled',enabled,
   'campaign_runs_completed',completed,'sent_thread_citations',reported,'verified_sent_thread_citations',sent,
   'verified_qualified_leads',NULL,'source_status','campaign records contain no verified lead qualification');
  provenance:=jsonb_build_array(
   jsonb_build_object('key',campaigns.memory_key,'revision',campaigns.revision),
   jsonb_build_object('key',gmail.memory_key,'revision',gmail.revision));
 WHEN 'partnership' THEN
  IF partner_completed IS NULL THEN RAISE EXCEPTION 'partnership campaign status required' USING ERRCODE='22023'; END IF;
  result:=jsonb_build_object('kind','partnership_channel_evidence','partnership_campaign_run_completed',
   partner_completed,'qualified_partner_replies',NULL,'signed_partnerships',NULL);
  provenance:=jsonb_build_array(jsonb_build_object('key',campaigns.memory_key,'revision',campaigns.revision));
 WHEN 'customer_success' THEN
  SELECT * INTO customer FROM sal_ops.company_memory WHERE workspace_id=p_workspace
   AND memory_key ~ '^commercial\.customer-success-summary\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   ORDER BY memory_key DESC,revision DESC LIMIT 1;
  active_accounts:=sal_ops.sales_evidence_count(customer.body->'active_accounts');
  risks:=sal_ops.sales_evidence_count(customer.body->'accounts_at_risk');
  onboardings:=sal_ops.sales_evidence_count(customer.body->'onboardings_open');
  IF active_accounts IS NULL OR risks IS NULL OR onboardings IS NULL OR risks>active_accounts THEN
   RAISE EXCEPTION 'validated customer-success aggregate required' USING ERRCODE='22023';
  END IF;
  result:=jsonb_build_object('kind','customer_success_risk_summary','active_accounts',active_accounts,
   'accounts_at_risk',risks,'onboardings_open',onboardings,
   'at_risk_pct',CASE WHEN active_accounts>0 THEN round(100.0*risks/active_accounts,2) END);
  provenance:=jsonb_build_array(jsonb_build_object('key',customer.memory_key,'revision',customer.revision));
 WHEN 'support_ops' THEN
  SELECT * INTO support FROM sal_ops.company_memory WHERE workspace_id=p_workspace
   AND memory_key ~ '^commercial\.support-summary\.[0-9]{4}-[0-9]{2}-[0-9]{2}$'
   ORDER BY memory_key DESC,revision DESC LIMIT 1;
  open_cases:=sal_ops.sales_evidence_count(support.body->'open_cases');
  overdue:=sal_ops.sales_evidence_count(support.body->'overdue_cases');
  IF open_cases IS NULL OR overdue IS NULL OR overdue>open_cases THEN
   RAISE EXCEPTION 'validated support aggregate required' USING ERRCODE='22023';
  END IF;
  result:=jsonb_build_object('kind','support_backlog_sla_summary','open_cases',open_cases,
   'overdue_cases',overdue,'open_cases_within_sla',open_cases-overdue,
   'overdue_pct',CASE WHEN open_cases>0 THEN round(100.0*overdue/open_cases,2) END);
  provenance:=jsonb_build_array(jsonb_build_object('key',support.memory_key,'revision',support.revision));
 ELSE RAISE EXCEPTION 'unsupported sales evidence category' USING ERRCODE='22023';
 END CASE;
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(provenance) AS item WHERE item->>'key' IS NOT NULL) THEN
  RAISE EXCEPTION 'workspace sales evidence unavailable' USING ERRCODE='22023';
 END IF;
 RETURN result || jsonb_build_object('source','workspace_company_memory',
  'provenance',(SELECT jsonb_agg(item) FROM jsonb_array_elements(provenance) AS item WHERE item->>'key' IS NOT NULL),
  'observed_at',statement_timestamp());
END $$;

REVOKE ALL ON FUNCTION sal_ops.sales_evidence_count(jsonb),sal_ops.sales_department_snapshot(uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.sales_department_evidence(p_id uuid,p_lease uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; category_name text;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT q.category INTO category_name FROM sal_ops.jobs q
  JOIN sal_ops.job_limits l ON l.workspace_id=q.workspace_id
  JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
  WHERE q.workspace_id=w AND q.id=p_id AND q.lease_id=p_lease
   AND q.lease_until>statement_timestamp() AND q.state='running' AND q.approved_by IS NOT NULL
   AND q.delivery_tool='workspace_operations' AND q.evidence='{"snapshot":"workspace"}'::jsonb
   AND NOT l.stopped AND NOT a.paused;
 IF NOT FOUND THEN RAISE EXCEPTION 'active sales operations lease required' USING ERRCODE='42501'; END IF;
 RETURN sal_ops.sales_department_snapshot(w,category_name);
END $$;
REVOKE ALL ON FUNCTION sal_ops.sales_department_evidence(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

COMMIT;
