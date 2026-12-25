-- BI04B4: owner-attested monthly XLS imports are isolated from billing and payment evidence.
CREATE TABLE public.daftra_bi_expense_imports (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 period_year integer NOT NULL CHECK(period_year BETWEEN 2000 AND 2100),
 period_through date NOT NULL CHECK(extract(year from period_through)=period_year),
 source_sha256 text NOT NULL CHECK(source_sha256 ~ '^[a-f0-9]{64}$'),
 imported_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 imported_by uuid NOT NULL,
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object' AND octet_length(payload::text)<=262144),
 UNIQUE(period_year,imported_at)
);
CREATE INDEX daftra_bi_expense_imports_latest ON public.daftra_bi_expense_imports(period_year,period_through DESC,imported_at DESC,id DESC);
ALTER TABLE public.daftra_bi_expense_imports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.daftra_bi_expense_imports FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.daftra_bi_expense_imports TO authenticated;
CREATE POLICY "expense import admin read" ON public.daftra_bi_expense_imports FOR SELECT TO authenticated USING (
 (select auth.uid()) IS NOT NULL AND EXISTS(SELECT 1 FROM public.user_profiles u WHERE u.id=(select auth.uid()) AND u.is_active AND u.role='super_admin')
 AND (select public.current_data_access_mode())='all' AND (select public.has_screen_permission('daftraExecutive','view')) AND (select public.has_screen_permission('daftraExpenses','view'))
);
CREATE VIEW public.daftra_bi_expense_snapshots_v1 WITH (security_invoker=true) AS
 WITH latest AS (SELECT DISTINCT ON (period_year) * FROM public.daftra_bi_expense_imports ORDER BY period_year,period_through DESC,imported_at DESC,id DESC),
 effective AS (SELECT l.* FROM latest l LEFT JOIN public.daftra_bi_financial_snapshots b USING(period_year)
 WHERE b.period_year IS NULL OR (l.period_through,l.imported_at)>(b.period_through,b.observed_at))
 SELECT b.* FROM public.daftra_bi_financial_snapshots b WHERE NOT EXISTS(SELECT 1 FROM effective e WHERE e.period_year=b.period_year)
 UNION ALL
 SELECT e.period_year,4481171,1,'SAR','DAFTRA_ACCRUAL_XLS_V1',make_date(e.period_year,1,1),e.period_through,e.imported_at,
 jsonb_build_object('total',jsonb_build_object('expenses',(e.payload->'values'->>12)::bigint,'income',null,'profit',null,'payments',null),
 'months',(SELECT jsonb_agg(jsonb_build_object('key',e.period_year::text||'-'||lpad(i::text,2,'0'),'expenses',(e.payload->'values'->>(i-1))::bigint,'income',null,'profit',null,'payments',null) ORDER BY i) FROM generate_series(1,extract(month from e.period_through)::int) i))
 FROM effective e;
REVOKE ALL ON public.daftra_bi_expense_snapshots_v1 FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.daftra_bi_expense_snapshots_v1 TO authenticated;
CREATE VIEW public.daftra_bi_expense_details_v1 WITH (security_invoker=true) AS
 SELECT d.* FROM public.daftra_bi_expense_details d JOIN public.daftra_bi_expense_snapshots_v1 s USING(period_year) WHERE s.source_version='DAFTRA_ACCRUAL_PAYMENTS_V1'
 UNION ALL
 SELECT i.period_year,i.period_through,i.source_sha256,i.imported_at,i.payload
 FROM public.daftra_bi_expense_imports i JOIN public.daftra_bi_expense_snapshots_v1 s ON s.period_year=i.period_year AND s.observed_at=i.imported_at AND s.source_version='DAFTRA_ACCRUAL_XLS_V1';
REVOKE ALL ON public.daftra_bi_expense_details_v1 FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.daftra_bi_expense_details_v1 TO authenticated;
CREATE FUNCTION petatoe_bi_private.expense_values_bi04b4(v jsonb,last_month integer) RETURNS bigint[]
 LANGUAGE plpgsql IMMUTABLE SET search_path TO pg_catalog,pg_temp AS $f$
 DECLARE a bigint[];x jsonb;total bigint;
 BEGIN
 IF jsonb_typeof(v) IS DISTINCT FROM 'array' OR jsonb_array_length(v)<>13 THEN RAISE EXCEPTION 'BI_IMPORT_VALUES' USING ERRCODE='22023'; END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(v) LOOP
 IF jsonb_typeof(x) IS DISTINCT FROM 'number' OR x::text !~ '^-?[0-9]{1,14}$' THEN RAISE EXCEPTION 'BI_IMPORT_MONEY' USING ERRCODE='22023'; END IF;
 END LOOP;
 SELECT array_agg(value::text::bigint ORDER BY ordinality) INTO a FROM jsonb_array_elements(v) WITH ORDINALITY;
 IF EXISTS(SELECT 1 FROM generate_series(last_month+1,12) i WHERE a[i]<>0) THEN RAISE EXCEPTION 'BI_IMPORT_COVERAGE' USING ERRCODE='22023'; END IF;
 SELECT sum(a[i]) INTO total FROM generate_series(1,12) i;
 IF abs(total-a[13])>last_month THEN RAISE EXCEPTION 'BI_IMPORT_ROUNDING' USING ERRCODE='22023'; END IF;
 RETURN a;
 END $f$;
