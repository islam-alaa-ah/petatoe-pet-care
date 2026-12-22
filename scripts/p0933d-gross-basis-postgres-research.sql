-- RESEARCH ONLY. Run in an isolated transaction; never a production migration.
BEGIN;
CREATE FUNCTION pg_temp.p0933_gross_basis_candidate(p_lines jsonb,p_discount bigint DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $body$
DECLARE l jsonb; unit_cents bigint; qty bigint; line_gross bigint; total_gross bigint:=0; final_gross bigint; final_net bigint; cumulative bigint:=0; prev_gross bigint:=0; prev_net bigint:=0; next_gross bigint; next_net bigint; amounts bigint[]:=ARRAY[]::bigint[]; allocations jsonb:='[]'::jsonb;
BEGIN
 IF p_lines IS NULL OR jsonb_typeof(p_lines)<>'array' OR p_discount IS NULL OR p_discount<0 THEN RAISE EXCEPTION 'INVALID_INPUT'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'INVALID_INPUT'; END IF;
 FOR l IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
   IF jsonb_typeof(l)<>'object' OR jsonb_typeof(l->'grossUnitCents') IS DISTINCT FROM 'number' OR jsonb_typeof(l->'quantity') IS DISTINCT FROM 'number' OR (l->>'grossUnitCents') !~ '^[0-9]{1,10}$' OR (l->>'quantity') !~ '^[0-9]{1,6}$' THEN RAISE EXCEPTION 'INVALID_LINE'; END IF;
   unit_cents:=(l->>'grossUnitCents')::bigint;qty:=(l->>'quantity')::bigint;
   IF unit_cents>1000000000 OR qty NOT BETWEEN 1 AND 999999 THEN RAISE EXCEPTION 'INVALID_LINE';END IF;
   line_gross:=unit_cents*qty;amounts:=array_append(amounts,line_gross);total_gross:=total_gross+line_gross;
 END LOOP;
 IF p_discount>total_gross THEN RAISE EXCEPTION 'DISCOUNT_EXCEEDS_GROSS';END IF;
 final_gross:=total_gross-p_discount;
 final_net:=round(final_gross::numeric*100/115)::bigint;
 FOREACH line_gross IN ARRAY amounts LOOP
   cumulative:=cumulative+line_gross;
   next_gross:=CASE WHEN total_gross=0 THEN 0 ELSE round(final_gross::numeric*cumulative/total_gross)::bigint END;
   next_net:=round(next_gross::numeric*100/115)::bigint;
   allocations:=allocations||jsonb_build_array(jsonb_build_object('gross',next_gross-prev_gross,'net',next_net-prev_net,'vat',(next_gross-prev_gross)-(next_net-prev_net)));
   prev_gross:=next_gross;prev_net:=next_net;
 END LOOP;
 RETURN jsonb_build_object('basis','GROSS_2DP_CANDIDATE','gross',total_gross,'discount',p_discount,'final',final_gross,'net',final_net,'vat',final_gross-final_net,'allocations',allocations);
END $body$;
DO $test$ DECLARE i int; x jsonb; n int:=0; BEGIN
 FOR i IN 0..10000 LOOP
  x:=pg_temp.p0933_gross_basis_candidate(jsonb_build_array(jsonb_build_object('grossUnitCents',i,'quantity',1)),0);
  IF (x->>'final')::bigint<>i OR (x->>'net')::bigint+(x->>'vat')::bigint<>i OR (x#>>'{allocations,0,net}')::bigint+(x#>>'{allocations,0,vat}')::bigint<>i THEN RAISE EXCEPTION 'FAIL_SINGLE %',i; END IF;
  n:=n+1;
 END LOOP;
 FOR i IN 0..1000 LOOP
  x:=pg_temp.p0933_gross_basis_candidate('[{"grossUnitCents":3500,"quantity":3},{"grossUnitCents":20200,"quantity":1}]',i);
  IF (x->>'final')::bigint<>30700-i OR (SELECT sum((a->>'net')::bigint) FROM jsonb_array_elements(x->'allocations') a)<>(x->>'net')::bigint OR (SELECT sum((a->>'vat')::bigint) FROM jsonb_array_elements(x->'allocations') a)<>(x->>'vat')::bigint OR (SELECT sum((a->>'gross')::bigint) FROM jsonb_array_elements(x->'allocations') a)<>(x->>'final')::bigint THEN RAISE EXCEPTION 'FAIL_DISCOUNT %',i;END IF;
  n:=n+1;
 END LOOP;
 IF n<>11002 THEN RAISE EXCEPTION 'FAIL_COUNT'; END IF;
END $test$;
SELECT 11002 cases,pg_temp.p0933_gross_basis_candidate('[{"grossUnitCents":3500,"quantity":1}]') price35,pg_temp.p0933_gross_basis_candidate('[{"grossUnitCents":1000,"quantity":1}]') price10,pg_temp.p0933_gross_basis_candidate('[{"grossUnitCents":3500,"quantity":3},{"grossUnitCents":20200,"quantity":1}]') example307;
ROLLBACK;
