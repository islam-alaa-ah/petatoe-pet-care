-- Reconciliation-only approval inbox. No access from browser, staff or API roles.
create table petatoe_p0913.external_document_review(
 document jsonb not null, revision bigint not null, generation bigint not null,
 previous_observation timestamptz not null, reviewed_at timestamptz not null default clock_timestamp(),
 valid_until timestamptz not null, consumed_at timestamptz, original_gross numeric not null,
 document_gross numeric not null check(document_gross>0 and document_gross<=original_gross),
 review_source text not null check(review_source in ('owner_verified','independent_readback')),
 primary key(previous_observation,document),
 check(valid_until>reviewed_at and valid_until<=reviewed_at+interval '30 minutes')
);
alter table petatoe_p0913.external_document_review enable row level security;
revoke all on petatoe_p0913.external_document_review from public,anon,authenticated,service_role;
create function petatoe_p0913.matches_external_review(r jsonb,approved jsonb,rev bigint,expected_rev bigint,gen bigint,expected_gen bigint,deadline timestamptz,managed boolean)
returns boolean language sql volatile set search_path='' as $$
 select coalesce(r=approved and rev=expected_rev and gen=expected_gen and deadline>clock_timestamp()
   and not managed and jsonb_array_length(r)=9 and r->>3='1' and r->>4 in ('5','6')
   and r->>5='0' and r->6='null'::jsonb and r->7='null'::jsonb and r->>8 ~ '^[1-9][0-9]{0,14}$'
   and r->>0<>r->>8,false)
$$;
create function petatoe_p0913.reviewed_external_document(r jsonb,rev bigint,gen bigint,prior timestamptz)
returns boolean language sql volatile set search_path='' as $$
 select exists(select from petatoe_p0913.external_document_review a
 join public.daftra_read_documents d on d.external_id::text=r->>8 and d.document_type='0' and d.gross=a.original_gross and d.currency='SAR'
 where a.previous_observation=prior and a.consumed_at is null and a.document=r
 and petatoe_p0913.matches_external_review(r,a.document,rev,a.revision,gen,a.generation,a.valid_until,
   exists(select from public.daftra_p0906_operation_ledger l where l.remote_id::text=r->>8)
   or exists(select from petatoe_p12.finalization_evidence e where e.remote_invoice::text=r->>8)
   or exists(select from petatoe_p0913.correction_cycles c where c.original_remote::text=r->>8)))
