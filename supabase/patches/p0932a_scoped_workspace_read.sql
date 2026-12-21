-- P09.32A: scoped read-only invoice workspace. No financial authorization change.
DO $check$ BEGIN
IF to_regprocedure('petatoe_p0913.workspace_read_scope_p0932(uuid,uuid[])') IS NOT NULL THEN RAISE EXCEPTION 'P0932_HELPER_EXISTS'; END IF;
IF replace(pg_get_functiondef('public.daftra_p0914_workspace()'::regprocedure),chr(13),'') IS DISTINCT FROM $baseline0$CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin')
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='complete' ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$
$baseline0$ THEN RAISE EXCEPTION 'P0932_BASELINE_CHANGED_0'; END IF;
IF replace(pg_get_functiondef('public.daftra_p09_invoice_workspace()'::regprocedure),chr(13),'') IS DISTINCT FROM $baseline1$CREATE OR REPLACE FUNCTION public.daftra_p09_invoice_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; queued jsonb; previews jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=auth.uid() AND p.is_active AND p.role='super_admin') OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('installationCompletion','view'),false) THEN RAISE EXCEPTION 'P090607_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF s.requested_mode NOT IN ('manual','simulation') THEN RAISE EXCEPTION 'P090607_MODE_HOLD'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status',q.status) ORDER BY q.created_at DESC,q.id),'[]'::jsonb) INTO queued FROM (SELECT id,snapshot,status,created_at FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' ORDER BY created_at DESC,id LIMIT 50) q;
 WITH anchors AS (
 SELECT DISTINCT ON(v.installation_request_id,v.installation_team_id,v.scheduled_date) v.id,v.installation_request_id,v.installation_team_id,v.scheduled_date,v.completed_at
 FROM public.installation_execution_visits v WHERE v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.installation_team_id IS NOT NULL AND v.scheduled_date IS NOT NULL
 ORDER BY v.installation_request_id,v.installation_team_id,v.scheduled_date,v.id
 ), visit_groups AS (
 SELECT a.*,public.get_installation_execution_group_visit_ids(a.installation_request_id,a.id) ids FROM anchors a
 ), eligible AS (
 SELECT g.* FROM visit_groups g WHERE cardinality(g.ids) BETWEEN 1 AND 100
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(g.ids) AND (x.status IS DISTINCT FROM 'بانتظار التأكيد' OR (x.completed_at AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM (g.completed_at AT TIME ZONE 'Asia/Riyadh')::date))
 AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits x WHERE x.visit_id=ANY(g.ids))
 AND NOT EXISTS(SELECT 1 FROM public.sales_invoices x WHERE x.installation_request_id=g.installation_request_id AND (x.installation_execution_visit_id IS NULL OR x.installation_execution_visit_id=ANY(g.ids)) AND x.status IS DISTINCT FROM 'ملغاة')
 ORDER BY g.completed_at DESC,g.id LIMIT 50
 ), preview_rows AS (
 SELECT g.id,g.completed_at,jsonb_build_object('requestNumber',coalesce(r.request_number,''),'customerName',coalesce(c.customer_name,''),'executionDate',(g.completed_at AT TIME ZONE 'Asia/Riyadh')::date,'visitCount',cardinality(g.ids),'status','preview_only','lines',ls.lines) item
 FROM eligible g JOIN public.installation_requests r ON r.id=g.installation_request_id LEFT JOIN public.customers c ON c.id=r.customer_id
 CROSS JOIN LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('name',q.name,'quantity',q.qty,'unitPrice',q.price) ORDER BY q.id),'[]'::jsonb) lines FROM (SELECT rs.id,coalesce(st.name,'') name,CASE WHEN bool_or(vs.executed_quantity IS NULL) THEN NULL ELSE sum(vs.executed_quantity) END qty,coalesce(rs.unit_price,0) price FROM public.installation_execution_visit_services vs JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id LEFT JOIN public.installation_service_types st ON st.id=rs.service_type_id WHERE vs.visit_id=ANY(g.ids) GROUP BY rs.id,st.name,rs.unit_price ORDER BY rs.id LIMIT 101) q) ls
 WHERE jsonb_array_length(ls.lines) BETWEEN 1 AND 100
 ) SELECT coalesce(jsonb_agg(item ORDER BY completed_at DESC,id),'[]'::jsonb) INTO previews FROM preview_rows;
 RETURN jsonb_build_object('code','P090607_INVOICE_WORKSPACE','mode',s.requested_mode,'revision',s.revision,'dispatchAllowed',false,'queue',queued,'preview',previews);
