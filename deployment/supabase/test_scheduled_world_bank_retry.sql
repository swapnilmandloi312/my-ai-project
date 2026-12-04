-- Disposable provider fixture. No schedule receipts or external writes.
BEGIN;
CREATE SCHEMA sal_github_http;
CREATE TYPE sal_github_http.http_header AS (field text,value text);
CREATE TYPE sal_github_http.http_request AS
 (method text,uri text,headers sal_github_http.http_header[],content_type text,content text);
CREATE SEQUENCE sal_github_http.fixture_calls;
CREATE FUNCTION sal_github_http.http_header(field text,value text)
RETURNS sal_github_http.http_header LANGUAGE sql AS $$
 SELECT (field,value)::sal_github_http.http_header
$$;
CREATE FUNCTION sal_github_http.http_set_curlopt(text,text)
RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE plpgsql AS $$
DECLARE scenario text:=current_setting('sal_test.world_bank_case'); n bigint:=nextval('sal_github_http.fixture_calls');
BEGIN
 IF r.method<>'GET' OR r.uri<>'https://api.worldbank.org/v2/country/IND/indicator/IT.NET.USER.ZS?date=2020:2024&format=json&per_page=10&source=2'
 THEN RAISE EXCEPTION 'unexpected provider route'; END IF;
 IF scenario='timeout' AND n=1 THEN RAISE EXCEPTION USING ERRCODE='38000',MESSAGE='fixture timeout'; END IF;
 IF scenario='permanent' THEN RETURN QUERY SELECT 400,'{}'; RETURN; END IF;
 IF scenario='exhausted' OR (scenario='transient' AND n=1) THEN RETURN QUERY SELECT 503,'{}'; RETURN; END IF;
 IF scenario='invalid' THEN RETURN QUERY SELECT 200,'{}'; RETURN; END IF;
 RETURN QUERY SELECT 200,jsonb_build_array(jsonb_build_object('pages',1),
  jsonb_agg(jsonb_build_object('countryiso3code','IND','indicator',jsonb_build_object('id','IT.NET.USER.ZS'),
   'date',y::text,'value',50)))::text FROM generate_series(2020,2024) y;
END $$;
DO $$
DECLARE req jsonb:='{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2024}';
 scenario text; report jsonb; attempts bigint;
BEGIN
 FOREACH scenario IN ARRAY ARRAY['transient','timeout','exhausted','permanent','invalid','healthy'] LOOP
  PERFORM setval('sal_github_http.fixture_calls',1,false);
  PERFORM set_config('sal_test.world_bank_case',scenario,true);
  report:=sal_ops.database_scheduled_source('data_engineering','world_bank_quality',req);
  SELECT last_value INTO attempts FROM sal_github_http.fixture_calls;
  IF scenario IN ('transient','timeout','exhausted') AND attempts<>2
   OR scenario IN ('permanent','invalid','healthy') AND attempts<>1
   OR scenario IN ('transient','timeout','healthy') AND report->>'quality_status' IS DISTINCT FROM 'checks_passed'
   OR scenario IN ('permanent','invalid','exhausted') AND report IS NOT NULL
  THEN RAISE EXCEPTION 'Unexpected % retry result (% attempts): %',scenario,attempts,report; END IF;
 END LOOP;
END $$;
ROLLBACK;
