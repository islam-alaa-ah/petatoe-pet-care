-- P09.02. Additive foundation only. Run precheck before apply.
begin;
insert into public.app_screens(screen_key,screen_name,group_name,display_order,is_active) values
  ('daftraExecutive','لوحة الإدارة التنفيذية','DAFTRA & Business Intelligence',9000,true),
  ('daftraSales','المبيعات والفواتير','DAFTRA & Business Intelligence',9010,true),
  ('daftraInventory','إدارة المخزون','DAFTRA & Business Intelligence',9020,true),
  ('daftraAnalytics','ذكاء الأعمال','DAFTRA & Business Intelligence',9030,true),
  ('daftraZatca','مراقبة الفوترة الإلكترونية','DAFTRA & Business Intelligence',9040,true),
  ('daftraAlerts','التنبيهات والتوصيات','DAFTRA & Business Intelligence',9050,true),
  ('daftraCenter','مركز التكامل والمطابقة','DAFTRA & Business Intelligence',9060,true),
  ('daftraSettings','إعدادات التكامل','DAFTRA & Business Intelligence',9070,true),
  ('daftraIssueInvoice','إصدار فاتورة دفترة (مخطط)','DAFTRA & Business Intelligence',9080,true),
  ('daftraConfirmNoInvoice','تأكيد دون فاتورة دفترة (مخطط)','DAFTRA & Business Intelligence',9090,true),
  ('daftraFullReturn','مرتجع كامل (مخطط)','DAFTRA & Business Intelligence',9100,true),
  ('daftraPartialReturn','مرتجع جزئي (مخطط)','DAFTRA & Business Intelligence',9110,true),
  ('daftraCreditNote','إشعار خصم (مخطط)','DAFTRA & Business Intelligence',9120,true),
  ('daftraCorrection','إعادة فتح موعد للتصحيح (مخطط)','DAFTRA & Business Intelligence',9130,true),
  ('daftraStockRequest','طلب تغذية مخزون (مخطط)','DAFTRA & Business Intelligence',9140,true),
  ('daftraStockApprove','اعتماد طلب مخزون (مخطط)','DAFTRA & Business Intelligence',9150,true),
  ('daftraStockReceive','تأكيد استلام المخزون (مخطط)','DAFTRA & Business Intelligence',9160,true),
  ('daftraSyncReview','معالجة استثناءات التكامل (مخطط)','DAFTRA & Business Intelligence',9170,true)
on conflict(screen_key) do nothing;
-- No grants to existing non-super-admin roles. Preserve any explicit grants on reapply.
insert into public.role_screen_permissions(role,screen_key,can_view,can_add,can_edit,can_delete,can_export)
select 'super_admin'::public.app_role,screen_key,true,true,true,true,true from public.app_screens
where screen_key in ('daftraExecutive', 'daftraSales', 'daftraInventory', 'daftraAnalytics', 'daftraZatca', 'daftraAlerts', 'daftraCenter', 'daftraSettings', 'daftraIssueInvoice', 'daftraConfirmNoInvoice', 'daftraFullReturn', 'daftraPartialReturn', 'daftraCreditNote', 'daftraCorrection', 'daftraStockRequest', 'daftraStockApprove', 'daftraStockReceive', 'daftraSyncReview')
on conflict(role,screen_key) do nothing;
create table if not exists public.daftra_integration_settings (
 singleton boolean primary key default true check(singleton),
 requested_mode text not null default 'manual' check(requested_mode in ('manual','simulation')),
 revision bigint not null default 0 check(revision>=0),
 updated_at timestamptz not null default now(),
 updated_by uuid
);
create table if not exists public.daftra_mode_audit (
 revision bigint primary key,
 old_mode text not null,
 new_mode text not null,
 changed_by uuid not null,
 changed_at timestamptz not null default now()
);
alter table public.daftra_integration_settings enable row level security;
alter table public.daftra_mode_audit enable row level security;
revoke all on public.daftra_integration_settings,public.daftra_mode_audit from public,anon,authenticated;
insert into public.daftra_integration_settings(singleton) values(true) on conflict(singleton) do nothing;
create or replace function public.daftra_p09_get_settings()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.daftra_integration_settings%rowtype;
begin
 if auth.uid() is null or not coalesce(public.has_screen_permission('daftraSettings','view'),false) then
  raise exception 'DAFTRA_PERMISSION_DENIED' using errcode='42501';
 end if;
 select * into strict s from public.daftra_integration_settings where singleton;
 return jsonb_build_object('requested_mode',s.requested_mode,'effective_mode','manual','live_ready',false,'revision',s.revision,'updated_at',s.updated_at);
end; $$;
create or replace function public.daftra_p09_save_mode(p_mode text,p_expected_revision bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.daftra_integration_settings%rowtype; actor uuid:=auth.uid();
begin
 if actor is null or not coalesce(public.has_screen_permission('daftraSettings','view'),false) or not coalesce(public.has_screen_permission('daftraSettings','edit'),false) then
  raise exception 'DAFTRA_PERMISSION_DENIED' using errcode='42501';
 end if;
 if p_mode is null or p_mode not in ('manual','simulation') then
  raise exception 'DAFTRA_LIVE_LOCKED' using errcode='23514';
 end if;
 select * into strict s from public.daftra_integration_settings where singleton for update;
 if p_expected_revision is distinct from s.revision then
  raise exception 'DAFTRA_SETTINGS_CONFLICT' using errcode='40001';
 end if;
 if p_mode is distinct from s.requested_mode then
  insert into public.daftra_mode_audit(revision,old_mode,new_mode,changed_by) values(s.revision+1,s.requested_mode,p_mode,actor);
  update public.daftra_integration_settings set requested_mode=p_mode,revision=s.revision+1,updated_by=actor,updated_at=now() where singleton returning * into s;
 end if;
 return jsonb_build_object('requested_mode',s.requested_mode,'effective_mode','manual','live_ready',false,'revision',s.revision,'updated_at',s.updated_at);
end; $$;
revoke all on function public.daftra_p09_get_settings() from public,anon,authenticated;
revoke all on function public.daftra_p09_save_mode(text,bigint) from public,anon,authenticated;
grant execute on function public.daftra_p09_get_settings() to authenticated;
grant execute on function public.daftra_p09_save_mode(text,bigint) to authenticated;
commit;
