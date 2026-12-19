-- P09.20B1: private customer-operation state and per-phone reservation.
-- No public RPC, grants, activation, remote request or financial write.
CREATE TABLE petatoe_p0913.customer_operation_ledger (
 operation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 crm_id uuid NOT NULL UNIQUE,
 request_id uuid NOT NULL,
 visit_id uuid NOT NULL,
 actor_id uuid NOT NULL,
 settings_revision bigint NOT NULL CHECK(settings_revision>=0),
 identity_sha256 text NOT NULL CHECK(identity_sha256 ~ '^[0-9a-f]{64}$'),
 independent_coverage_sha256 text NOT NULL CHECK(independent_coverage_sha256 ~ '^[0-9a-f]{64}$'),
 observed_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL,
 action_kind text NOT NULL CHECK(action_kind IN ('create','match')),
 state text NOT NULL DEFAULT 'reserved' CHECK(state IN ('reserved','create_unknown','verified','linked','cancelled')),
 remote_id bigint UNIQUE CHECK(remote_id>0 AND remote_id<=9007199254740991),
 remote_evidence_sha256 text CHECK(remote_evidence_sha256 ~ '^[0-9a-f]{64}$'),
 claimed_at timestamptz,
 verified_at timestamptz,
 linked_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(expires_at>observed_at AND expires_at<=observed_at+interval '15 minutes'),
 CHECK(
 (state IN ('reserved','cancelled') AND remote_id IS NULL AND remote_evidence_sha256 IS NULL AND claimed_at IS NULL AND verified_at IS NULL AND linked_at IS NULL)
 OR (state='create_unknown' AND action_kind='create' AND claimed_at IS NOT NULL AND remote_id IS NULL AND remote_evidence_sha256 IS NULL AND verified_at IS NULL AND linked_at IS NULL)
 OR (state IN ('verified','linked') AND remote_id IS NOT NULL AND remote_evidence_sha256 IS NOT NULL AND verified_at IS NOT NULL AND ((action_kind='create' AND claimed_at IS NOT NULL) OR (action_kind='match' AND claimed_at IS NULL)) AND ((state='linked' AND linked_at IS NOT NULL) OR (state='verified' AND linked_at IS NULL)))
 ),
 CHECK(claimed_at IS NULL OR claimed_at>=created_at),
 CHECK(verified_at IS NULL OR verified_at>=coalesce(claimed_at,created_at)),
 CHECK(linked_at IS NULL OR linked_at>=verified_at)
);
CREATE TABLE petatoe_p0913.customer_operation_phone_claims (
 phone_sha256 text PRIMARY KEY CHECK(phone_sha256 ~ '^[0-9a-f]{64}$'),
 operation_id uuid NOT NULL REFERENCES petatoe_p0913.customer_operation_ledger(operation_id) ON DELETE RESTRICT,
 UNIQUE(operation_id,phone_sha256)
);
ALTER TABLE petatoe_p0913.customer_operation_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE petatoe_p0913.customer_operation_phone_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.customer_operation_ledger,petatoe_p0913.customer_operation_phone_claims FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION petatoe_p0913.customer_operation_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path TO '' AS $fn$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'CUSTOMER_LEDGER_DELETE_HOLD'; END IF;
 IF TG_OP='INSERT' THEN
  IF NEW.state<>'reserved' OR NEW.created_at>clock_timestamp()+interval '30 seconds' OR NEW.observed_at>clock_timestamp()+interval '30 seconds' OR NEW.expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'CUSTOMER_RESERVATION_HOLD'; END IF;
  RETURN NEW;
 END IF;
 IF ROW(NEW.operation_id,NEW.crm_id,NEW.request_id,NEW.visit_id,NEW.actor_id,NEW.settings_revision,NEW.identity_sha256,NEW.independent_coverage_sha256,NEW.observed_at,NEW.expires_at,NEW.action_kind,NEW.created_at) IS DISTINCT FROM ROW(OLD.operation_id,OLD.crm_id,OLD.request_id,OLD.visit_id,OLD.actor_id,OLD.settings_revision,OLD.identity_sha256,OLD.independent_coverage_sha256,OLD.observed_at,OLD.expires_at,OLD.action_kind,OLD.created_at) THEN RAISE EXCEPTION 'CUSTOMER_OPERATION_IDENTITY_HOLD'; END IF;
 IF NOT (
  (OLD.state='reserved' AND NEW.state='cancelled') OR
  (OLD.state='reserved' AND OLD.action_kind='create' AND NEW.state='create_unknown' AND OLD.expires_at>clock_timestamp() AND NEW.claimed_at BETWEEN OLD.created_at AND clock_timestamp()+interval '30 seconds') OR
  (OLD.state='reserved' AND OLD.action_kind='match' AND NEW.state='verified' AND OLD.expires_at>clock_timestamp()) OR
  (OLD.state='create_unknown' AND NEW.state='verified' AND NEW.claimed_at IS NOT DISTINCT FROM OLD.claimed_at) OR
  (OLD.state='verified' AND NEW.state='linked' AND ROW(NEW.remote_id,NEW.remote_evidence_sha256,NEW.claimed_at,NEW.verified_at) IS NOT DISTINCT FROM ROW(OLD.remote_id,OLD.remote_evidence_sha256,OLD.claimed_at,OLD.verified_at))
 ) THEN RAISE EXCEPTION 'CUSTOMER_OPERATION_TRANSITION_HOLD'; END IF;
 IF NEW.state IN ('create_unknown','verified','linked') AND NOT EXISTS(SELECT 1 FROM petatoe_p0913.customer_operation_phone_claims x WHERE x.operation_id=OLD.operation_id) THEN RAISE EXCEPTION 'CUSTOMER_PHONE_RESERVATION_HOLD'; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.customer_operation_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER customer_operation_guard BEFORE INSERT OR UPDATE OR DELETE ON petatoe_p0913.customer_operation_ledger FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.customer_operation_guard();
CREATE FUNCTION petatoe_p0913.customer_operation_phone_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path TO '' AS $fn$
DECLARE s text;
BEGIN
 IF TG_OP<>'INSERT' THEN RAISE EXCEPTION 'CUSTOMER_PHONE_CLAIM_IMMUTABLE'; END IF;
 SELECT state INTO s FROM petatoe_p0913.customer_operation_ledger WHERE operation_id=NEW.operation_id FOR UPDATE;
 IF s IS DISTINCT FROM 'reserved' THEN RAISE EXCEPTION 'CUSTOMER_PHONE_CLAIM_STATE_HOLD'; END IF;
 IF (SELECT count(*) FROM petatoe_p0913.customer_operation_phone_claims WHERE operation_id=NEW.operation_id)>=2 THEN RAISE EXCEPTION 'CUSTOMER_PHONE_CLAIM_LIMIT'; END IF;
 RETURN NEW;
END $fn$;
REVOKE ALL ON FUNCTION petatoe_p0913.customer_operation_phone_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER customer_operation_phone_guard BEFORE INSERT OR UPDATE OR DELETE ON petatoe_p0913.customer_operation_phone_claims FOR EACH ROW EXECUTE FUNCTION petatoe_p0913.customer_operation_phone_guard();
COMMENT ON TABLE petatoe_p0913.customer_operation_ledger IS 'P09.20B1 private inert foundation; runtime must independently prove scope, identity, coverage, mode, approval, single-use reservation and atomic link before exposing any operation.';
COMMENT ON TABLE petatoe_p0913.customer_operation_phone_claims IS 'Permanent collision guard for normalized primary and secondary phone hashes; no automatic release after ambiguous create.';
