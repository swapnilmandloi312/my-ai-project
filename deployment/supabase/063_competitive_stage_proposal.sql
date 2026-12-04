BEGIN;

-- Advisory only. Session membership is checked before any rollout state is read.
-- This never records or applies an approval, alters a limit, grants a service
-- policy, changes controls, or starts work.
CREATE FUNCTION public.sal_competitive_intelligence_stage_proposal(p_slug text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
 w uuid; stamp timestamptz:=statement_timestamp(); template uuid;
 expected constant text[]:=ARRAY['engineering','quality','architecture','automation','backend','devops',
  'frontend','technical_writing','research','market_research'];
 candidate constant text:='competitive_intelligence';
 lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 policy sal_ops.service_renewal_policies%ROWTYPE; cap sal_ops.service_rolling_budgets%ROWTYPE;
 spend sal_ops.spend_limits%ROWTYPE;
 baseline_receipts jsonb; baseline_verified integer;
 blockers text[]:=ARRAY[]::text[];
 has_policy boolean; has_envelope boolean; proposal_status text;
BEGIN
 SELECT s.id INTO w FROM sal_ops.workspaces s JOIN sal_ops.members m ON m.workspace_id=s.id
 WHERE s.slug=p_slug AND m.user_id=auth.uid() AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;

 SELECT * INTO lim FROM sal_ops.job_limits WHERE workspace_id=w;
 SELECT * INTO env FROM sal_ops.activation_envelopes WHERE workspace_id=w;
 SELECT * INTO policy FROM sal_ops.service_renewal_policies WHERE workspace_id=w;
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=w;
 SELECT * INTO spend FROM sal_ops.spend_limits WHERE workspace_id=w;
 SELECT
  count(*) FILTER(WHERE receipts>=2)::integer,jsonb_object_agg(category,receipts)
 INTO baseline_verified,baseline_receipts
 FROM (
  SELECT b.category,count(DISTINCT split_part(v.run_id,':',1)) AS receipts
  FROM unnest(expected) b(category)
  LEFT JOIN sal_ops.verified_scheduled_evidence v ON v.workspace_id=w AND v.category=b.category
  GROUP BY b.category
 ) baseline;
 SELECT j.id INTO template FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
  ON (d.workspace_id,d.job_id,d.category,d.tool)=(j.workspace_id,j.id,j.category,j.delivery_tool)
 WHERE j.workspace_id=w AND j.category=candidate AND j.delivery_tool='npm_download_comparison'
  AND j.state='succeeded' AND j.approved_by IS NOT NULL AND d.commit_lease IS NOT NULL
  AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
 ORDER BY d.stored_at DESC,j.id LIMIT 1;

 has_policy:=coalesce(candidate=ANY(policy.eligible_categories),false);
 has_envelope:=coalesce(candidate=ANY(env.eligible_categories),false);
 IF baseline_verified<>10 THEN blockers:=array_append(blockers,'baseline_recurring_unverified'); END IF;
 IF template IS NULL THEN blockers:=array_append(blockers,'reviewed_template_missing'); END IF;
 IF lim.workspace_id IS NULL OR lim.stopped THEN blockers:=array_append(blockers,'emergency_stop_or_controls_missing'); END IF;
 IF env.workspace_id IS NULL OR env.revoked_at IS NOT NULL OR env.expires_at<stamp+interval '6 hours'
 THEN blockers:=array_append(blockers,'inactive_or_ending_envelope'); END IF;
 IF policy.workspace_id IS NULL OR policy.revoked_at IS NOT NULL OR policy.not_before>stamp
   OR policy.authorized_until<stamp+interval '6 hours'
 THEN blockers:=array_append(blockers,'inactive_or_ending_standing_policy'); END IF;
 IF cap.workspace_id IS NULL OR cap.revoked_at IS NOT NULL OR cap.expires_at<stamp+interval '6 hours'
   OR cap.hourly_limit>policy.hourly_limit OR cap.daily_limit>policy.daily_limit
   OR cap.concurrency_limit>policy.concurrency_limit
 THEN blockers:=array_append(blockers,'inactive_or_excess_rolling_limits'); END IF;
 IF spend.workspace_id IS NULL OR spend.cap_microusd<>0 OR spend.reserved_microusd<>0 OR spend.settled_microusd<>0
 THEN blockers:=array_append(blockers,'zero_spend_not_confirmed'); END IF;
 IF env.eligible_categories[1:10] IS DISTINCT FROM expected
   OR NOT coalesce(env.eligible_categories<@policy.eligible_categories,false)
   OR (has_envelope AND env.eligible_categories[11] IS DISTINCT FROM candidate)
   OR (NOT has_envelope AND cardinality(env.eligible_categories)<>10)
   OR (NOT has_policy AND cardinality(policy.eligible_categories)>=40)
   OR cardinality(env.eligible_categories)<>(SELECT count(DISTINCT x) FROM unnest(env.eligible_categories) e(x))
   OR cardinality(policy.eligible_categories)<>(SELECT count(DISTINCT x) FROM unnest(policy.eligible_categories) p(x))
 THEN blockers:=array_append(blockers,'baseline_scope_or_append_order_mismatch'); END IF;
 IF env.max_total_attempts-lim.attempts_used<2 OR NOT sal_ops.service_budget_available(w)
 THEN blockers:=array_append(blockers,'existing_attempt_capacity_unavailable'); END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.worker_bindings b WHERE b.workspace_id=w
  AND b.role_name='sal_hourly_worker' AND b.enabled)
 THEN blockers:=array_append(blockers,'worker_binding_unavailable'); END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.agent_controls c WHERE c.workspace_id=w AND c.category=candidate)
 THEN blockers:=array_append(blockers,'candidate_control_missing'); END IF;
 IF EXISTS(SELECT FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.category=candidate AND j.state IN ('pending','queued','running'))
 THEN blockers:=array_append(blockers,'candidate_work_already_outstanding'); END IF;
 IF EXISTS (SELECT FROM (
  SELECT a.revoked_at FROM sal_ops.service_evidence_policies a JOIN sal_ops.jobs j
   ON (j.workspace_id,j.id)=(a.workspace_id,a.template_id)
  WHERE a.workspace_id=w AND j.category=candidate ORDER BY a.expires_at DESC,a.id LIMIT 1
 ) latest WHERE latest.revoked_at IS NOT NULL)
 THEN blockers:=array_append(blockers,'candidate_latest_grant_revoked'); END IF;

 proposal_status:=CASE WHEN cardinality(blockers)>0 THEN 'blocked' WHEN has_policy AND has_envelope
  THEN 'already_in_scope' ELSE 'eligible_to_request_approval' END;
 RETURN jsonb_build_object('proposal_version',1,'category',candidate,'proposed_envelope_rank',11,
  'status',proposal_status,'blockers',blockers,'separate_scope_authorization_required',NOT(has_policy AND has_envelope),
  'baseline_recurring_verified',baseline_verified,'baseline_distinct_receipts',baseline_receipts,
  'reviewed_template_id',template,
  'current_scope',jsonb_build_object('standing',has_policy,'rollout',has_envelope),
  'requested_diff',jsonb_build_object('append_to_standing',CASE WHEN has_policy THEN '[]'::jsonb ELSE jsonb_build_array(candidate) END,
   'append_to_rollout',CASE WHEN has_envelope THEN '[]'::jsonb ELSE jsonb_build_array(candidate) END),
  'unchanged_limits',jsonb_build_object('hourly',cap.hourly_limit,'daily',cap.daily_limit,
   'weekly',policy.weekly_limit,'concurrency',cap.concurrency_limit,'lifetime_envelope',env.max_total_attempts,
   'additional_spend_microusd',0),
  'applies_changes',false,'creates_grant',false,'starts_work',false);
END $$;

REVOKE ALL ON FUNCTION public.sal_competitive_intelligence_stage_proposal(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_competitive_intelligence_stage_proposal(text) TO authenticated;
COMMIT;