REVOKE ALL ON FUNCTION petatoe_bi_private.expense_values_bi04b4(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_bi_private.expense_validate_bi04b4(p jsonb,last_month integer) RETURNS void
 LANGUAGE plpgsql IMMUTABLE SET search_path TO pg_catalog,pg_temp AS $f$
 DECLARE v bigint[];g jsonb;ac jsonb;gv bigint[];av bigint[];gs bigint[]:=array_fill(0::bigint,ARRAY[13]);asum bigint[];gn text[]:='{}';an text[];gk text[]:='{}';ak text[];n int:=0;ng int;na int;i int;name text;k text;
 BEGIN
 IF p IS NULL OR octet_length(p::text)>262144 OR jsonb_typeof(p) IS DISTINCT FROM 'object' OR p->'version' IS DISTINCT FROM '1'::jsonb OR p->>'source' IS DISTINCT FROM 'DAFTRA_ACCRUAL_XLS_V1' OR jsonb_typeof(p->'groups') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'BI_IMPORT_PAYLOAD' USING ERRCODE='22023'; END IF;
 v:=petatoe_bi_private.expense_values_bi04b4(p->'values',last_month);ng:=jsonb_array_length(p->'groups');
 IF ng NOT BETWEEN 1 AND 32 THEN RAISE EXCEPTION 'BI_IMPORT_GROUPS' USING ERRCODE='22023'; END IF;
 FOR g IN SELECT value FROM jsonb_array_elements(p->'groups') LOOP
 name:=g->>'name';k:=g->>'key';
 IF jsonb_typeof(g->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(g->'key') IS DISTINCT FROM 'string' OR name<>btrim(name) OR k<>btrim(k) OR length(name) NOT BETWEEN 1 AND 250 OR length(k) NOT BETWEEN 1 AND 250 OR name=ANY(gn) OR k=ANY(gk) OR jsonb_typeof(g->'accounts') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'BI_IMPORT_GROUP' USING ERRCODE='22023'; END IF;
 gn:=array_append(gn,name);gk:=array_append(gk,k);gv:=petatoe_bi_private.expense_values_bi04b4(g->'values',last_month);na:=jsonb_array_length(g->'accounts');n:=n+na;
 IF na NOT BETWEEN 1 AND 200 OR n>500 THEN RAISE EXCEPTION 'BI_IMPORT_ACCOUNTS' USING ERRCODE='22023'; END IF;
 asum:=array_fill(0::bigint,ARRAY[13]);an:='{}';ak:='{}';
 FOR ac IN SELECT value FROM jsonb_array_elements(g->'accounts') LOOP
 name:=ac->>'name';k:=ac->>'key';
 IF jsonb_typeof(ac->'name') IS DISTINCT FROM 'string' OR jsonb_typeof(ac->'key') IS DISTINCT FROM 'string' OR name<>btrim(name) OR k<>btrim(k) OR length(name) NOT BETWEEN 1 AND 250 OR length(k) NOT BETWEEN 1 AND 250 OR name=ANY(an) OR k=ANY(ak) THEN RAISE EXCEPTION 'BI_IMPORT_ACCOUNT' USING ERRCODE='22023'; END IF;
 an:=array_append(an,name);ak:=array_append(ak,k);av:=petatoe_bi_private.expense_values_bi04b4(ac->'values',last_month);
 FOR i IN 1..13 LOOP asum[i]:=asum[i]+av[i];END LOOP;
 END LOOP;
 FOR i IN 1..13 LOOP IF abs(asum[i]-gv[i])>na THEN RAISE EXCEPTION 'BI_IMPORT_ACCOUNT_TOTAL' USING ERRCODE='22023'; END IF;gs[i]:=gs[i]+gv[i]; END LOOP;
 END LOOP;
 FOR i IN 1..13 LOOP IF abs(gs[i]-v[i])>ng THEN RAISE EXCEPTION 'BI_IMPORT_GROUP_TOTAL' USING ERRCODE='22023'; END IF;END LOOP;
 END $f$;
REVOKE ALL ON FUNCTION petatoe_bi_private.expense_validate_bi04b4(jsonb,integer) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_bi_private.expense_canonical_bi04b4(p jsonb) RETURNS jsonb
 LANGUAGE sql IMMUTABLE SET search_path TO pg_catalog,pg_temp AS $f$
 SELECT jsonb_build_object('values',p->'values','groups',(SELECT jsonb_object_agg(g->>'name',jsonb_build_object('values',g->'values','accounts',(SELECT jsonb_object_agg(a->>'name',a->'values') FROM jsonb_array_elements(g->'accounts') a))) FROM jsonb_array_elements(p->'groups') g))
 $f$;
REVOKE ALL ON FUNCTION petatoe_bi_private.expense_canonical_bi04b4(jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_bi_private.save_expense_import_bi04b4(p_year integer,p_through date,p_sha text,p_payload jsonb,p_expected_at timestamptz,p_attested boolean) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,pg_temp AS $f$
 DECLARE old record;old_detail record;fresh timestamptz;newid uuid;actor uuid:=auth.uid();
 BEGIN
 IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=actor AND is_active AND role='super_admin') OR public.current_data_access_mode() IS DISTINCT FROM 'all' OR public.has_screen_permission('daftraExecutive','view') IS DISTINCT FROM true OR public.has_screen_permission('daftraExpenses','view') IS DISTINCT FROM true OR public.has_screen_permission('daftraExpenses','edit') IS DISTINCT FROM true THEN RAISE EXCEPTION 'BI_IMPORT_DENIED' USING ERRCODE='42501'; END IF;
 IF p_attested IS DISTINCT FROM true OR p_year IS NULL OR p_year NOT BETWEEN 2000 AND 2100 OR p_through IS NULL OR extract(year from p_through)<>p_year OR p_through>(clock_timestamp() AT TIME ZONE 'Asia/Riyadh')::date OR p_sha IS NULL OR p_sha !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'BI_IMPORT_ATTESTATION' USING ERRCODE='22023'; END IF;
 PERFORM petatoe_bi_private.expense_validate_bi04b4(p_payload,extract(month from p_through)::int);
 PERFORM pg_advisory_xact_lock(4481171,p_year);
 PERFORM 1 FROM public.daftra_bi_financial_snapshots WHERE period_year=p_year FOR SHARE;
 SELECT * INTO old FROM public.daftra_bi_expense_snapshots_v1 WHERE period_year=p_year;
 IF old.observed_at IS DISTINCT FROM p_expected_at THEN RAISE EXCEPTION 'BI_IMPORT_CONFLICT' USING ERRCODE='40001'; END IF;
 IF old.period_through IS NOT NULL AND p_through<old.period_through THEN RAISE EXCEPTION 'BI_IMPORT_OLDER_COVERAGE' USING ERRCODE='22023'; END IF;
 SELECT * INTO old_detail FROM public.daftra_bi_expense_details_v1 WHERE period_year=p_year;
 IF old_detail.matched_through=old.period_through AND old.period_through=p_through AND petatoe_bi_private.expense_canonical_bi04b4(old_detail.payload)=petatoe_bi_private.expense_canonical_bi04b4(p_payload)
 AND (old.payload->'total'->>'expenses')::bigint=(p_payload->'values'->>12)::bigint
 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(old.payload->'months') WITH ORDINALITY m WHERE (m.value->>'expenses')::bigint<>(p_payload->'values'->>(m.ordinality::int-1))::bigint)
 THEN RETURN jsonb_build_object('status','unchanged','observed_at',old.observed_at);END IF;
 IF EXISTS(SELECT 1 FROM public.daftra_bi_expense_imports WHERE period_year=p_year AND source_sha256=p_sha)
 OR (old_detail.source_sha256=p_sha AND old_detail.matched_through IS DISTINCT FROM p_through) THEN RAISE EXCEPTION 'BI_IMPORT_REUSED_FILE' USING ERRCODE='22023'; END IF;
 INSERT INTO public.daftra_bi_expense_imports(period_year,period_through,source_sha256,imported_by,payload) VALUES(p_year,p_through,p_sha,actor,p_payload) RETURNING id,imported_at INTO newid,fresh;
 RETURN jsonb_build_object('status','imported','id',newid,'observed_at',fresh);
 END $f$;
REVOKE ALL ON FUNCTION petatoe_bi_private.save_expense_import_bi04b4(integer,date,text,jsonb,timestamptz,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION petatoe_bi_private.save_expense_import_bi04b4(integer,date,text,jsonb,timestamptz,boolean) TO authenticated;
CREATE FUNCTION public.daftra_bi_save_expense_import_v1(p_year integer,p_through date,p_sha text,p_payload jsonb,p_expected_at timestamptz,p_attested boolean) RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path TO pg_catalog,pg_temp AS $f$
 SELECT petatoe_bi_private.save_expense_import_bi04b4(p_year,p_through,p_sha,p_payload,p_expected_at,p_attested)
 $f$;
REVOKE ALL ON FUNCTION public.daftra_bi_save_expense_import_v1(integer,date,text,jsonb,timestamptz,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_bi_save_expense_import_v1(integer,date,text,jsonb,timestamptz,boolean) TO authenticated;
COMMENT ON TABLE public.daftra_bi_expense_imports IS 'Append-only manual owner-attested Daftra monthly expense exports. Hash from browser; raw workbook not uploaded. Does not alter original financial/payment snapshots or ledgers.';
