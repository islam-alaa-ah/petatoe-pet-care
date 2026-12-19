-- P09.26. Read-only regression report. No identifiers or monetary data in output.
-- Check all completed issues, including the six original cases. Never grants dispatch.
with completed as (
 select q.id,q.anchor_visit_id,e.local_invoice,e.remote_invoice,e.remote_payment,
        e.invoice_journal,e.payment_journal,e.electronic_status,
        l.state,l.remote_id,o.visit_id,v.issue_request_id
 from public.daftra_invoice_issue_requests q
 left join petatoe_p12.finalization_evidence e on e.issue=q.id
 left join public.daftra_p0906_operation_ledger l on l.id=e.operation and l.kind='invoice'
 left join public.daftra_p0906_operation_visits o on o.operation_id=l.id and o.visit_id=q.anchor_visit_id
 left join public.daftra_invoice_issue_request_visits v on v.issue_request_id=q.id and v.visit_id=q.anchor_visit_id
 where q.status='complete'
), evidence as (
 select count(*) completed_count,
 count(*)>=6 and count(distinct id)=count(*) and count(distinct local_invoice)=count(*)
 and count(distinct remote_invoice)=count(*) and count(distinct remote_payment)=count(*)
 and count(distinct invoice_journal)=count(*) and count(distinct payment_journal)=count(*)
 and count(*) filter(where state='complete' and remote_id::text=remote_invoice::text
 and electronic_status='Valid' and visit_id is not null and issue_request_id=id
 and invoice_journal<>payment_journal)=count(*) paid_issue_links_ok
 from completed
), catalog as (
 select count(*) mapped_items,
 count(*)>=96 and count(distinct crm_id)=count(*) and count(distinct daftra_id)=count(*)
 and count(*) filter(where observation->'production_review' @>
 '{"catalog_verified":true,"tax1":1,"vat_rate":15,"tax_included":true}')=count(*) item_review_ok,
 count(distinct daftra_id) filter(where daftra_id in ('253','254') and observation->'production_review'
 @> '{"track_stock":false,"price_authority":"crm_executed_appointment"}')=2 variable_services_ok
 from public.daftra_p0906_catalog_candidates where kind='item' and crm_active and branch_id=1
)
select evidence.*,catalog.*,s.requested_mode,s.revision,
 exists(select from petatoe_p0913.controlled_mode where enabled and settings_revision=s.revision) controlled,
 petatoe_p0913.expanded_dispatch_active(s.revision) expanded,
 (select count(*) from public.installation_execution_visits where status='بانتظار التأكيد') pending_visits,
 (select count(*) from public.daftra_invoice_issue_requests where status='awaiting_issue') awaiting_issue
from evidence cross join catalog cross join public.daftra_integration_settings s where s.singleton;
