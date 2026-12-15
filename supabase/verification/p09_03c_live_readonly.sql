-- P09.03C read only. Run at pause/after completed cycle, no invoice/customer data exposed.
select c.scope,c.cycle,c.next_page,c.complete,c.last_success,c.upstream_total,
 (select count(*) from public.daftra_read_documents) as cached_documents,
 (select count(*) from public.daftra_read_runs r where r.cycle=c.cycle and r.state='completed') as current_cycle_batches,
 (select coalesce(sum(r.fetched),0) from public.daftra_read_runs r where r.cycle=c.cycle and r.state='completed') as current_cycle_fetched,
 (select coalesce(sum(r.changed),0) from public.daftra_read_runs r where r.cycle=c.cycle and r.state='completed') as current_cycle_changed,
 (select count(*) from public.daftra_read_runs r join public.daftra_read_runs q on r.id<>q.id and r.started_at<q.started_at and q.started_at<r.finished_at where r.state='completed' and q.state='completed') as overlapping_completed_batches,
 (select count(*) from public.daftra_read_runs where state='completed' and result_code='ok') as completed_batches,
 (select count(*) from public.daftra_read_runs where state in ('failed','unknown')) as failed_or_unknown,
 (select count(*) from public.daftra_read_runs where state='running') as running_batches,
 (select count(*) from (select external_id from public.daftra_read_documents group by external_id having count(*)>1) d) as duplicate_documents,
 (select count(*) from (select cycle,page from public.daftra_read_runs where state='completed' group by cycle,page having count(*)>1) d) as duplicate_completed_pages,
 (select count(*) from public.daftra_engine_operations) as old_engine_records,
 (select requested_mode from public.daftra_integration_settings where singleton) as requested_mode,
 (select revision from public.daftra_integration_settings where singleton) as revision
from public.daftra_read_cursor c where singleton;
