-- PETATOE | APPT-TIMEOUT-FIX-01-PERFORMANCE | Bounded SQL role-context comparison
-- Run WHOLE file once in Supabase SQL Editor as postgres.
-- Four read probes. Each SQL statement has an 8-second cap and 1-second lock cap.
-- This simulates auth context locally in this transaction; it creates no JWT/token.
-- No DDL/DML, GRANT/REVOKE, policy edit, persistent setting, or application write.
-- ROLLBACK restores the original role and local claim/settings values.

BEGIN TRANSACTION READ ONLY;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';

DO $guard$
DECLARE
  v_expected record;
  v_oid oid;
  v_admin uuid;
  v_extra jsonb;
BEGIN
  IF current_user <> 'postgres' OR current_setting('transaction_read_only') <> 'on' THEN
    RAISE EXCEPTION 'Run the whole diagnostic as postgres in its READ ONLY transaction';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles
    WHERE rolname = 'authenticated' AND NOT rolsuper AND NOT rolbypassrls
  ) THEN
    RAISE EXCEPTION 'STOP: authenticated role is missing or bypasses RLS';
  END IF;
  FOR v_expected IN SELECT * FROM (VALUES
      ('public.can_access_installation_assignment(uuid,text)','348183055d76c5f0ebf8492c62426458'),
      ('public.can_access_installation_representative(uuid)','e7538b4ab46b239256e3d3034cc51329'),
      ('public.can_access_installation_request_scope(uuid,uuid)','309fe26177e9d492d4c013285f394dc2'),
      ('public.can_access_installation_team(uuid)','fcf1ffe2bf76ff2112eca6d71b22d06e'),
      ('public.can_access_unassigned_appointment()','f62dd1555467e04afbcb8bc6daff735e'),
      ('public.current_installation_data_access_mode()','9fdbe9c2fdaaf67571e93f3cdc9ee782'),
      ('public.current_user_role()','fa3f54e0a330af55bcab5a8996bcfa06'),
      ('public.get_installation_schedule_global()','6a745939dad8f39cfac2521531d34ffa'),
      ('public.has_screen_permission(text,text)','eeb5e91d7b2dac48cbb67c45243fbd2b'),
      ('public.normalize_installation_technician_name(text)','96ab587cd20517797aca42254afba3c7')
  ) AS expected(identity, definition_md5)
  LOOP
    v_oid := to_regprocedure(v_expected.identity);
    IF v_oid IS NULL OR md5(pg_get_functiondef(v_oid)) <> v_expected.definition_md5 THEN
      RAISE EXCEPTION 'STOP: function changed since FIX-01 baseline: %', v_expected.identity;
    END IF;
  END LOOP;
  IF NOT EXISTS (
    SELECT 1 FROM public.user_profiles u
    JOIN public.installation_data_access_profiles a ON a.user_id = u.id
    WHERE u.id = '422fd5a2-4f9c-483f-8c76-37f87c2f4cca'::uuid
      AND u.role::text = 'sales_manager' AND u.is_active = true AND a.access_mode = 'all'
  ) THEN
    RAISE EXCEPTION 'STOP: Qasim account role/active/scope changed since FIX-01 baseline';
  END IF;
  SELECT u.id INTO v_admin FROM public.user_profiles u
  WHERE u.role::text = 'super_admin' AND u.is_active = true ORDER BY u.id LIMIT 1;
  IF v_admin IS NULL THEN RAISE EXCEPTION 'STOP: no active super_admin comparator'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'identity', p.oid::regprocedure::text,
    'security_definer', p.prosecdef,
    'definition_md5', md5(pg_get_functiondef(p.oid)),
    'definition', pg_get_functiondef(p.oid)
  ) ORDER BY p.proname), '[]'::jsonb)
  INTO v_extra
  FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.prokind = 'f'
    AND p.proname IN ('can_access_representative', 'can_read_customer_identity', 'is_management_user');
  PERFORM set_config('petatoe_timeout_diag.admin_id', v_admin::text, true);
  PERFORM set_config('petatoe_timeout_diag.results', '[]', true);
  PERFORM set_config('petatoe_timeout_diag.metadata', jsonb_build_object(
    'phase', 'APPT-TIMEOUT-FIX-01-PERFORMANCE',
    'checked_at', clock_timestamp(),
    'qasim_user_id', '422fd5a2-4f9c-483f-8c76-37f87c2f4cca',
    'admin_comparator_user_id', v_admin,
    'admin_selection', 'First active super_admin ordered by UUID; role-path comparator, not an asserted browser session.',
    'read_only', current_setting('transaction_read_only'),
    'per_statement_timeout', current_setting('statement_timeout'),
    'per_statement_lock_timeout', current_setting('lock_timeout'),
    'additional_helper_definitions', v_extra
  )::text, true);
