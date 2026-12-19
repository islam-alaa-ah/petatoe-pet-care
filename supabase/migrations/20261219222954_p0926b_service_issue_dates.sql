-- P09.26B. Keep cross-month, future and missing execution dates closed.
set local lock_timeout='2s';
do $patch$
declare d text;
begin
 select pg_get_functiondef('petatoe_p0913.build_expanded_plan(uuid,uuid,uuid,uuid[],jsonb,text)'::regprocedure) into d;
 if md5(d)<>'80808bf053037197d7f562714385c496' or strpos(d,'issue_day<>day+1')=0 then raise exception 'plan baseline';end if;
 execute replace(d,'issue_day<>day+1','day IS NULL OR issue_day<day');
 select pg_get_functiondef('petatoe_p0913.multi_service_context(uuid,uuid)'::regprocedure) into d;
 if md5(d)<>'2af21ee57aa00a2e1da83e451aa57a4e' or strpos(d,'(d.executed=d.today or (d.executed=d.today-1 and extract(day from d.today)>1))')=0 then raise exception 'context baseline';end if;
 execute replace(d,'(d.executed=d.today or (d.executed=d.today-1 and extract(day from d.today)>1))','d.executed between date_trunc(''month'',d.today::timestamp)::date and d.today');
end $patch$;