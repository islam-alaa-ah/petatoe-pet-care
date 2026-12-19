-- P09.26A: generation-bound release for fully paid bank service baskets.
-- No release row at installation. Existing review, signature and dispatch gates stay in place.
set local lock_timeout='2s';
create table petatoe_p0913.multi_service_release (
 singleton boolean primary key default true check(singleton),
 settings_revision bigint not null,
 generation bigint not null,
 released_at timestamptz not null default clock_timestamp()
);
alter table petatoe_p0913.multi_service_release enable row level security;
revoke all on petatoe_p0913.multi_service_release from public,anon,authenticated,service_role;

create function petatoe_p0913.multi_service_context(p_req uuid,p_vis uuid)
returns table(request_id uuid,visit_id uuid,actor_id uuid,settings_revision bigint,execution_date date,issue_date date)
language sql stable set search_path='' as $body$
 select a.request_id,a.visit_id,a.actor_id,a.settings_revision,a.execution_date,a.issue_date
 from petatoe_p0913.multi_service_approval a where a.request_id=p_req and a.visit_id=p_vis
 union all
 select p_req,p_vis,u.id,m.settings_revision,d.executed,d.today
 from petatoe_p0913.multi_service_release g
 join petatoe_p0913.controlled_mode m on m.singleton and m.enabled and m.generation=g.generation and m.settings_revision=g.settings_revision
 join public.installation_execution_visits v on v.id=p_vis and v.installation_request_id=p_req
 cross join lateral (select (v.completed_at at time zone 'Asia/Riyadh')::date executed,
 (statement_timestamp() at time zone 'Asia/Riyadh')::date today) d
 left join petatoe_p0913.controlled_live_scope c on c.singleton and c.request_id=p_req and c.anchor_visit_id=p_vis
 and c.settings_revision=m.settings_revision and c.authorized_at>=g.released_at and c.expires_at>statement_timestamp()
 join public.user_profiles u on u.id=coalesce(c.actor_id,auth.uid()) and u.is_active and u.role='super_admin'
 where g.singleton and petatoe_p0913.controlled_mode_active(m.settings_revision)
 and not exists(select from petatoe_p0913.activation where enabled)
 and not exists(select from petatoe_p0913.multi_service_approval a where a.request_id=p_req)
 and not exists(select from public.sales_invoices i where i.installation_request_id=p_req)
 and (d.executed=d.today or (d.executed=d.today-1 and extract(day from d.today)>1))
 and ((v.status='بانتظار التأكيد' and auth.uid()=u.id and not exists(
 select from public.daftra_invoice_issue_requests q where q.request_id=p_req))
 or (v.status='مؤكدة' and c.actor_id=u.id and c.service_only and c.plan_schema_version=2
 and c.execution_date=d.executed and (auth.uid() is null or auth.uid()=u.id)))
$body$;
revoke all on function petatoe_p0913.multi_service_context(uuid,uuid) from public,anon,authenticated,service_role;

-- Patch only the source of the per-visit context. Refuse any unexpected baseline.
do $patch$
declare rec record; def text;
begin
 for rec in select * from (values
 ('multi_service_scope_safe','a7b838d1000329bb9f119b637a33daf6'),
 ('authorize_controlled_live','9a243809476c4cb092d2db39f00a8588'),
 ('controlled_scope_allowed','45c849dfd67c39bc0e227a923ff87a13'),
 ('prepare_general_issue_request','6bc36dca96ff20c84674fca15b8813fd')
 ) as expected(fn,digest) loop
 select pg_get_functiondef(oid) into strict def from pg_proc where pronamespace='petatoe_p0913'::regnamespace and proname=rec.fn;
 if md5(def)<>rec.digest or strpos(def,'FROM petatoe_p0913.multi_service_approval a')=0 then raise exception 'unexpected baseline %',rec.fn; end if;
 execute replace(def,'FROM petatoe_p0913.multi_service_approval a','FROM petatoe_p0913.multi_service_context(p_request,p_visit) a');
 end loop;
end $patch$;