END $function$
$baseline1$ THEN RAISE EXCEPTION 'P0932_BASELINE_CHANGED_1'; END IF;
IF replace(pg_get_functiondef('public.daftra_p09_workspace_r2()'::regprocedure),chr(13),'') IS DISTINCT FROM $baseline2$CREATE OR REPLACE FUNCTION public.daftra_p09_workspace_r2()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b jsonb; item jsonb; rows_out jsonb:='[]'; q public.daftra_invoice_issue_requests%rowtype;
 state_now text; num text; linked boolean; receipts numeric;
begin
 if auth.uid() is null or not exists(select from public.user_profiles where id=auth.uid() and is_active and role='super_admin')
 or public.has_screen_permission('daftraIssueInvoice','view') is not true
 or public.has_screen_permission('installationCompletion','view') is not true then raise exception 'DENIED' using errcode='42501'; end if;
 b:=public.daftra_p09_invoice_workspace();
 if b->>'code' is distinct from 'P090607_INVOICE_WORKSPACE' or b->'dispatchAllowed' is distinct from 'false'::jsonb or jsonb_typeof(b->'queue') is distinct from 'array' or jsonb_array_length(b->'queue')>50 then raise exception 'UNSUPPORTED_WORKSPACE'; end if;
 for item in select value from jsonb_array_elements(b->'queue') loop
  begin
   select * into strict q from public.daftra_invoice_issue_requests r
   where r.status='awaiting_issue' and r.snapshot @> (item-array['status','executionState','verifiedNumber','receiptTotal','customerLinked','sameDay'])
   and r.snapshot->>'requestNumber'=item->>'requestNumber' and r.snapshot->>'executionDate'=item->>'executionDate'
   and r.snapshot->'lines'=item->'lines' and r.snapshot_sha256=encode(sha256(convert_to(r.snapshot::text,'UTF8')),'hex');
   select l.state into state_now from public.daftra_p0906_operation_visits v join public.daftra_p0906_operation_ledger l on l.id=v.operation_id
    where v.visit_id=q.anchor_visit_id and l.kind='invoice';
   num:=null;
   if state_now='complete' then
    select max(invoice_number) into num from public.sales_invoices where installation_request_id=q.request_id and installation_execution_visit_id=any(q.visit_ids) and status='صادرة' and not is_without_invoice having count(*)=1;
   end if;
   select count(*)=1 into linked from public.daftra_customer_links where crm_id=(q.snapshot->>'customerId')::uuid and branch_id=1;
   select coalesce(sum((j->>'amount')::numeric),0) into receipts from jsonb_array_elements(q.snapshot->'receipts') j;
   item:=item||jsonb_build_object('executionState',coalesce(state_now,'none'),'verifiedNumber',num,'receiptTotal',receipts,'customerLinked',linked,
    'sameDay',(q.snapshot->>'executionDate')::date=(now() at time zone 'Asia/Riyadh')::date,
    'requestId',q.request_id,'visitId',q.anchor_visit_id);
  exception when no_data_found or too_many_rows then
   item:=item||jsonb_build_object('executionState','hold');
  end;
  rows_out:=rows_out||jsonb_build_array(item);
 end loop;
 return b||jsonb_build_object('queue',rows_out);
end $function$
$baseline2$ THEN RAISE EXCEPTION 'P0932_BASELINE_CHANGED_2'; END IF;
END $check$;
CREATE FUNCTION petatoe_p0913.workspace_read_scope_p0932(p_request uuid,p_ids uuid[]) RETURNS boolean
 LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO ''
 AS $scope$
 SELECT CASE
  WHEN auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=auth.uid() AND u.is_active)
    OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE
    OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN false
  WHEN public.current_user_role()='super_admin' THEN true
  WHEN p_request IS NULL OR coalesce(cardinality(p_ids),0) NOT BETWEEN 1 AND 100 OR array_position(p_ids,NULL) IS NOT NULL THEN false
  ELSE EXISTS(SELECT 1 FROM public.installation_requests r
    WHERE r.id=p_request AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE
    AND (SELECT count(*) FROM public.installation_execution_visits v
     WHERE v.id=ANY(p_ids) AND v.installation_request_id=r.id
       AND public.can_access_installation_request_scope(r.representative_id,v.installation_team_id) IS TRUE)=cardinality(p_ids))
 END
 $scope$;
