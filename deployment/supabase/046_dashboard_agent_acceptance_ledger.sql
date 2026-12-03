BEGIN;
CREATE OR REPLACE FUNCTION public.sal_business_overview(p_slug text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; outreach jsonb;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces a ON a.id=m.workspace_id
 WHERE a.slug=p_slug AND m.user_id=auth.uid() AND m.role IN ('founder','operator');
 IF w IS NULL THEN RAISE EXCEPTION 'business overview access denied' USING ERRCODE='42501'; END IF;

 SELECT jsonb_build_object(
   'snapshot_date',right(memory_key,10),
   'verified_sent_threads',body->'threads_with_sent_label',
   'delivery_confirmed',NULL,'conversion_confirmed',NULL)
 INTO outreach
 FROM sal_ops.company_memory
 WHERE workspace_id=w AND memory_key ~ '^outreach[.]gmail-evidence[.][0-9]{4}-[0-9]{2}-[0-9]{2}$'
 AND jsonb_typeof(body->'threads_with_sent_label')='number'
 ORDER BY memory_key DESC,revision DESC LIMIT 1;

 RETURN jsonb_build_object(
   'verified_categories',(SELECT count(DISTINCT j.category) FROM sal_ops.jobs j
     JOIN sal_ops.agent_deliverables d ON d.workspace_id=j.workspace_id AND d.job_id=j.id
     WHERE j.workspace_id=w AND j.state='succeeded' AND j.approved_by IS NOT NULL
     AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='succeeded')),
   'recurring_categories',(SELECT count(*) FROM (
     SELECT v.category FROM sal_ops.verified_scheduled_evidence v
     WHERE v.workspace_id=w GROUP BY v.category HAVING count(*)>=2
   ) verified),
   'scheduled_categories',(SELECT count(DISTINCT category) FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w),
   'blocked_tasks',(SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND status='blocked'),
   'settled_microusd',(SELECT settled_microusd FROM sal_ops.spend_limits WHERE workspace_id=w),
   'registered_categories',(SELECT count(*) FROM sal_ops.agent_controls WHERE workspace_id=w),
   'pending_approvals',(SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state='pending' AND approved_by IS NULL AND delivery_tool IS NOT NULL),
   'terminal_failures',(SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state='failed' AND delivery_tool IS NOT NULL),
   'production_acceptance',(
    SELECT coalesce(jsonb_agg(jsonb_build_object(
     'category',a.category,'paused',a.paused,'scheduled_receipts',r.receipts,
     'last_verified_at',r.last_verified,'last_deliverable_at',d.last_deliverable,
     'policy_expires_at',p.expires_at,'blocked_tasks',t.blocked,
     'acceptance',CASE WHEN r.receipts>=2 THEN 'recurring_verified'
        WHEN r.receipts=1 THEN 'first_schedule_verified'
        WHEN d.last_deliverable IS NOT NULL THEN 'historical_deliverable'
        ELSE 'awaiting_evidence' END
    ) ORDER BY a.category),'[]'::jsonb)
    FROM sal_ops.agent_controls a
    CROSS JOIN LATERAL (SELECT count(*) receipts,max(verified_at) last_verified
     FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w AND category=a.category) r
    CROSS JOIN LATERAL (SELECT max(stored_at) last_deliverable
     FROM sal_ops.agent_deliverables WHERE workspace_id=w AND category=a.category) d
    CROSS JOIN LATERAL (SELECT count(*) blocked
     FROM sal_ops.tasks WHERE workspace_id=w AND category=a.category AND status='blocked') t
    LEFT JOIN LATERAL (SELECT max(sp.expires_at) expires_at
     FROM sal_ops.service_evidence_policies sp
     JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(sp.workspace_id,sp.template_id)
     WHERE sp.workspace_id=w AND j.category=a.category AND sp.revoked_at IS NULL
     AND sp.expires_at>statement_timestamp()) p ON true
    WHERE a.workspace_id=w
   ),
   'outreach',outreach,'revenue',NULL
 );
END $$;
REVOKE ALL ON FUNCTION public.sal_business_overview(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_business_overview(text) TO authenticated;
COMMIT;
