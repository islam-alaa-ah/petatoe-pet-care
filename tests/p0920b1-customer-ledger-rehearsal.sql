BEGIN;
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

CREATE TEMP TABLE p0920b_test_results (test text,pass boolean);
DO $t$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); x uuid:=gen_random_uuid(); y uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); h text:=repeat('a',64); now_at timestamptz:=clock_timestamp(); passed boolean;
BEGIN
 INSERT INTO petatoe_p0913.customer_operation_ledger(operation_id,crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind) VALUES (a,x,y,z,u,6,h,h,now_at,now_at+interval '10 minutes','create'),(b,gen_random_uuid(),y,z,u,6,h,h,now_at,now_at+interval '10 minutes','create'),(c,gen_random_uuid(),y,z,u,6,h,h,now_at,now_at+interval '10 minutes','match');
 INSERT INTO p0920b_test_results VALUES ('reserve',true);
 BEGIN INSERT INTO petatoe_p0913.customer_operation_ledger(operation_id,crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind) VALUES (d,x,y,z,u,6,h,h,now_at,now_at+interval '10 minutes','create'); passed:=false; EXCEPTION WHEN unique_violation THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('duplicate crm blocked',passed);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='create_unknown',claimed_at=clock_timestamp() WHERE operation_id=a; passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('claim without phone blocked',passed);
 INSERT INTO petatoe_p0913.customer_operation_phone_claims VALUES (repeat('b',64),a),(repeat('c',64),a),(repeat('d',64),c);
 BEGIN INSERT INTO petatoe_p0913.customer_operation_phone_claims VALUES(repeat('b',64),b);passed:=false; EXCEPTION WHEN unique_violation THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('cross-operation duplicate phone blocked',passed);
 BEGIN INSERT INTO petatoe_p0913.customer_operation_phone_claims VALUES(repeat('e',64),a);passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('third phone blocked',passed);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET settings_revision=7 WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('identity immutable',passed);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='linked',remote_id=100,remote_evidence_sha256=h,claimed_at=clock_timestamp(),verified_at=clock_timestamp(),linked_at=clock_timestamp() WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('skip state blocked',passed);
 UPDATE petatoe_p0913.customer_operation_ledger SET state='create_unknown',claimed_at=clock_timestamp() WHERE operation_id=a;
 INSERT INTO p0920b_test_results VALUES ('claim',true);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='reserved',claimed_at=NULL WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('ambiguous create cannot rearm',passed);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='create_unknown',claimed_at=clock_timestamp() WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('double claim blocked',passed);
 BEGIN DELETE FROM petatoe_p0913.customer_operation_phone_claims WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('phone release blocked',passed);
 UPDATE petatoe_p0913.customer_operation_ledger SET state='verified',remote_id=100,remote_evidence_sha256=h,verified_at=clock_timestamp() WHERE operation_id=a;
 INSERT INTO p0920b_test_results VALUES ('readback transition',true);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='verified',remote_id=100,remote_evidence_sha256=h,verified_at=clock_timestamp() WHERE operation_id=c;passed:=false; EXCEPTION WHEN unique_violation THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('duplicate remote blocked',passed);
 UPDATE petatoe_p0913.customer_operation_ledger SET state='verified',remote_id=101,remote_evidence_sha256=h,verified_at=clock_timestamp() WHERE operation_id=c;
 INSERT INTO p0920b_test_results VALUES ('existing match path',true);
 BEGIN UPDATE petatoe_p0913.customer_operation_ledger SET state='linked',remote_id=102,linked_at=clock_timestamp() WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('verified evidence immutable',passed);
 UPDATE petatoe_p0913.customer_operation_ledger SET state='linked',linked_at=clock_timestamp() WHERE operation_id=a;
 INSERT INTO p0920b_test_results VALUES ('link terminal',true);
 BEGIN DELETE FROM petatoe_p0913.customer_operation_ledger WHERE operation_id=a;passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('history delete blocked',passed);
 BEGIN INSERT INTO petatoe_p0913.customer_operation_ledger(crm_id,request_id,visit_id,actor_id,settings_revision,identity_sha256,independent_coverage_sha256,observed_at,expires_at,action_kind) VALUES(gen_random_uuid(),y,z,u,6,h,h,now_at-interval '20 minutes',now_at-interval '10 minutes','create');passed:=false; EXCEPTION WHEN raise_exception THEN passed:=true; END; INSERT INTO p0920b_test_results VALUES ('expired evidence blocked',passed);
 INSERT INTO p0920b_test_results SELECT 'no application role privileges',NOT EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r,'petatoe_p0913.customer_operation_ledger',p) OR has_table_privilege(r,'petatoe_p0913.customer_operation_phone_claims',p));
 IF EXISTS(SELECT 1 FROM p0920b_test_results WHERE NOT pass) THEN RAISE EXCEPTION 'P0920B_REHEARSAL_FAILED'; END IF;
 RAISE NOTICE 'P0920B_REHEARSAL_PASS %', (SELECT count(*) FROM p0920b_test_results);
END $t$;
ROLLBACK;