REVOKE ALL ON FUNCTION petatoe_p0913.workspace_read_scope_p0932(uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p09_invoice_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; queued jsonb; previews jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles p WHERE p.id=auth.uid() AND p.is_active) OR NOT coalesce(public.has_screen_permission('daftraIssueInvoice','view'),false) OR NOT coalesce(public.has_screen_permission('installationCompletion','view'),false) THEN RAISE EXCEPTION 'P090607_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 IF s.requested_mode NOT IN ('manual','simulation') THEN RAISE EXCEPTION 'P090607_MODE_HOLD'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status',q.status) ORDER BY q.created_at DESC,q.id),'[]'::jsonb) INTO queued FROM (SELECT id,snapshot,status,created_at FROM public.daftra_invoice_issue_requests WHERE status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50) q;
 WITH anchors AS (
 SELECT DISTINCT ON(v.installation_request_id,v.installation_team_id,v.scheduled_date) v.id,v.installation_request_id,v.installation_team_id,v.scheduled_date,v.completed_at
 FROM public.installation_execution_visits v WHERE v.status='بانتظار التأكيد' AND v.completed_at IS NOT NULL AND v.installation_team_id IS NOT NULL AND v.scheduled_date IS NOT NULL
 ORDER BY v.installation_request_id,v.installation_team_id,v.scheduled_date,v.id
 ), visit_groups AS (
 SELECT a.*,public.get_installation_execution_group_visit_ids(a.installation_request_id,a.id) ids FROM anchors a
 ), eligible AS (
 SELECT g.* FROM visit_groups g WHERE cardinality(g.ids) BETWEEN 1 AND 100
 AND petatoe_p0913.workspace_read_scope_p0932(g.installation_request_id,g.ids)
 AND NOT EXISTS(SELECT 1 FROM public.installation_execution_visits x WHERE x.id=ANY(g.ids) AND (x.status IS DISTINCT FROM 'بانتظار التأكيد' OR (x.completed_at AT TIME ZONE 'Asia/Riyadh')::date IS DISTINCT FROM (g.completed_at AT TIME ZONE 'Asia/Riyadh')::date))
 AND NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_request_visits x WHERE x.visit_id=ANY(g.ids))
 AND NOT EXISTS(SELECT 1 FROM public.sales_invoices x WHERE x.installation_request_id=g.installation_request_id AND (x.installation_execution_visit_id IS NULL OR x.installation_execution_visit_id=ANY(g.ids)) AND x.status IS DISTINCT FROM 'ملغاة')
 ORDER BY g.completed_at DESC,g.id LIMIT 50
 ), preview_rows AS (
 SELECT g.id,g.completed_at,jsonb_build_object('requestNumber',coalesce(r.request_number,''),'customerName',coalesce(c.customer_name,''),'executionDate',(g.completed_at AT TIME ZONE 'Asia/Riyadh')::date,'visitCount',cardinality(g.ids),'status','preview_only','lines',ls.lines) item
 FROM eligible g JOIN public.installation_requests r ON r.id=g.installation_request_id LEFT JOIN public.customers c ON c.id=r.customer_id
 CROSS JOIN LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('name',q.name,'quantity',q.qty,'unitPrice',q.price) ORDER BY q.id),'[]'::jsonb) lines FROM (SELECT rs.id,coalesce(st.name,'') name,CASE WHEN bool_or(vs.executed_quantity IS NULL) THEN NULL ELSE sum(vs.executed_quantity) END qty,coalesce(rs.unit_price,0) price FROM public.installation_execution_visit_services vs JOIN public.installation_request_services rs ON rs.id=vs.request_service_id AND rs.installation_request_id=r.id LEFT JOIN public.installation_service_types st ON st.id=rs.service_type_id WHERE vs.visit_id=ANY(g.ids) GROUP BY rs.id,st.name,rs.unit_price ORDER BY rs.id LIMIT 101) q) ls
 WHERE jsonb_array_length(ls.lines) BETWEEN 1 AND 100
 ) SELECT coalesce(jsonb_agg(item ORDER BY completed_at DESC,id),'[]'::jsonb) INTO previews FROM preview_rows;
 RETURN jsonb_build_object('code','P090607_INVOICE_WORKSPACE','mode',s.requested_mode,'revision',s.revision,'dispatchAllowed',false,'queue',queued,'preview',previews);
