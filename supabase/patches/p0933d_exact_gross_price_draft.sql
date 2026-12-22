-- Preserve the entered gross price before the invoice pricing contract is approved.
CREATE TABLE petatoe_p0913.exact_gross_price_drafts (
  request_id uuid NOT NULL REFERENCES public.installation_requests(id) ON DELETE CASCADE,
  visit_id uuid NOT NULL REFERENCES public.installation_execution_visits(id) ON DELETE CASCADE,
  revision bigint NOT NULL CHECK (revision BETWEEN 1 AND 9007199254740991),
  input_token text NOT NULL,
  prices jsonb NOT NULL,
  saved_by uuid NOT NULL,
  saved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (request_id, visit_id)
);
ALTER TABLE petatoe_p0913.exact_gross_price_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE petatoe_p0913.exact_gross_price_drafts FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.daftra_p0933d_exact_price_draft(
  p_request uuid, p_visit uuid, p_prices jsonb DEFAULT NULL,
  p_expected_revision bigint DEFAULT NULL, p_input_token text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $fn$
DECLARE
  actor uuid := auth.uid();
  current_inputs jsonb;
  token text;
  saved petatoe_p0913.exact_gross_price_drafts%ROWTYPE;
  services_count integer;
  gross numeric;
  v_status text;
BEGIN
  IF NOT coalesce(petatoe_p0913.invoice_visit_p0932c(actor, p_request, p_visit), false) THEN
    RAISE EXCEPTION 'P0933D_PRICE_DRAFT_DENIED' USING ERRCODE = '42501';
  END IF;

  IF p_prices IS NOT NULL THEN
    IF NOT pg_try_advisory_xact_lock(hashtextextended('p090607b:request:' || p_request::text, 0)) THEN
      RAISE EXCEPTION 'P0933D_PRICE_DRAFT_BUSY';
    END IF;
    PERFORM 1 FROM public.installation_requests WHERE id = p_request FOR UPDATE;
  END IF;

  SELECT status INTO v_status FROM public.installation_execution_visits
    WHERE id = p_visit AND installation_request_id = p_request;
  IF v_status IS DISTINCT FROM 'بانتظار التأكيد'
      OR EXISTS (SELECT 1 FROM public.daftra_invoice_issue_requests q
        WHERE q.request_id = p_request AND p_visit = ANY(q.visit_ids) AND q.status = 'awaiting_issue') THEN
    RETURN jsonb_build_object('status','unavailable','dispatchAllowed',false);
  END IF;

  SELECT jsonb_agg(jsonb_build_array(s.id, s.service_type_id, s.quantity, s.unit_price) ORDER BY s.id),
    count(*) INTO current_inputs, services_count
    FROM public.installation_request_services s WHERE s.installation_request_id = p_request;
  IF services_count NOT BETWEEN 1 AND 200 THEN
    RETURN jsonb_build_object('status','unavailable','dispatchAllowed',false);
  END IF;
  token := encode(sha256(convert_to(current_inputs::text, 'UTF8')), 'hex');
  SELECT * INTO saved FROM petatoe_p0913.exact_gross_price_drafts
    WHERE request_id = p_request AND visit_id = p_visit;

  IF p_prices IS NOT NULL THEN
    IF p_input_token IS DISTINCT FROM token OR p_expected_revision IS DISTINCT FROM coalesce(saved.revision, 0) THEN
      RAISE EXCEPTION 'P0933D_PRICE_DRAFT_CONFLICT';
    END IF;
    IF jsonb_typeof(p_prices) IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'P0933D_PRICE_DRAFT_LINES';
    END IF;
    IF jsonb_array_length(p_prices) <> services_count OR EXISTS (
      SELECT 1 FROM jsonb_array_elements(p_prices) AS v(row)
      WHERE jsonb_typeof(v.row) IS DISTINCT FROM 'object'
        OR NOT (v.row ?& ARRAY['serviceId','grossUnit'])
        OR (v.row - 'serviceId' - 'grossUnit') <> '{}'::jsonb
        OR jsonb_typeof(v.row->'serviceId') IS DISTINCT FROM 'string'
        OR jsonb_typeof(v.row->'grossUnit') IS DISTINCT FROM 'string'
        OR coalesce(v.row->>'grossUnit','') !~ '^[0-9]{1,8}(\.[0-9]{1,4})?$'
    ) THEN
      RAISE EXCEPTION 'P0933D_PRICE_DRAFT_LINES';
    END IF;
    IF (SELECT count(DISTINCT v.row->>'serviceId') FROM jsonb_array_elements(p_prices) AS v(row)) <> services_count
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_prices) AS v(row) WHERE NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(current_inputs) AS i(row)
          WHERE i.row->>0 = v.row->>'serviceId'
        )) THEN
      RAISE EXCEPTION 'P0933D_PRICE_DRAFT_SCOPE';
    END IF;
    SELECT round(sum((v.row->>'grossUnit')::numeric * (i.row->>2)::numeric), 2) INTO STRICT gross
      FROM jsonb_array_elements(p_prices) AS v(row)
      JOIN jsonb_array_elements(current_inputs) AS i(row) ON i.row->>0 = v.row->>'serviceId';
    IF gross IS NULL OR gross >= 1000000000000 THEN RAISE EXCEPTION 'P0933D_PRICE_DRAFT_TOTAL'; END IF;
    INSERT INTO petatoe_p0913.exact_gross_price_drafts (request_id, visit_id, revision, input_token, prices, saved_by)
      VALUES (p_request, p_visit, coalesce(saved.revision, 0) + 1, token, p_prices, actor)
      ON CONFLICT (request_id, visit_id) DO UPDATE SET revision = excluded.revision,
        input_token = excluded.input_token, prices = excluded.prices,
        saved_by = excluded.saved_by, saved_at = clock_timestamp()
      RETURNING * INTO STRICT saved;
  END IF;

  RETURN jsonb_build_object('status', 'ready', 'dispatchAllowed', false, 'inputToken', token,
    'revision', coalesce(saved.revision, 0),
    'prices', CASE WHEN saved.input_token = token THEN saved.prices ELSE NULL END);
END
$fn$;
REVOKE ALL ON FUNCTION public.daftra_p0933d_exact_price_draft(uuid,uuid,jsonb,bigint,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0933d_exact_price_draft(uuid,uuid,jsonb,bigint,text) TO authenticated;
