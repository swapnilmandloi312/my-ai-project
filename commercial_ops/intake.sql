-- Review candidate only. No route, public grants, or live migration.
-- Install within the already private sal_ops schema. Caller is a scoped backend.
begin;
create table sal_ops.intake_case (
 workspace_id uuid not null references sal_ops.workspaces(id),
 request_id uuid not null, address_mac text not null, source_mac text not null,
 payload_mac text not null, consent_ref uuid not null, received_at timestamptz not null default now(),
 scope text not null default 'reply-only-v1' check(scope='reply-only-v1'),
 crm text not null check(crm in ('hubspot','highlevel','other')),
 volume integer not null check(volume between 1 and 1000000),
 has_owner boolean not null, status text not null check(status in ('review','exception')),
 primary key(workspace_id,request_id),unique(workspace_id,address_mac));
create table sal_ops.intake_log(
 workspace_id uuid not null references sal_ops.workspaces(id), event_id uuid default gen_random_uuid(),
 request_id uuid not null, source_mac text not null, outcome text not null,
 observed_at timestamptz not null default now(), primary key(workspace_id,event_id));
create index intake_window on sal_ops.intake_log(workspace_id,source_mac,observed_at);
alter table sal_ops.intake_case enable row level security;
alter table sal_ops.intake_log enable row level security;
revoke all on sal_ops.intake_case,sal_ops.intake_log from public,anon,authenticated;
create function sal_ops.record_intake(w uuid,r uuid,a text,s text,p text,e uuid,c text,v integer,o boolean)
returns text language plpgsql security invoker set search_path=pg_catalog as $$
declare result text; existing sal_ops.intake_case%rowtype;
begin
 if w is null or r is null or e is null or a is null or p is null or s is null
    or a !~ '^[a-f0-9]{64}$' or s !~ '^[a-f0-9]{64}$' or p !~ '^[a-f0-9]{64}$'
    or c is null or c not in ('hubspot','highlevel','other') or v is null or v not between 1 and 1000000 or o is null
 then raise exception 'invalid intake'; end if;
 perform pg_advisory_xact_lock(hashtextextended(w::text,0));
 if (select count(*) from sal_ops.intake_log where workspace_id=w and source_mac=s
  and observed_at>now()-interval '1 hour')>=5 then return 'throttled'; end if;
 select * into existing from sal_ops.intake_case where workspace_id=w and request_id=r;
 if found then
   result:=case when existing.payload_mac=p then 'replay' else 'conflict' end;
 elsif exists(select from sal_ops.intake_case where workspace_id=w and address_mac=a) then
   result:='duplicate_review';
 else
   result:=case when o and c<>'other' then 'review' else 'exception' end;
   insert into sal_ops.intake_case(workspace_id,request_id,address_mac,source_mac,payload_mac,
       consent_ref,crm,volume,has_owner,status) values(w,r,a,s,p,e,c,v,o,result);
 end if;
 insert into sal_ops.intake_log(workspace_id,request_id,source_mac,outcome) values(w,r,s,result);
 return result;
end $$;
revoke all on function sal_ops.record_intake(uuid,uuid,text,text,text,uuid,text,integer,boolean)
 from public,anon,authenticated;
commit;
