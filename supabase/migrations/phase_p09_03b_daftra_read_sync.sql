-- P09.03B: isolated read-only upstream sync, one bounded page per explicit action.
begin;
create table public.daftra_read_cursor (
 singleton boolean primary key default true check(singleton),
 scope text not null default 'full' check(scope in ('full','recent')),
 cycle bigint not null default 1 check(cycle>=1),
 next_page integer not null default 1 check(next_page between 1 and 10000),
 from_date date, to_date date,
 complete boolean not null default false,
 last_success timestamptz,
 last_external_id bigint check(last_external_id>0),
 upstream_total bigint check(upstream_total>=0),
 check((scope='full' and from_date is null and to_date is null) or (scope='recent' and from_date is not null and to_date is not null and from_date<=to_date))
);
insert into public.daftra_read_cursor default values;
create table public.daftra_read_documents (
 external_id bigint primary key check(external_id>0),
 document_no text check(length(document_no)<=100), document_type text check(length(document_type)<=80),
 document_date date, currency text check(length(currency)<=8), gross numeric(18,6),
 source_modified text check(length(source_modified)<=40), changed_at timestamptz not null default now()
);
create table public.daftra_read_runs (
 id uuid primary key default gen_random_uuid(), actor uuid not null,
 cycle bigint not null, scope text not null check(scope in ('full','recent')), page integer not null check(page between 1 and 10000),
 state text not null default 'running' check(state in ('running','completed','failed','unknown')),
 result_code text not null default 'running' check(result_code in ('running','ok','unknown','not_configured','upstream_auth','upstream_rate','upstream_http','upstream_format','upstream_timeout','upstream_network','upstream_page_shift')),
 attempts integer not null default 0 check(attempts between 0 and 2), fetched integer not null default 0 check(fetched between 0 and 10), changed integer not null default 0 check(changed between 0 and fetched),
 started_at timestamptz not null default clock_timestamp(), finished_at timestamptz
);
create unique index daftra_read_single_running on public.daftra_read_runs((true)) where state='running';
create unique index daftra_read_page_once on public.daftra_read_runs(cycle,page) where state='completed';
create index daftra_read_runs_started on public.daftra_read_runs(started_at desc);
alter table public.daftra_read_cursor enable row level security;
alter table public.daftra_read_documents enable row level security;
alter table public.daftra_read_runs enable row level security;
revoke all on public.daftra_read_cursor,public.daftra_read_documents,public.daftra_read_runs from public,anon,authenticated;
create function public.daftra_p09_read_authorize() returns boolean language plpgsql stable security definer set search_path='' as $$
begin perform public.daftra_p09_engine_guard(true); return true; end; $$;
create function public.daftra_p09_read_status() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare c public.daftra_read_cursor%rowtype; logs jsonb; last_probe timestamptz; begin
 perform public.daftra_p09_engine_guard(false);
 select * into strict c from public.daftra_read_cursor where singleton;
 select max(finished_at) into last_probe from public.daftra_engine_operations where kind='probe' and state='completed' and result_code='ok';
 select coalesce(jsonb_agg(to_jsonb(x) order by x.started_at desc,x.id),'[]'::jsonb) into logs from (select id,cycle,scope,page,case when state='running' and started_at<now()-interval '2 minutes' then 'unknown' else state end as state,case when state='running' and started_at<now()-interval '2 minutes' then 'unknown' else result_code end as result_code,attempts,fetched,changed,started_at,finished_at from public.daftra_read_runs order by started_at desc,id limit 30)x;
 return jsonb_build_object('cursor',to_jsonb(c),'cached',(select count(*) from public.daftra_read_documents),'completed',(select count(*) from public.daftra_read_runs where state='completed'),'failed',(select count(*) from public.daftra_read_runs where state in ('failed','unknown') or (state='running' and started_at<now()-interval '2 minutes')),'running',(select count(*) from public.daftra_read_runs where state='running' and started_at>=now()-interval '2 minutes'),'last_probe',last_probe,'logs',logs);
end; $$;
-- Server only: actor comes from the verified session, not user JSON. Lock serializes reservation/finalization.
create function public.daftra_p09_read_reserve(p_actor uuid,p_action text,p_cycle bigint,p_page integer) returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.daftra_read_cursor%rowtype; op uuid; today date:=(clock_timestamp() at time zone 'Asia/Riyadh')::date; begin
 if p_actor is null or p_action is null or p_action not in ('next','recent','full') then raise exception 'DAFTRA_READ_ACTION'; end if;
 perform pg_catalog.pg_advisory_xact_lock(90303,2);
 update public.daftra_read_runs set state='unknown',result_code='unknown',finished_at=clock_timestamp() where state='running' and started_at<clock_timestamp()-interval '2 minutes';
 if exists(select 1 from public.daftra_read_runs where state='running') then raise exception 'DAFTRA_READ_BUSY'; end if;
 if exists(select 1 from public.daftra_read_runs where started_at>clock_timestamp()-interval '30 seconds') then raise exception 'DAFTRA_READ_COOLDOWN'; end if;
 select * into strict c from public.daftra_read_cursor where singleton for update;
 if c.cycle is distinct from p_cycle or c.next_page is distinct from p_page then raise exception 'DAFTRA_READ_STALE'; end if;
 if p_action='next' and c.complete then raise exception 'DAFTRA_READ_ACTION'; end if;
 if p_action<>'next' then
  update public.daftra_read_cursor set scope=p_action,cycle=cycle+1,next_page=1,complete=false,from_date=case when p_action='recent' then today-6 end,to_date=case when p_action='recent' then today end,upstream_total=null,last_external_id=null where singleton returning * into c;
 end if;
 insert into public.daftra_read_runs(actor,cycle,scope,page) values(p_actor,c.cycle,c.scope,c.next_page) returning id into op;
 return jsonb_build_object('id',op,'scope',c.scope,'page',c.next_page,'from_date',c.from_date,'to_date',c.to_date);
