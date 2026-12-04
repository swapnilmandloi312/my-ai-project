-- Recheck the existing rolling budget after its hour boundary has passed.
-- Keep the original job ID and command so the verifier sees genuine cron runs.
DO $recheck$
DECLARE
  fallback_job cron.job%ROWTYPE;
  verifier_job cron.job%ROWTYPE;
BEGIN
  SELECT * INTO STRICT fallback_job
  FROM cron.job WHERE jobname = 'swapnil-ai-labs-database-evidence-fallback';
  SELECT * INTO STRICT verifier_job
  FROM cron.job WHERE jobname = 'swapnil-ai-labs-database-evidence-verifier';

  IF NOT fallback_job.active OR NOT verifier_job.active
     OR fallback_job.username IS DISTINCT FROM current_user
     OR verifier_job.username IS DISTINCT FROM fallback_job.username
     OR verifier_job.database IS DISTINCT FROM fallback_job.database
     OR fallback_job.command IS DISTINCT FROM
        'select sal_ops.run_database_evidence_fallback(''swapnil-ai-labs'')'
     OR verifier_job.command IS DISTINCT FROM
        'select sal_ops.verify_database_evidence_fallback(''swapnil-ai-labs'')'
     OR COALESCE(fallback_job.schedule, '') NOT IN ('17 * * * *', '17,19 * * * *')
     OR verifier_job.schedule IS DISTINCT FROM '22 * * * *' THEN
    RAISE EXCEPTION 'Unexpected database evidence scheduler configuration';
  END IF;

  IF fallback_job.schedule = '17 * * * *' THEN
    PERFORM cron.alter_job(job_id := fallback_job.jobid, schedule := '17,19 * * * *');
  END IF;

  IF NOT EXISTS (
    SELECT FROM cron.job
    WHERE jobid = fallback_job.jobid AND jobname = fallback_job.jobname
      AND active AND username = fallback_job.username AND database = fallback_job.database
      AND command = fallback_job.command AND schedule = '17,19 * * * *'
  ) THEN
    RAISE EXCEPTION 'Database evidence recheck schedule was not applied to the existing job';
  END IF;
END
$recheck$;
