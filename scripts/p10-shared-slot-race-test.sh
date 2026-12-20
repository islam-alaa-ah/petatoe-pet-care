#!/usr/bin/env bash
# Disposable fixture database only.
set -euo pipefail
db=(psql -h 127.0.0.1 -U postgres -d fixture -v ON_ERROR_STOP=1 -X)
"${db[@]}" <<'SQL'
update public.p10_contract_release_gate set booking_ready=true;
insert into public.installation_requests(id,customer_id,final_amount,amount_collected) values
('80000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001',0,0),
('80000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000001',0,0);
SQL
(
"${db[@]}" <<'SQL'
begin;
insert into public.installation_execution_visits(id,installation_request_id,scheduled_date,scheduled_time,installation_team_id,technician_name) values('90000000-0000-4000-8000-000000000001','80000000-0000-4000-8000-000000000001','2027-02-01','12:00','60000000-0000-4000-8000-000000000001','Test Groomer');
select pg_sleep(3);
commit;
SQL
) > /tmp/p10-fixture-first.log 2>&1 &
first=$!
sleep 0.5
set +e
"${db[@]}" > /tmp/p10-fixture-second.log 2>&1 <<'SQL'
update public.installation_requests set scheduled_date='2027-02-01',scheduled_time='12:00',installation_team_id='60000000-0000-4000-8000-000000000001',status='مسند' where id='80000000-0000-4000-8000-000000000002';
SQL
second=$?
set -e
wait "$first"
if [ "$second" -eq 0 ] || ! grep -q 'P10_SLOT_CONFLICT' /tmp/p10-fixture-second.log; then cat /tmp/p10-fixture-first.log /tmp/p10-fixture-second.log;exit 1;fi
"${db[@]}" <<'SQL'
do $$begin
 if (select count(*) from public.installation_execution_visits where scheduled_date='2027-02-01')<>1 or exists(select 1 from public.installation_requests where id='80000000-0000-4000-8000-000000000002' and scheduled_date is not null) then raise exception 'P10_RACE_WRONG';end if;
end$$;
update public.p10_contract_release_gate set booking_ready=false;
SQL
echo P10_SHARED_SLOT_RACE_PASS