end; $$;
create function public.daftra_p09_read_finish(p_id uuid,p_code text,p_attempts integer,p_rows jsonb,p_more boolean,p_total bigint) returns text language plpgsql security definer set search_path='' as $$
declare c public.daftra_read_cursor%rowtype; op public.daftra_read_runs%rowtype; n integer; affected integer; first_id bigint; last_id bigint; begin
 perform pg_catalog.pg_advisory_xact_lock(90303,2);
 select * into op from public.daftra_read_runs where id=p_id and state='running' for update; if not found then return null; end if;
 select * into strict c from public.daftra_read_cursor where singleton for update;
 if op.cycle<>c.cycle or op.page<>c.next_page or c.complete then return null; end if;
 if p_code is null or p_code not in ('ok','not_configured','upstream_auth','upstream_rate','upstream_http','upstream_format','upstream_timeout','upstream_network') or p_attempts is null or p_attempts not between 0 and 2 then raise exception 'DAFTRA_BAD_RESULT'; end if;
 if p_code<>'ok' then
  update public.daftra_read_runs set state='failed',result_code=p_code,attempts=p_attempts,finished_at=clock_timestamp() where id=p_id; return p_code;
 end if;
 if p_rows is null or jsonb_typeof(p_rows)<>'array' or p_more is null or p_total is null or p_total<0 or p_attempts<1 then raise exception 'DAFTRA_BAD_PAGE'; end if;
 n:=jsonb_array_length(p_rows);
 if n>10 or n<>least(10,greatest(0,p_total-(op.page-1)*10)) or p_more is distinct from (op.page*10<p_total) or (p_more and op.page>=10000) then raise exception 'DAFTRA_BAD_PAGE'; end if;
 select min((x->>'external_id')::bigint),max((x->>'external_id')::bigint) into first_id,last_id from jsonb_array_elements(p_rows) x;
 -- Offset pagination is not a snapshot. Stop on detected changes rather than silently advancing.
 if op.page>1 and (c.upstream_total is distinct from p_total or (n>0 and (c.last_external_id is null or first_id<=c.last_external_id))) then
  update public.daftra_read_runs set state='failed',result_code='upstream_page_shift',attempts=p_attempts,finished_at=clock_timestamp() where id=p_id; return 'upstream_page_shift';
 end if;
 insert into public.daftra_read_documents as d(external_id,document_no,document_type,document_date,currency,gross,source_modified)
 select x.external_id,x.document_no,x.document_type,x.document_date,x.currency,x.gross,x.source_modified from jsonb_to_recordset(p_rows) as x(external_id bigint,document_no text,document_type text,document_date date,currency text,gross numeric(18,6),source_modified text)
 on conflict(external_id) do update set document_no=excluded.document_no,document_type=excluded.document_type,document_date=excluded.document_date,currency=excluded.currency,gross=excluded.gross,source_modified=excluded.source_modified,changed_at=clock_timestamp()
 where (d.document_no,d.document_type,d.document_date,d.currency,d.gross,d.source_modified) is distinct from (excluded.document_no,excluded.document_type,excluded.document_date,excluded.currency,excluded.gross,excluded.source_modified);
 get diagnostics affected=row_count;
 update public.daftra_read_cursor set next_page=case when p_more then next_page+1 else next_page end,complete=not p_more,last_success=clock_timestamp(),upstream_total=p_total,last_external_id=coalesce(last_id,last_external_id) where singleton;
 update public.daftra_read_runs set state='completed',result_code='ok',attempts=p_attempts,fetched=n,changed=affected,finished_at=clock_timestamp() where id=p_id;
 return 'ok';
end; $$;
revoke all on function public.daftra_p09_read_authorize(),public.daftra_p09_read_status(),public.daftra_p09_read_reserve(uuid,text,bigint,integer),public.daftra_p09_read_finish(uuid,text,integer,jsonb,boolean,bigint) from public,anon,authenticated;
grant execute on function public.daftra_p09_read_authorize(),public.daftra_p09_read_status() to authenticated;
grant execute on function public.daftra_p09_read_reserve(uuid,text,bigint,integer),public.daftra_p09_read_finish(uuid,text,integer,jsonb,boolean,bigint) to service_role;
commit;
