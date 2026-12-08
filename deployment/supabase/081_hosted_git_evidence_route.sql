BEGIN;

CREATE OR REPLACE FUNCTION sal_ops.materialize_service_evidence(w uuid)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE plan record; new_job uuid;
BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state IN ('pending','queued','running'))>=100
 THEN RETURN; END IF;
 SELECT p.id,j.category,j.evidence INTO plan
 FROM sal_ops.service_evidence_policies p
 JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
 JOIN sal_ops.agent_controls a ON a.workspace_id=j.workspace_id AND a.category=j.category AND NOT a.paused
 WHERE p.workspace_id=w AND p.remaining>0 AND p.next_due<=clock_timestamp() AND sal_ops.service_evidence_current(w,p.id)
 -- This materializer is called only by the hosted Git claim path.
 -- Public-data grants belong to the database fallback; leave them untouched.
 AND j.delivery_tool='git_revision'
 AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
 AND NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN ('pending','queued','running'))
 ORDER BY p.next_due,p.id LIMIT 1;
 IF NOT FOUND THEN RETURN; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
 VALUES(w,plan.category,'service:'||gen_random_uuid(),plan.evidence,'git_revision','queued',plan.id) RETURNING id INTO new_job;
 UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()+interval '1 hour',remaining=remaining-1 WHERE id=plan.id;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,new_job,'service_authorized',jsonb_build_object('policy_id',plan.id,'worker',session_user));
END $$;

COMMIT;