END
$guard$;

SET LOCAL ROLE authenticated;

-- Probe 1: super_admin_comparator | EXACT_SCHEDULE_RPC
DO $probe_1$
DECLARE
  v_actor uuid := current_setting('petatoe_timeout_diag.admin_id')::uuid;
  v_started timestamptz;
  v_payload jsonb;
  v_rows integer;
  v_result jsonb;
  v_code text;
  v_message text;
BEGIN
  IF current_user <> 'authenticated' OR current_setting('transaction_read_only') <> 'on' THEN
    RAISE EXCEPTION 'STOP: unexpected role/read-only context';
  END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_actor, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_actor::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF auth.uid() IS DISTINCT FROM v_actor THEN RAISE EXCEPTION 'STOP: auth.uid context mismatch'; END IF;
  v_started := clock_timestamp();
  BEGIN
    SELECT public.get_installation_schedule_global() INTO v_payload;
    v_rows := jsonb_array_length(v_payload);
    v_result := jsonb_build_object('outcome', 'READ_COMPLETED', 'row_count', v_rows);
  EXCEPTION
    WHEN query_canceled OR OTHERS THEN
      GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
      v_result := jsonb_build_object(
        'outcome', CASE WHEN v_code = '57014' THEN 'QUERY_CANCELED' ELSE 'READ_ERROR' END,
        'error_code', v_code,
        'error_message', CASE WHEN v_code IN ('57014','55P03','42501','42P01','42703')
          THEN left(v_message, 300) ELSE 'Read failed; data-bearing error details omitted' END
      );
  END;
  v_result := v_result || jsonb_build_object(
    'probe', 1, 'actor', 'super_admin_comparator', 'query', 'EXACT_SCHEDULE_RPC',
    'database_role', current_user, 'auth_uid_matches', auth.uid() = v_actor,
    'elapsed_ms', round((extract(epoch FROM clock_timestamp() - v_started) * 1000)::numeric, 3)
  );
  -- Store metadata only. Appointment/customer/financial payloads are not returned.
  PERFORM set_config('petatoe_timeout_diag.results',
    (current_setting('petatoe_timeout_diag.results')::jsonb || jsonb_build_array(v_result))::text, true);
END
$probe_1$;

-- Probe 2: qasim | EXACT_SCHEDULE_RPC
DO $probe_2$
DECLARE
  v_actor uuid := '422fd5a2-4f9c-483f-8c76-37f87c2f4cca'::uuid;
  v_started timestamptz;
  v_payload jsonb;
  v_rows integer;
  v_result jsonb;
  v_code text;
  v_message text;
BEGIN
  IF current_user <> 'authenticated' OR current_setting('transaction_read_only') <> 'on' THEN
    RAISE EXCEPTION 'STOP: unexpected role/read-only context';
  END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_actor, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_actor::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF auth.uid() IS DISTINCT FROM v_actor THEN RAISE EXCEPTION 'STOP: auth.uid context mismatch'; END IF;
  v_started := clock_timestamp();
  BEGIN
    SELECT public.get_installation_schedule_global() INTO v_payload;
    v_rows := jsonb_array_length(v_payload);
    v_result := jsonb_build_object('outcome', 'READ_COMPLETED', 'row_count', v_rows);
  EXCEPTION
    WHEN query_canceled OR OTHERS THEN
      GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
      v_result := jsonb_build_object(
        'outcome', CASE WHEN v_code = '57014' THEN 'QUERY_CANCELED' ELSE 'READ_ERROR' END,
        'error_code', v_code,
        'error_message', CASE WHEN v_code IN ('57014','55P03','42501','42P01','42703')
          THEN left(v_message, 300) ELSE 'Read failed; data-bearing error details omitted' END
      );
  END;
  v_result := v_result || jsonb_build_object(
    'probe', 2, 'actor', 'qasim', 'query', 'EXACT_SCHEDULE_RPC',
    'database_role', current_user, 'auth_uid_matches', auth.uid() = v_actor,
    'elapsed_ms', round((extract(epoch FROM clock_timestamp() - v_started) * 1000)::numeric, 3)
  );
  -- Store metadata only. Appointment/customer/financial payloads are not returned.
  PERFORM set_config('petatoe_timeout_diag.results',
    (current_setting('petatoe_timeout_diag.results')::jsonb || jsonb_build_array(v_result))::text, true);
END
$probe_2$;

-- Probe 3: super_admin_comparator | EXECUTION_EMBEDDED_READ_PROXY
DO $probe_3$
DECLARE
  v_actor uuid := current_setting('petatoe_timeout_diag.admin_id')::uuid;
  v_started timestamptz;
  v_payload jsonb;
  v_rows integer;
  v_result jsonb;
  v_code text;
  v_message text;