END $function$;
CREATE OR REPLACE FUNCTION public.daftra_p09_workspace_r2()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b jsonb; item jsonb; rows_out jsonb:='[]'; q public.daftra_invoice_issue_requests%rowtype;
 state_now text; num text; linked boolean; receipts numeric;
begin
 if auth.uid() is null or not exists(select from public.user_profiles where id=auth.uid() and is_active)
 or public.has_screen_permission('daftraIssueInvoice','view') is not true
 or public.has_screen_permission('installationCompletion','view') is not true then raise exception 'DENIED' using errcode='42501'; end if;
 b:=public.daftra_p09_invoice_workspace();
 if b->>'code' is distinct from 'P090607_INVOICE_WORKSPACE' or b->'dispatchAllowed' is distinct from 'false'::jsonb or jsonb_typeof(b->'queue') is distinct from 'array' or jsonb_array_length(b->'queue')>50 then raise exception 'UNSUPPORTED_WORKSPACE'; end if;
 for item in select value from jsonb_array_elements(b->'queue') loop
  begin
   select * into strict q from public.daftra_invoice_issue_requests r
   where r.status='awaiting_issue' and petatoe_p0913.workspace_read_scope_p0932(r.request_id,r.visit_ids) and r.snapshot @> (item-array['status','executionState','verifiedNumber','receiptTotal','customerLinked','sameDay'])
   and r.snapshot->>'requestNumber'=item->>'requestNumber' and r.snapshot->>'executionDate'=item->>'executionDate'
   and r.snapshot->'lines'=item->'lines' and r.snapshot_sha256=encode(sha256(convert_to(r.snapshot::text,'UTF8')),'hex');
   select l.state into state_now from public.daftra_p0906_operation_visits v join public.daftra_p0906_operation_ledger l on l.id=v.operation_id
    where v.visit_id=q.anchor_visit_id and l.kind='invoice';
   num:=null;
   if state_now='complete' then
    select max(invoice_number) into num from public.sales_invoices where installation_request_id=q.request_id and installation_execution_visit_id=any(q.visit_ids) and status='صادرة' and not is_without_invoice having count(*)=1;
   end if;
   select count(*)=1 into linked from public.daftra_customer_links where crm_id=(q.snapshot->>'customerId')::uuid and branch_id=1;
   select coalesce(sum((j->>'amount')::numeric),0) into receipts from jsonb_array_elements(q.snapshot->'receipts') j;
   item:=item||jsonb_build_object('executionState',coalesce(state_now,'none'),'verifiedNumber',num,'receiptTotal',receipts,'customerLinked',linked,
    'sameDay',(q.snapshot->>'executionDate')::date=(now() at time zone 'Asia/Riyadh')::date,
    'requestId',q.request_id,'visitId',q.anchor_visit_id);
  exception when no_data_found or too_many_rows then
   item:=item||jsonb_build_object('executionState','hold');
  end;
  rows_out:=rows_out||jsonb_build_array(item);
 end loop;
 return b||jsonb_build_object('queue',rows_out);
