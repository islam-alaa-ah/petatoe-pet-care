-- P10.02 receipt evidence and settlement review candidate. No Daftra dispatch, tax, journal or invoice writes.
begin;
create table public.p10_contract_capture_gate(
 singleton boolean primary key default true check(singleton),
 evidence_capture_ready boolean not null default false
);
insert into public.p10_contract_capture_gate(singleton) values(true);
create table public.p10_contract_receipt_evidence(
 id uuid primary key,
 contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 customer_id uuid not null references public.customers(id) on delete restrict,
 actor_id uuid not null references auth.users(id),
 amount numeric(14,2) not null check(amount>0),
 received_date date not null,
 currency text not null default 'SAR' check(currency='SAR'),
 method text not null check(method in ('cash','bank','card','online','cheque')),
 reference text not null check(length(reference) between 1 and 160),
 treasury_label text not null check(length(treasury_label) between 1 and 120),
 note text not null default '' check(length(note)<=1000),
 recorded_at timestamptz not null default now(),
 remote_state text not null default 'not_dispatched' check(remote_state='not_dispatched')
);
-- Conservatively prevent reuse of a payment reference across contracts until verified route mapping exists.
create unique index p10_receipt_reference_once on public.p10_contract_receipt_evidence(method,lower(trim(reference)));
create table public.p10_contract_settlement_reviews(
 id uuid primary key,contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 actor_id uuid not null references auth.users(id),
 kind text not null check(kind in ('pause','cancel','amend')),
 reason text not null check(length(reason) between 1 and 1000),
 snapshot jsonb not null,
 created_at timestamptz not null default now(),
 withdrawn_at timestamptz,withdrawn_by uuid references auth.users(id),
 resolved_at timestamptz,resolved_by uuid references auth.users(id),resolution text check(resolution in ('paused','cancelled','schedule_amended','value_amended')),
 check((withdrawn_at is null)=(withdrawn_by is null)),
 check((resolved_at is null)=(resolved_by is null) and (resolved_at is null)=(resolution is null)),
 check(withdrawn_at is null or resolved_at is null)
);
create unique index p10_one_open_settlement_review on public.p10_contract_settlement_reviews(contract_id) where withdrawn_at is null and resolved_at is null;
create table public.p10_contract_finance_commands(
 operation_id uuid primary key,contract_id uuid not null references public.customer_contracts(id) on delete restrict,
 actor_id uuid not null references auth.users(id),kind text not null check(kind in ('receipt_evidence','settlement_review','withdraw_review')),
 input jsonb not null,result jsonb not null,created_at timestamptz not null default now()
);
alter table public.p10_contract_capture_gate enable row level security;
alter table public.p10_contract_receipt_evidence enable row level security;
alter table public.p10_contract_settlement_reviews enable row level security;
alter table public.p10_contract_finance_commands enable row level security;
revoke all on public.p10_contract_capture_gate,public.p10_contract_receipt_evidence,public.p10_contract_settlement_reviews,public.p10_contract_finance_commands from public,anon,authenticated;
create function public.p10_contract_financial_read(p_contract uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare c public.customer_contracts%rowtype; declared numeric; result jsonb;
begin
 perform public.p10_assert_admin();
 select * into c from public.customer_contracts where id=p_contract;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
 select jsonb_build_object(
 'contract_id',c.id,'capture_ready',g.evidence_capture_ready,'dispatch_ready',false,
 'declared_received',declared,'remaining_against_declarations',greatest(c.contract_value-declared,0),
 'remote_verified_received',null,'allocated_total',null,'refund_due',null,
 'receipts',coalesce((select jsonb_agg(to_jsonb(x) order by x.received_date,x.recorded_at,x.id) from (select id,amount,received_date,currency,method,reference,treasury_label,note,recorded_at,remote_state from public.p10_contract_receipt_evidence where contract_id=c.id) x),'[]'::jsonb),
 'reviews',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at desc) from (select id,kind,reason,snapshot,created_at,withdrawn_at,resolved_at,resolution from public.p10_contract_settlement_reviews where contract_id=c.id order by created_at desc limit 100) y),'[]'::jsonb)
 ) into result from public.p10_contract_capture_gate g where singleton;
 return result;
