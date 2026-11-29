BEGIN;
CREATE OR REPLACE FUNCTION public.sal_set_recurring_evidence_approval(
 p_slug text,p_key text,p_occurrences int,p_hours int
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); changed record;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 IF p_occurrences IS NULL OR p_occurrences NOT BETWEEN 0 AND 24
 OR (p_occurrences>0 AND (p_hours IS NULL OR p_hours NOT BETWEEN 1 AND 24))
 THEN RAISE EXCEPTION 'invalid policy bounds'; END IF;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 UPDATE sal_ops.evidence_schedules p SET approval_remaining=p_occurrences,
   approval_until=CASE WHEN p_occurrences>0 THEN clock_timestamp()+make_interval(hours=>p_hours) END,
   approval_founder=CASE WHEN p_occurrences>0 THEN who END
 FROM sal_ops.jobs j
 WHERE p.workspace_id=w AND p.schedule_key=p_key AND p.created_by=who AND p.enabled
 AND j.workspace_id=w AND j.id=p.template_job AND j.approved_by IS NOT NULL
 AND j.delivery_tool='git_revision' AND j.evidence->>'source_revision' ~ '^[0-9a-f]{40}
 RETURNING p.id,p.template_job,p.interval_hours,p.approval_until,j.category,j.delivery_tool INTO changed;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,changed.template_job,
   CASE WHEN p_occurrences=0 THEN 'standing_authorization_revoked' ELSE 'standing_authorization_granted' END,
   jsonb_build_object('actor',who,'schedule_id',changed.id,'category',changed.category,
    'tool',changed.delivery_tool,'risk','bounded_read_only','interval_hours',changed.interval_hours,
    'maximum_occurrences',p_occurrences,'expires_at',changed.approval_until,'additional_spend_cap',0));
 RETURN true;
END $$;
 RETURNING p.id,p.template_job,p.interval_hours,p.approval_until,j.category,j.delivery_tool INTO changed;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,changed.template_job,
   CASE WHEN p_occurrences=0 THEN 'standing_authorization_revoked' ELSE 'standing_authorization_granted' END,
   jsonb_build_object('actor',who,'schedule_id',changed.id,'category',changed.category,
    'tool',changed.delivery_tool,'risk','bounded_read_only','interval_hours',changed.interval_hours,
    'maximum_occurrences',p_occurrences,'expires_at',changed.approval_until,'additional_spend_cap',0));
 RETURN true;
END $$;
COMMIT;