end $function$;
CREATE OR REPLACE FUNCTION public.daftra_p0914_workspace()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b jsonb; item jsonb; q public.daftra_invoice_issue_requests%ROWTYPE; rows_out jsonb:='[]'; completed jsonb:='[]'; l jsonb; n text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active)
 OR public.has_screen_permission('daftraIssueInvoice','view') IS NOT TRUE OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE THEN RAISE EXCEPTION 'P0914_DENIED' USING ERRCODE='42501'; END IF;
 b:=public.daftra_p09_workspace_r2();
 IF b->>'code' IS DISTINCT FROM 'P090607_INVOICE_WORKSPACE' OR b->'dispatchAllowed' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'P0914_WORKSPACE_HOLD'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(b->'queue') LOOP
  -- Only the original actor may invoke general execution review.
  SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE actor_id=auth.uid() AND status='awaiting_issue' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) AND request_id::text=item->>'requestId' AND anchor_visit_id::text=item->>'visitId' AND snapshot_sha256=encode(sha256(convert_to(snapshot::text,'UTF8')),'hex');
  IF FOUND AND public.current_user_role()='super_admin' THEN item:=item||jsonb_build_object('issueId',q.id,'controlledLive',petatoe_p0913.controlled_issue_allowed(q.actor_id,q.id,(b->>'revision')::bigint)); END IF;
  rows_out:=rows_out||jsonb_build_array(item);
 END LOOP;
 FOR q IN SELECT * FROM public.daftra_invoice_issue_requests WHERE (actor_id=auth.uid() OR public.current_user_role()<>'super_admin') AND status='complete' AND petatoe_p0913.workspace_read_scope_p0932(request_id,visit_ids) ORDER BY created_at DESC,id LIMIT 50 LOOP
  IF q.snapshot_sha256 IS DISTINCT FROM encode(sha256(convert_to(q.snapshot::text,'UTF8')),'hex') THEN CONTINUE; END IF;
  l:=CASE WHEN EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c WHERE c.original_issue=q.id AND c.state='released') THEN petatoe_p0913.correction_historical_plan(q.id) ELSE public.daftra_p09_internal_invoice_plan(q.visit_ids) END;
  IF l->>'reason' IS DISTINCT FROM 'STORED_PLAN_INTEGRITY_PASS' OR l->>'ledgerState' IS DISTINCT FROM 'complete' OR l#>>'{plan,issueRequestId}' IS DISTINCT FROM q.id::text THEN CONTINUE; END IF;
  SELECT i.invoice_number INTO n FROM petatoe_p12.finalization_evidence e JOIN public.sales_invoices i ON i.id=e.local_invoice WHERE e.issue=q.id AND e.operation=(l->>'operationId')::uuid AND e.remote_invoice=(l->>'remoteId')::bigint AND i.installation_request_id=q.request_id AND (i.status='صادرة' OR (i.status='ملغاة' AND l->>'historical'='true')) AND NOT i.is_without_invoice;
  IF NOT FOUND THEN CONTINUE; END IF;
  completed:=completed||jsonb_build_array(jsonb_build_object('issueId',q.id,'requestNumber',q.snapshot->'requestNumber','customerName',q.snapshot->'customerName','executionDate',q.snapshot->'executionDate','visitCount',q.snapshot->'visitCount','net',q.snapshot->'net','gross',q.snapshot->'gross','lines',q.snapshot->'lines','status','complete','executionState',CASE WHEN l->>'historical'='true' THEN 'reversed' ELSE 'complete' END,'verifiedNumber',n,'refundId',l->>'refund'));
 END LOOP;
 RETURN b||jsonb_build_object('code','P0914_INVOICE_WORKSPACE','queue',rows_out,'completed',completed,'dispatchAllowed',false);
END $function$;
DO $verify$ DECLARE n text; denied boolean; BEGIN
 IF has_function_privilege('anon','petatoe_p0913.workspace_read_scope_p0932(uuid,uuid[])','EXECUTE') OR has_function_privilege('authenticated','petatoe_p0913.workspace_read_scope_p0932(uuid,uuid[])','EXECUTE') OR has_function_privilege('service_role','petatoe_p0913.workspace_read_scope_p0932(uuid,uuid[])','EXECUTE') THEN RAISE EXCEPTION 'P0932_HELPER_ACL'; END IF;
 FOREACH n IN ARRAY ARRAY['daftra_p09_invoice_workspace','daftra_p09_workspace_r2','daftra_p0914_workspace'] LOOP
  IF has_function_privilege('anon','public.'||n||'()','EXECUTE') OR NOT has_function_privilege('authenticated','public.'||n||'()','EXECUTE') THEN RAISE EXCEPTION 'P0932_RPC_ACL'; END IF;
  IF auth.uid() IS NULL THEN denied:=false; BEGIN EXECUTE format('select public.%I()',n); EXCEPTION WHEN insufficient_privilege THEN denied:=true; END; IF NOT denied THEN RAISE EXCEPTION 'P0932_UNAUTHENTICATED_NOT_DENIED'; END IF; END IF;
 END LOOP;
END $verify$;
