BEGIN;
INSERT INTO sal_ops.company_memory(workspace_id,memory_key,revision,body,source_ref,recorded_by) VALUES
 ('11111111-1111-1111-1111-111111111111','outreach.run-status.2026-11-28',1,'{"campaigns":[{"title":"Brand & Speaker Partnerships","enabled":true,"last_run":"completed"},{"title":"Outbound","enabled":true,"last_run":"failed"}]}','campaign records','aaaaaaaa-0000-0000-0000-000000000001'),
 ('11111111-1111-1111-1111-111111111111','outreach.gmail-evidence.2026-11-28',1,'{"threads_with_sent_label":4,"explicit_sent_thread_links":10,"private_contact":"private@example.test"}','mail evidence','aaaaaaaa-0000-0000-0000-000000000001'),
 ('11111111-1111-1111-1111-111111111111','outreach.gmail-evidence.2026-11-28',2,'{"threads_with_sent_label":9,"explicit_sent_thread_links":10,"private_contact":"private@example.test"}','mail evidence','aaaaaaaa-0000-0000-0000-000000000001'),
 ('22222222-2222-2222-2222-222222222222','outreach.gmail-evidence.2026-11-29',1,'{"threads_with_sent_label":99,"explicit_sent_thread_links":100}','other tenant evidence','bbbbbbbb-0000-0000-0000-000000000002'),
 ('11111111-1111-1111-1111-111111111111','commercial.customer-success-summary.2026-11-28',1,'{"active_accounts":8,"accounts_at_risk":2,"onboardings_open":1}','customer aggregate','aaaaaaaa-0000-0000-0000-000000000001'),
 ('11111111-1111-1111-1111-111111111111','commercial.support-summary.2026-11-28',1,'{"open_cases":4,"overdue_cases":1}','support aggregate','aaaaaaaa-0000-0000-0000-000000000001');

DO $$
DECLARE w uuid:='11111111-1111-1111-1111-111111111111'; j jsonb;
BEGIN
 j:=sal_ops.sales_department_snapshot(w,'sales_ops');
 IF j->>'kind'<>'outbound_pipeline_evidence' OR j->>'enabled_campaigns'<>'2'
  OR j->>'gmail_sent_threads'<>'9' OR j->'provenance'->1->>'revision'<>'2'
  OR j::text LIKE '%private@example.test%' OR j->'verified_pipeline_value' IS DISTINCT FROM 'null'::jsonb THEN
  RAISE EXCEPTION 'sales projection or provenance invalid';
 END IF;
 j:=sal_ops.sales_department_snapshot(w,'growth');
 IF (j->>'send_evidence_coverage_pct')::numeric IS DISTINCT FROM 90
  OR j->'verified_deliveries' IS DISTINCT FROM 'null'::jsonb
  OR j->'verified_conversions' IS DISTINCT FROM 'null'::jsonb THEN
  RAISE EXCEPTION 'growth evidenced coverage invalid';
 END IF;
 j:=sal_ops.sales_department_snapshot(w,'lead_research');
 IF j->>'kind'<>'lead_source_coverage_audit' OR j->>'verified_sent_thread_citations'<>'9'
  OR j->'verified_qualified_leads' IS DISTINCT FROM 'null'::jsonb THEN
  RAISE EXCEPTION 'lead coverage invalid';
 END IF;
 j:=sal_ops.sales_department_snapshot(w,'partnership');
 IF j->'partnership_campaign_run_completed' IS DISTINCT FROM 'true'::jsonb
  OR j->'signed_partnerships' IS DISTINCT FROM 'null'::jsonb THEN
  RAISE EXCEPTION 'partnership coverage invalid';
 END IF;
 j:=sal_ops.sales_department_snapshot(w,'customer_success');
 IF (j->>'at_risk_pct')::numeric IS DISTINCT FROM 25 OR j->>'onboardings_open'<>'1' THEN
  RAISE EXCEPTION 'customer metrics invalid';
 END IF;
 j:=sal_ops.sales_department_snapshot(w,'support_ops');
 IF j->>'open_cases_within_sla'<>'3' OR (j->>'overdue_pct')::numeric IS DISTINCT FROM 25 THEN
  RAISE EXCEPTION 'support metrics invalid';
 END IF;
 BEGIN
  PERFORM sal_ops.sales_department_snapshot('22222222-2222-2222-2222-222222222222','support_ops');
  RAISE EXCEPTION 'missing workspace aggregate accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL;
 END;
 IF has_function_privilege('authenticated','sal_ops.sales_department_snapshot(uuid,text)','EXECUTE')
  OR has_function_privilege('sal_hourly_worker','sal_ops.sales_department_evidence(uuid,uuid)','EXECUTE')
  OR sal_ops.sales_evidence_count('"9"'::jsonb) IS NOT NULL
  OR sal_ops.sales_evidence_count('99999999999999999999999999999999999'::jsonb) IS NOT NULL THEN
  RAISE EXCEPTION 'scope or numeric boundary invalid';
 END IF;
END $$;
ROLLBACK;
