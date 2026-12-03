DO $$
DECLARE candidates jsonb;
BEGIN
 candidates:=sal_ops.crossref_research_candidates('[
  {"DOI":"10.7717/peerj-cs.3719/fig-3","type":"component","title":["A Figure"]},
  {"DOI":"10.1234/article","type":"journal-article","title":["An article"],"published":{"date-parts":[[2026]]}},
  {"DOI":"10.1234/unknown","title":["No type"]},
  {"DOI":"10.1234/preprint","type":"posted-content","title":["A preprint"]},
  {"DOI":"10.1234/past-limit","type":"proceedings-article","title":["Outside result limit"]}
 ]');
 IF jsonb_array_length(candidates)<>2 OR candidates->0->>'doi'<>'10.1234/article'
 OR candidates->1->>'doi'<>'10.1234/preprint'
 OR candidates->0->>'review_status'<>'metadata_only'
 OR candidates->0->>'work_type'<>'journal-article' THEN
  RAISE EXCEPTION 'incorrect Crossref research candidates: %',candidates;
 END IF;
 IF sal_ops.crossref_research_candidates('[{"DOI":"10.1234/escape/../end","type":"journal-article","title":["Traversal"]},
 {"DOI":"10.1234/invalid","type":"journal-article","title":[10]},
 {"DOI":"10.1234/book","type":"book","title":["A book"]}]')<>'[]'::jsonb
 OR sal_ops.crossref_research_candidates('{"type":"journal-article"}')<>'[]'::jsonb
 OR has_function_privilege('sal_hourly_worker','sal_ops.crossref_research_candidates(jsonb)','execute') THEN
  RAISE EXCEPTION 'invalid work or unauthorized helper access';
 END IF;
 IF position('select=DOI,title,published,type' IN pg_get_functiondef('sal_ops.collect_daily_opportunity_evidence(text)'::regprocedure))=0
 OR position('crossref_research_candidates(' IN pg_get_functiondef('sal_ops.collect_daily_opportunity_evidence(text)'::regprocedure))=0 THEN
  RAISE EXCEPTION 'discovery integration missing';
 END IF;
END $$;

BEGIN;
DO $$
DECLARE report jsonb;
 w constant uuid:='11111111-1111-1111-1111-111111111111';
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence) VALUES('research',ARRAY['doi']) ON CONFLICT DO NOTHING;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 UPDATE sal_ops.spend_limits SET cap_microusd=0,reserved_microusd=0,settled_microusd=0 WHERE workspace_id=w;
 report:=sal_ops.collect_daily_opportunity_evidence('test-workspace');
 IF report->'crossref_candidates'->0->>'doi' IS DISTINCT FROM '10.1234/accepted'
 OR (report->>'new_research_tasks')::int IS DISTINCT FROM 1
 OR NOT EXISTS (SELECT FROM sal_ops.tasks WHERE workspace_id=w AND task_id='ceo-research-doi-'||md5('10.1234/accepted'))
 OR EXISTS (SELECT FROM sal_ops.tasks WHERE workspace_id=w AND task_id='ceo-research-doi-'||md5('10.7717/peerj-cs.3719/fig-3'))
 THEN RAISE EXCEPTION 'research task staged from unexpected data: %',report; END IF;
END $$;
ROLLBACK;
