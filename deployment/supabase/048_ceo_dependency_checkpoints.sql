BEGIN;

-- Dependencies and evidence checkpoints are private to the workspace operator.
CREATE TABLE sal_ops.company_task_dependencies (
 workspace_id uuid NOT NULL,
 task_id text NOT NULL,
 prerequisite_task_id text NOT NULL,
 PRIMARY KEY(workspace_id,task_id,prerequisite_task_id),
 FOREIGN KEY(workspace_id,task_id) REFERENCES sal_ops.tasks(workspace_id,task_id),
 FOREIGN KEY(workspace_id,prerequisite_task_id) REFERENCES sal_ops.tasks(workspace_id,task_id),
 CHECK(task_id<>prerequisite_task_id)
);
CREATE TABLE sal_ops.company_task_checkpoints (
 workspace_id uuid NOT NULL,
 task_id text NOT NULL,
 stage text NOT NULL CHECK(stage IN ('failure_diagnosis','recovery_validation')),
 source_job_id uuid NOT NULL REFERENCES sal_ops.jobs(id),
 source_event_id bigint NOT NULL REFERENCES sal_ops.job_events(id),
 summary jsonb NOT NULL CHECK(jsonb_typeof(summary)='object'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(workspace_id,task_id),
 FOREIGN KEY(workspace_id,task_id) REFERENCES sal_ops.tasks(workspace_id,task_id)
);
ALTER TABLE sal_ops.company_task_dependencies ENABLE ROW LEVEL SECURITY;
ALTER TABLE sal_ops.company_task_checkpoints ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.company_task_dependencies,sal_ops.company_task_checkpoints
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.review_company_recovery(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; candidate record; checkpoint jsonb; diagnosis text; follow_up text;
 diagnosed int:=0; verified int:=0; waiting int; report jsonb; stamp timestamptz:=clock_timestamp();
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','blocked','diagnosed',0,'verified_recoveries',0); END IF;

 -- Diagnose only the CEO tasks attached to a real terminal evidence failure.
 -- The adapter event contains a fixed reason; it cannot establish a root cause.
 FOR candidate IN
  SELECT t.task_id,j.id job_id,j.category,j.delivery_tool,j.attempts,latest.id event_id,
    latest.detail->>'reason' reason,latest.recorded_at
  FROM sal_ops.tasks t
  JOIN sal_ops.jobs j ON j.workspace_id=t.workspace_id AND t.task_id='ceo-recovery-'||j.id
  JOIN LATERAL (
   SELECT e.id,e.detail,e.recorded_at FROM sal_ops.job_events e
   WHERE e.workspace_id=j.workspace_id AND e.job_id=j.id
    AND (e.event='evidence_attempt_failure' OR (e.event='service_recovery' AND e.detail->>'state'='failed'))
   ORDER BY e.id DESC LIMIT 1
  ) latest ON true
  WHERE t.workspace_id=w AND t.status IN ('pending','in_progress')
   AND j.state='failed' AND j.delivery_tool IS NOT NULL AND j.attempts>0
   AND latest.detail->>'reason' IN ('lease_expired','adapter_failed','database_fallback_source_unavailable')
   AND latest.detail->>'attempt'=j.attempts::text
   AND (j.approved_by IS NOT NULL OR j.service_policy_id IS NOT NULL)
   AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='failed')
  ORDER BY latest.id LIMIT 4
 LOOP
  diagnosis:=CASE candidate.reason
   WHEN 'lease_expired' THEN 'Worker completion was not accepted before lease expiry'
   WHEN 'adapter_failed' THEN 'The evidence adapter returned a failure'
   ELSE 'The database fallback could not obtain acceptable source evidence'
  END;
  checkpoint:=jsonb_build_object('job_id',candidate.job_id,'failure_event_id',candidate.event_id,
   'delivery_tool',candidate.delivery_tool,'category',candidate.category,'attempts',candidate.attempts,
   'observed_failure',diagnosis,'root_cause_confirmed',false,'observed_at',candidate.recorded_at);
  INSERT INTO sal_ops.company_task_checkpoints(workspace_id,task_id,stage,source_job_id,source_event_id,summary)
  VALUES(w,candidate.task_id,'failure_diagnosis',candidate.job_id,candidate.event_id,checkpoint)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=stamp,
   title='Triage terminal '||candidate.delivery_tool||' failure from execution evidence',
   evidence_refs=evidence_refs||jsonb_build_array('job-event:'||candidate.event_id)
  WHERE workspace_id=w AND task_id=candidate.task_id;
  follow_up:='ceo-verify-recovery-'||candidate.job_id;
  INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs)
  VALUES(w,follow_up,candidate.category,'Independently validate recovery for '||candidate.delivery_tool,
   'P0','blocked',jsonb_build_array(candidate.job_id::text))
  ON CONFLICT DO NOTHING;
  INSERT INTO sal_ops.company_task_dependencies(workspace_id,task_id,prerequisite_task_id)
  VALUES(w,follow_up,candidate.task_id) ON CONFLICT DO NOTHING;
  diagnosed:=diagnosed+1;
 END LOOP;

 -- Completion consumes a later independently verified run with identical inputs.
 -- Merely writing a worker deliverable or seeing a queued retry never suffices.
 FOR candidate IN
  SELECT t.task_id,original.id failed_job,recovered.job_id,recovered.event_id,recovered.provenance,recovered.verified_at
  FROM sal_ops.tasks t
  JOIN sal_ops.jobs original ON original.workspace_id=t.workspace_id AND t.task_id='ceo-verify-recovery-'||original.id
  JOIN sal_ops.company_task_checkpoints diagnosis_row ON diagnosis_row.workspace_id=t.workspace_id
   AND diagnosis_row.task_id='ceo-recovery-'||original.id AND diagnosis_row.stage='failure_diagnosis'
  JOIN sal_ops.job_events failure ON failure.id=diagnosis_row.source_event_id AND failure.workspace_id=t.workspace_id
  JOIN LATERAL (
   SELECT v.job_id,v.provenance,v.verified_at,min(e.id) event_id
   FROM sal_ops.verified_scheduled_evidence v
   JOIN sal_ops.jobs j ON j.workspace_id=v.workspace_id AND j.id=v.job_id
   JOIN sal_ops.agent_deliverables d ON d.workspace_id=j.workspace_id AND d.job_id=j.id AND d.category=j.category
   JOIN sal_ops.job_events e ON e.workspace_id=j.workspace_id AND e.job_id=j.id AND e.event='succeeded'
   WHERE v.workspace_id=w AND j.state='succeeded' AND j.category=original.category
    AND j.delivery_tool=original.delivery_tool AND j.evidence=original.evidence
    AND d.commit_lease IS NOT NULL AND d.body->'recorded_evidence'=j.evidence AND d.stored_at>failure.recorded_at AND v.verified_at>=d.stored_at
    AND e.id>failure.id AND e.recorded_at>failure.recorded_at
   GROUP BY v.job_id,v.provenance,v.verified_at ORDER BY v.verified_at,v.job_id LIMIT 1
  ) recovered ON true
  WHERE t.workspace_id=w AND t.status IN ('blocked','pending','in_progress')
   AND EXISTS(SELECT FROM sal_ops.company_task_dependencies e
    WHERE e.workspace_id=w AND e.task_id=t.task_id AND e.prerequisite_task_id=diagnosis_row.task_id)
   AND NOT EXISTS(
    SELECT FROM sal_ops.company_task_dependencies e
    JOIN sal_ops.tasks prior ON prior.workspace_id=e.workspace_id AND prior.task_id=e.prerequisite_task_id
    WHERE e.workspace_id=w AND e.task_id=t.task_id AND prior.status IS DISTINCT FROM 'completed'
   )
  ORDER BY recovered.verified_at,t.task_id LIMIT 4
 LOOP
  checkpoint:=jsonb_build_object('failed_job_id',candidate.failed_job,'verified_job_id',candidate.job_id,
   'provenance',candidate.provenance,'verified_at',candidate.verified_at,'same_input',true);
  INSERT INTO sal_ops.company_task_checkpoints(workspace_id,task_id,stage,source_job_id,source_event_id,summary)
  VALUES(w,candidate.task_id,'recovery_validation',candidate.job_id,candidate.event_id,checkpoint)
  ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=stamp,
   evidence_refs=evidence_refs||jsonb_build_array(candidate.job_id::text)
  WHERE workspace_id=w AND task_id=candidate.task_id;
  verified:=verified+1;
 END LOOP;

 SELECT count(*) INTO waiting FROM sal_ops.tasks
 WHERE workspace_id=w AND task_id LIKE 'ceo-verify-recovery-%' AND status='blocked';
 report:=jsonb_build_object('status','evaluated','diagnosed',diagnosed,
  'verified_recoveries',verified,'awaiting_verified_recovery',waiting,'observed_at',stamp);
 IF diagnosed>0 OR verified>0 THEN
  INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
  VALUES(w,'database_cron','company-recovery-'||to_char(stamp AT TIME ZONE 'UTC','YYYYMMDD-HH24'),
   NULL,CASE WHEN waiting>0 THEN 'partial' ELSE 'success' END,'actual_operations',report,stamp,clock_timestamp())
  ON CONFLICT(workspace_id,source,run_id) DO UPDATE SET
   status=EXCLUDED.status,
   summary=EXCLUDED.summary||jsonb_build_object(
    'diagnosed',(sal_ops.run_reports.summary->>'diagnosed')::int+diagnosed,
    'verified_recoveries',(sal_ops.run_reports.summary->>'verified_recoveries')::int+verified),
   observed_at=EXCLUDED.observed_at,completed_at=EXCLUDED.completed_at;
 END IF;
 RETURN report;
END $$;
REVOKE ALL ON FUNCTION sal_ops.review_company_recovery(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

COMMIT;
