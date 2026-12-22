DO $guard$ BEGIN IF md5(pg_get_functiondef('petatoe_p0913.native_gross_amounts_p0933d(jsonb,text)'::regprocedure)) IS DISTINCT FROM '4ac70862d53be4bc069e1283057b35eb' THEN RAISE EXCEPTION 'GROSS_NATIVE_BASELINE_CHANGED'; END IF; END $guard$;
-- Private pure calculator; no operational callers or writes.
CREATE OR REPLACE FUNCTION petatoe_p0913.native_gross_amounts_p0933d(p_lines jsonb,p_discount text DEFAULT '0.00')
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path='' AS $fn$
DECLARE item jsonb; u numeric; q bigint; g numeric:=0; d numeric; f numeric; b numeric; n numeric; l numeric; seen text[]:=ARRAY[]::text[]; result_lines jsonb:='[]'::jsonb; raw jsonb;
BEGIN
 IF p_lines IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR p_discount IS NULL OR p_discount !~ '^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$' THEN RAISE EXCEPTION 'GROSS_NATIVE_INPUT'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'GROSS_NATIVE_LINES'; END IF;
 d:=p_discount::numeric*100;
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR jsonb_typeof(item->'productId') IS DISTINCT FROM 'string' OR (item->>'productId') !~ '^[1-9][0-9]{0,14}$' OR jsonb_typeof(item->'quantity') IS DISTINCT FROM 'number' OR (item->>'quantity') !~ '^[1-9][0-9]{0,5}$' OR jsonb_typeof(item->'grossUnit') IS DISTINCT FROM 'string' OR (item->>'grossUnit') !~ '^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$' THEN RAISE EXCEPTION 'GROSS_NATIVE_LINE'; END IF;
  IF (item->>'productId')=ANY(seen) THEN RAISE EXCEPTION 'GROSS_NATIVE_DUPLICATE'; END IF;
  seen:=array_append(seen,item->>'productId');u:=(item->>'grossUnit')::numeric*100;q:=(item->>'quantity')::bigint;
  IF u>1000000000 THEN RAISE EXCEPTION 'GROSS_NATIVE_LIMIT';END IF;
  g:=g+u*q;
 END LOOP;
 IF g>99999999999999 OR d>g THEN RAISE EXCEPTION 'GROSS_NATIVE_TOTAL';END IF;
 f:=g-d;b:=case when g=0 then 1 else g end;n:=div(f*100+57,115);
 FOR item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  u:=(item->>'grossUnit')::numeric*100;q:=(item->>'quantity')::bigint;l:=u*q;
  raw:=jsonb_build_object(
    'grossBeforeDiscount',jsonb_build_object('numerator',trunc(l)::text,'denominator','100'),
    'discount',jsonb_build_object('numerator',trunc(l*d)::text,'denominator',trunc(b*100)::text),
    'gross',jsonb_build_object('numerator',trunc(l*f)::text,'denominator',trunc(b*100)::text),
    'net',jsonb_build_object('numerator',trunc(l*f)::text,'denominator',trunc(b*115)::text),
    'vat',jsonb_build_object('numerator',trunc(l*f*15)::text,'denominator',trunc(b*11500)::text));
  result_lines:=result_lines||jsonb_build_array(jsonb_build_object('productId',item->>'productId','quantity',q,'grossUnit',(u/100)::numeric(14,2)::text,'raw',raw));
 END LOOP;
 RETURN jsonb_build_object('basis','GROSS_NATIVE_2DP_V1','taxRate','15.00','taxIncluded',true,'dispatchAllowed',false,'financialApproved',false,
 'grossBeforeDiscount',(g/100)::numeric(14,2)::text,'discount',(d/100)::numeric(14,2)::text,'gross',(f/100)::numeric(14,2)::text,'net',(n/100)::numeric(14,2)::text,'vat',((f-n)/100)::numeric(14,2)::text,
 'raw',jsonb_build_object('netBeforeDiscount',jsonb_build_object('numerator',trunc(g)::text,'denominator','115'),'daftraHeaderSubtotal',jsonb_build_object('numerator',trunc(f*100+d*115)::text,'denominator','11500'),'net',jsonb_build_object('numerator',trunc(f)::text,'denominator','115'),'vat',jsonb_build_object('numerator',trunc(f*15)::text,'denominator','11500')),
 'lines',result_lines);
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.native_gross_amounts_p0933d(jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