BEGIN
  IF current_user <> 'authenticated' OR current_setting('transaction_read_only') <> 'on' THEN
    RAISE EXCEPTION 'STOP: unexpected role/read-only context';
  END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_actor, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_actor::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF auth.uid() IS DISTINCT FROM v_actor THEN RAISE EXCEPTION 'STOP: auth.uid context mismatch'; END IF;
  v_started := clock_timestamp();
  BEGIN
    SELECT coalesce(jsonb_agg(item ORDER BY scheduled_date NULLS LAST, scheduled_time NULLS LAST), '[]'::jsonb)
    INTO v_payload
    FROM (
      SELECT r.scheduled_date, r.scheduled_time,
        to_jsonb(r) || jsonb_build_object(
          'customer', CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', c.id, 'customer_name', c.customer_name, 'phone', c.phone, 'location_notes', c.location_notes) END,
          'team', CASE WHEN t.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', t.id, 'name', t.name, 'status', t.status, 'groomer_name', t.groomer_name, 'driver_name', t.driver_name) END,
          'representative', CASE WHEN rep.id IS NULL THEN NULL ELSE jsonb_build_object('id', rep.id, 'full_name', rep.full_name) END,
          'services', coalesce(s.items, '[]'::jsonb),
          'collection', CASE WHEN col.installation_request_id IS NULL THEN NULL ELSE jsonb_build_object(
            'amount_collected', col.amount_collected, 'collection_status', col.collection_status,
            'payment_method', col.payment_method, 'collection_reference', col.collection_reference,
            'collection_notes', col.collection_notes, 'collected_at', col.collected_at) END
        ) AS item
      FROM public.installation_requests r
      LEFT JOIN public.customers c ON c.id = r.customer_id
      LEFT JOIN public.installation_teams t ON t.id = r.installation_team_id
      LEFT JOIN public.sales_representatives rep ON rep.id = r.representative_id
      LEFT JOIN public.installation_request_collection col ON col.installation_request_id = r.id
      LEFT JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
          'id', rs.id, 'service_type_id', rs.service_type_id, 'quantity', rs.quantity,
          'unit_price', rs.unit_price, 'line_total', rs.line_total,
          'service_type', CASE WHEN st.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', st.id, 'name', st.name, 'service_code', st.service_code) END
        ) ORDER BY rs.id) AS items
        FROM public.installation_request_services rs
        LEFT JOIN public.installation_service_types st ON st.id = rs.service_type_id
        WHERE rs.installation_request_id = r.id
      ) s ON true
      WHERE r.installation_team_id IS NOT NULL OR r.assigned_technician_name IS NOT NULL
    ) q;
    v_rows := jsonb_array_length(v_payload);
    v_result := jsonb_build_object('outcome', 'READ_COMPLETED', 'row_count', v_rows);
  EXCEPTION
    WHEN query_canceled OR OTHERS THEN
      GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
      v_result := jsonb_build_object(
        'outcome', CASE WHEN v_code = '57014' THEN 'QUERY_CANCELED' ELSE 'READ_ERROR' END,
        'error_code', v_code,
        'error_message', CASE WHEN v_code IN ('57014','55P03','42501','42P01','42703')
          THEN left(v_message, 300) ELSE 'Read failed; data-bearing error details omitted' END
      );
  END;
  v_result := v_result || jsonb_build_object(
    'probe', 3, 'actor', 'super_admin_comparator', 'query', 'EXECUTION_EMBEDDED_READ_PROXY',
    'database_role', current_user, 'auth_uid_matches', auth.uid() = v_actor,
    'elapsed_ms', round((extract(epoch FROM clock_timestamp() - v_started) * 1000)::numeric, 3)
  );
  -- Store metadata only. Appointment/customer/financial payloads are not returned.
  PERFORM set_config('petatoe_timeout_diag.results',
    (current_setting('petatoe_timeout_diag.results')::jsonb || jsonb_build_array(v_result))::text, true);
END
$probe_3$;

-- Probe 4: qasim | EXECUTION_EMBEDDED_READ_PROXY
DO $probe_4$
DECLARE
  v_actor uuid := '422fd5a2-4f9c-483f-8c76-37f87c2f4cca'::uuid;
  v_started timestamptz;
  v_payload jsonb;
  v_rows integer;
  v_result jsonb;
  v_code text;
  v_message text;
