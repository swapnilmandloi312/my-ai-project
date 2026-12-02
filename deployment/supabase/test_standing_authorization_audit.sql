BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',true);
SELECT public.sal_set_recurring_evidence_approval('test-workspace','bounded',2,3);
SELECT public.sal_set_recurring_evidence_approval('test-workspace','bounded',0,NULL);
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.job_events e JOIN sal_ops.evidence_schedules s
  ON s.workspace_id=e.workspace_id AND s.template_job=e.job_id
  WHERE s.schedule_key='bounded' AND e.event IN ('standing_authorization_granted','standing_authorization_revoked')
  AND e.detail->>'actor'=s.created_by::text
  AND e.detail->>'tool'='git_revision' AND e.detail->>'additional_spend_cap'='0'
  AND e.detail->>'interval_hours'='1'
  AND ((e.event='standing_authorization_granted' AND e.detail->>'expires_at' IS NOT NULL)
    OR (e.event='standing_authorization_revoked' AND e.detail->>'expires_at' IS NULL
       AND e.detail->>'maximum_occurrences'='0'))) <> 3
 THEN RAISE EXCEPTION 'standing authorization provenance missing'; END IF;
 IF EXISTS(SELECT 1 FROM sal_ops.evidence_schedules WHERE schedule_key='bounded'
  AND (approval_remaining<>0 OR approval_until IS NOT NULL OR approval_founder IS NOT NULL))
 THEN RAISE EXCEPTION 'revocation failed'; END IF;
END $$;
ROLLBACK;