end $$;
revoke all on function public.p10_contract_financial_read(uuid) from public,anon,authenticated;
grant execute on function public.p10_contract_financial_read(uuid) to authenticated;
create function public.p10_contract_financial_submit(p_op uuid,p_contract uuid,p_kind text,p_input jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare c public.customer_contracts%rowtype; old_op public.p10_contract_finance_commands%rowtype;
 amt numeric; received date; method_key text; ref text; treasury text; memo text; review_kind text; why text; review_id uuid;
 declared numeric; snapshot jsonb; result jsonb;
begin
 perform public.p10_assert_admin();
 if p_op is null or p_contract is null or p_input is null or jsonb_typeof(p_input)<>'object' or octet_length(p_input::text)>16000
 or p_kind is null or p_kind not in ('receipt_evidence','settlement_review','withdraw_review') then raise exception 'P10_INVALID_FINANCE_COMMAND';end if;
 perform pg_advisory_xact_lock(hashtextextended('P10_FINANCE:'||p_op::text,0));
 select * into old_op from public.p10_contract_finance_commands where operation_id=p_op;
 if found then
  if old_op.actor_id<>auth.uid() or old_op.contract_id<>p_contract or old_op.kind<>p_kind or old_op.input<>p_input then raise exception 'P10_FINANCE_REPLAY_CONFLICT';end if;
  return old_op.result;
 end if;
 select * into c from public.customer_contracts where id=p_contract for update;
 if not found or not exists(select 1 from public.p10_contract_sessions s where s.contract_id=c.id) then raise exception 'P10_CONTRACT_NOT_FOUND';end if;
 if p_kind='receipt_evidence' then
  if not exists(select 1 from public.p10_contract_capture_gate where singleton and evidence_capture_ready) then raise exception 'P10_CAPTURE_RELEASE_HOLD';end if;
  if c.status not in ('نشط','منتهي') then raise exception 'P10_RECEIPT_CONTRACT_STATE';end if;
  if p_input-'amount'-'received_date'-'method'-'reference'-'treasury_label'-'note'-'actual_received'<>'{}'::jsonb or p_input->'actual_received' is distinct from 'true'::jsonb then raise exception 'P10_ACTUAL_RECEIPT_REQUIRED';end if;
  if coalesce(p_input->>'amount','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or coalesce(p_input->>'received_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'P10_INVALID_RECEIPT';end if;
  amt:=(p_input->>'amount')::numeric;received:=(p_input->>'received_date')::date;method_key:=p_input->>'method';
  ref:=trim(coalesce(p_input->>'reference',''));treasury:=trim(coalesce(p_input->>'treasury_label',''));memo:=trim(coalesce(p_input->>'note',''));
  if amt<=0 or received>(now() at time zone 'Asia/Riyadh')::date or received<'2000-01-01'::date or method_key is null or method_key not in ('cash','bank','card','online','cheque') or length(ref) not between 1 and 160 or length(treasury) not between 1 and 120 or length(memo)>1000 then raise exception 'P10_INVALID_RECEIPT';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  if declared+amt>c.contract_value then raise exception 'P10_RECEIPT_EXCEEDS_CONTRACT';end if;
  if exists(select 1 from public.p10_contract_receipt_evidence r where r.method=method_key and lower(trim(r.reference))=lower(ref)) then raise exception 'P10_RECEIPT_REFERENCE_EXISTS';end if;
  insert into public.p10_contract_receipt_evidence(id,contract_id,customer_id,actor_id,amount,received_date,method,reference,treasury_label,note)
  values(p_op,c.id,c.customer_id,auth.uid(),amt,received,method_key,ref,treasury,memo);
  result:=jsonb_build_object('state','receipt_evidence_saved','receipt_id',p_op,'remote_state','not_dispatched','declared_received',declared+amt,'remote_payment_created',false);
 elsif p_kind='settlement_review' then
  if c.status<>'نشط' then raise exception 'P10_REVIEW_CONTRACT_STATE';end if;
  review_kind:=p_input->>'kind';why:=trim(coalesce(p_input->>'reason',''));
  if p_input-'kind'-'reason'<>'{}'::jsonb or review_kind is null or review_kind not in ('pause','cancel','amend') or length(why) not between 1 and 1000 then raise exception 'P10_INVALID_REVIEW';end if;
  if exists(select 1 from public.p10_contract_settlement_reviews x where x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null) then raise exception 'P10_SETTLEMENT_REVIEW_OPEN';end if;
  -- Snapshot is a review artifact, not a financial balance or authorisation to cancel.
  snapshot:=public.p10_contract_detail(c.id);
  select coalesce(sum(r.amount),0) into declared from public.p10_contract_receipt_evidence r where r.contract_id=c.id;
  snapshot:=jsonb_build_object('contract',snapshot->'contract','sessions',snapshot->'sessions','invoices',snapshot->'invoices','due_plan',snapshot->'due_plan','declared_received',declared,'remote_verified_received',null,'refund_due',null,'execution_authorized',false);
  insert into public.p10_contract_settlement_reviews(id,contract_id,actor_id,kind,reason,snapshot) values(p_op,c.id,auth.uid(),review_kind,why,snapshot);
  result:=jsonb_build_object('state','review_saved','review_id',p_op,'appointments_changed',false,'refund_created',false);
 else
  if p_input-'review_id'<>'{}'::jsonb then raise exception 'P10_INVALID_REVIEW';end if;
  review_id:=(p_input->>'review_id')::uuid;
  update public.p10_contract_settlement_reviews x set withdrawn_at=now(),withdrawn_by=auth.uid() where x.id=review_id and x.contract_id=c.id and x.withdrawn_at is null and x.resolved_at is null;
  if not found then raise exception 'P10_OPEN_REVIEW_NOT_FOUND';end if;
  result:=jsonb_build_object('state','review_withdrawn','review_id',review_id,'appointments_changed',false,'refund_created',false);
 end if;
 insert into public.p10_contract_finance_commands(operation_id,contract_id,actor_id,kind,input,result) values(p_op,c.id,auth.uid(),p_kind,p_input,result);
 return result;
end $$;
revoke all on function public.p10_contract_financial_submit(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.p10_contract_financial_submit(uuid,uuid,text,jsonb) to authenticated;
commit;