$$;
revoke all on function petatoe_p0913.matches_external_review(jsonb,jsonb,bigint,bigint,bigint,bigint,timestamptz,boolean),petatoe_p0913.reviewed_external_document(jsonb,bigint,bigint,timestamptz) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.daftra_p0926_evidence(p_nonce uuid, p_action text, p_payload jsonb DEFAULT NULL::jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j petatoe_p0913.evidence_job%rowtype; b petatoe_p0913.linked_audit_baseline%rowtype;
 stores_in jsonb:=p_payload->'stores'; obs timestamptz; res jsonb; stock_matches boolean;
begin
 select * into strict j from petatoe_p0913.evidence_job where singleton for update;
 if not j.enabled or p_nonce is null or j.nonce is distinct from p_nonce or j.sent_at<clock_timestamp()-interval '110 seconds' then return 'DENIED';end if;
 if p_action='claim' and j.result='queued' then
  update petatoe_p0913.evidence_job set result='reading' where singleton;return 'claimed';
 end if;
 if j.result<>'reading' then return 'DENIED';end if;
 if p_action in ('CONFIG_HOLD','READ_HOLD','BASELINE_HOLD') then
  update petatoe_p0913.evidence_job set nonce=null,result=p_action where singleton;return p_action;
 end if;
 if p_payload->>'source' is distinct from 'integration_readback' or p_action is distinct from 'save' then return 'DENIED';end if;
 obs:=j.sent_at;
 select * into strict b from petatoe_p0913.linked_audit_baseline where branch_id=1 and staff_id=3 and role_id=4;
 if b.username_sha256 is distinct from (p_payload->>'identity') or b.settings_revision is distinct from j.revision
 or b.permissions is distinct from (p_payload->'permissions') and
 ((b.permissions @> (p_payload->'permissions') and b.permissions <@ (p_payload->'permissions')) is not true)
 or jsonb_typeof(p_payload->'credits') IS DISTINCT FROM 'array'
 or jsonb_typeof(p_payload->'refunds') IS DISTINCT FROM 'array'
 then return 'BASELINE_HOLD';end if;
 IF EXISTS(SELECT previous.row_data FROM jsonb_array_elements(b.refunds) previous(row_data)
   EXCEPT SELECT incoming.row_data FROM jsonb_array_elements(p_payload->'refunds') incoming(row_data))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 IF EXISTS(SELECT value FROM jsonb_array_elements(b.credits)
   EXCEPT SELECT value FROM jsonb_array_elements(p_payload->'credits'))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 -- New credits require an independent approval. No missing or changed prior rows.
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'credits') i(row_data)
   WHERE NOT EXISTS(SELECT FROM jsonb_array_elements(b.credits) p WHERE p=i.row_data)
   AND NOT petatoe_p0913.reviewed_external_document(i.row_data,j.revision,j.generation,b.observed_at))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 -- An added refund must match a locally verified, released correction and the original customer,
 -- or independently reviewed evidence for an external, unmanaged invoice.
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_payload->'refunds') incoming(row_data)
   WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(b.refunds) previous(row_data) WHERE previous.row_data=incoming.row_data)
   AND NOT petatoe_p0913.reviewed_external_document(incoming.row_data,j.revision,j.generation,b.observed_at)
   AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles c
     JOIN public.daftra_p0906_operation_ledger l ON l.id=c.original_operation AND l.state='complete'
     WHERE c.state='released' AND c.remote_refund::text=incoming.row_data->>0
       AND l.plan#>>'{intent,clientId}'=incoming.row_data->>1
       AND incoming.row_data->>5='0' AND incoming.row_data->>8=c.original_remote::text))
 THEN RETURN 'BASELINE_HOLD'; END IF;
 SELECT EXISTS(SELECT 1 FROM (SELECT * FROM petatoe_p0913.expanded_stock_admin_baseline
   ORDER BY observed_at DESC LIMIT 1) s WHERE s.stores=stores_in AND s.username_sha256=b.username_sha256 AND s.observed_at<obs)
 INTO stock_matches;
 res:=petatoe_p0913.refresh_admin_evidence(j.revision,j.generation,obs,b.username_sha256,p_payload->'permissions',p_payload->'refunds',p_payload->'credits');
 if res->>'status' is distinct from 'VERIFIED' then raise exception 'verification failed';end if;
 IF stock_matches THEN
 insert into petatoe_p0913.expanded_stock_admin_baseline(settings_revision,observed_at,expires_at,username_sha256,evidence_sha256,stores,source)
 values(j.revision,obs,obs+interval '15 minutes',b.username_sha256,
 encode(sha256(convert_to(jsonb_build_object('revision',j.revision,'identity',b.username_sha256,'stores',stores_in,'observedAt',obs)::text,'UTF8')),'hex'),stores_in,'integration_readback');
 if petatoe_p0913.service_only_stock_expiry(j.revision) is distinct from obs+interval '15 minutes' then raise exception 'stock verification failed';end if;
 END IF;
 update petatoe_p0913.linked_audit_refresh_log set source='integration_readback' where observed_at=obs and issue_id=b.issue_id;
 if not found then raise exception 'missing log';end if;
 -- Prioritize the existing next-day renewal, then reconstruct a same-day unsent scope.
 IF petatoe_p0913.renew_unsent_invoice_day(j.revision,obs) IS NULL THEN PERFORM petatoe_p0913.renew_unsent_invoice_scope(j.revision,obs); END IF;
 update petatoe_p0913.external_document_review set consumed_at=obs
 where consumed_at is null and previous_observation=b.observed_at
 and document in (select value from jsonb_array_elements((p_payload->'refunds')||(p_payload->'credits')));
 update petatoe_p0913.evidence_job set nonce=null,result='VERIFIED',verified_at=obs where singleton;
 return 'VERIFIED';
end $function$
;