BEGIN
  IF current_user <> 'authenticated' OR current_setting('transaction_read_only') <> 'on' THEN
    RAISE EXCEPTION 'STOP: unexpected role/read-only context';
  END IF;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_actor, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_actor::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  IF auth.uid() IS DISTINCT FROM v_actor THEN RAISE EXCEPTION 'STOP: auth.uid context mismatch'; END IF;
  v_started := clock_timestamp();
  BEGIN
    SELECT coalesce(jsonb_agg(item ORDER BY scheduled_date NULLS LAST, scheduled_time NULLS LAST), '[]'::jsonb)
    INTO v_payload
    FROM (
      SELECT r.scheduled_date, r.scheduled_time,
        to_jsonb(r) || jsonb_build_object(
          'customer', CASE WHEN c.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', c.id, 'customer_name', c.customer_name, 'phone', c.phone, 'location_notes', c.location_notes) END,
          'team', CASE WHEN t.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', t.id, 'name', t.name, 'status', t.status, 'groomer_name', t.groomer_name, 'driver_name', t.driver_name) END,
          'representative', CASE WHEN rep.id IS NULL THEN NULL ELSE jsonb_build_object('id', rep.id, 'full_name', rep.full_name) END,
          'services', coalesce(s.items, '[]'::jsonb),
          'collection', CASE WHEN col.installation_request_id IS NULL THEN NULL ELSE jsonb_build_object(
            'amount_collected', col.amount_collected, 'collection_status', col.collection_status,
            'payment_method', col.payment_method, 'collection_reference', col.collection_reference,
            'collection_notes', col.collection_notes, 'collected_at', col.collected_at) END
        ) AS item
      FROM public.installation_requests r
      LEFT JOIN public.customers c ON c.id = r.customer_id
      LEFT JOIN public.installation_teams t ON t.id = r.installation_team_id
      LEFT JOIN public.sales_representatives rep ON rep.id = r.representative_id
      LEFT JOIN public.installation_request_collection col ON col.installation_request_id = r.id
      LEFT JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
          'id', rs.id, 'service_type_id', rs.service_type_id, 'quantity', rs.quantity,
          'unit_price', rs.unit_price, 'line_total', rs.line_total,
          'service_type', CASE WHEN st.id IS NULL THEN NULL ELSE jsonb_build_object(
            'id', st.id, 'name', st.name, 'service_code', st.service_code) END
        ) ORDER BY rs.id) AS items
        FROM public.installation_request_services rs
        LEFT JOIN public.installation_service_types st ON st.id = rs.service_type_id
        WHERE rs.installation_request_id = r.id
      ) s ON true
      WHERE r.installation_team_id IS NOT NULL OR r.assigned_technician_name IS NOT NULL
    ) q;
    v_rows := jsonb_array_length(v_payload);
    v_result := jsonb_build_object('outcome', 'READ_COMPLETED', 'row_count', v_rows);
  EXCEPTION
    WHEN query_canceled OR OTHERS THEN
      GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
      v_result := jsonb_build_object(
        'outcome', CASE WHEN v_code = '57014' THEN 'QUERY_CANCELED' ELSE 'READ_ERROR' END,
        'error_code', v_code,
        'error_message', CASE WHEN v_code IN ('57014','55P03','42501','42P01','42703')
          THEN left(v_message, 300) ELSE 'Read failed; data-bearing error details omitted' END
      );
  END;
  v_result := v_result || jsonb_build_object(
    'probe', 4, 'actor', 'qasim', 'query', 'EXECUTION_EMBEDDED_READ_PROXY',
    'database_role', current_user, 'auth_uid_matches', auth.uid() = v_actor,
    'elapsed_ms', round((extract(epoch FROM clock_timestamp() - v_started) * 1000)::numeric, 3)
  );
  -- Store metadata only. Appointment/customer/financial payloads are not returned.
  PERFORM set_config('petatoe_timeout_diag.results',
    (current_setting('petatoe_timeout_diag.results')::jsonb || jsonb_build_array(v_result))::text, true);
END
$probe_4$;

SET LOCAL ROLE postgres;

SELECT current_setting('petatoe_timeout_diag.metadata')::jsonb || jsonb_build_object(
  'status', 'POST_FIX_READONLY_COMPARISON_INTERPRET_EACH_PROBE',
  'probes', current_setting('petatoe_timeout_diag.results')::jsonb,
  'limits', jsonb_build_array(
    'No application rows, permissions, policies, indexes or persistent settings are changed.',
    'The schedule probe calls the exact RPC. The execution SQL is an equivalent-shape read proxy, not captured PostgREST SQL.',
    'Only the main execution embedded read is tested, not all parallel reads or screen/write flows.',
    'SQL context simulation is not a signed-in HTTP/browser test and has no JWT token or full session claims.',
    'Admin runs first for each query shape; this is one warmed comparison, not a statistical benchmark.',
    '57014 is a cancellation code; its message must distinguish statement timeout from manual cancellation.',
    'Completion, row counts or comparative timing alone do not certify all data scopes or prove why the issue started today.'
  )
) AS appointment_timeout_comparison;

ROLLBACK;
