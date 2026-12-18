-- Private, expiring historical evidence captured by an administrator.
-- Not an activation permit, ongoing authorization or financial write approval.
BEGIN;
CREATE TABLE petatoe_p0913.linked_audit_baseline(
 issue_id uuid PRIMARY KEY REFERENCES public.daftra_invoice_issue_requests(id),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 settings_revision bigint NOT NULL,
 staff_id bigint NOT NULL CHECK(staff_id>0),
 role_id bigint NOT NULL CHECK(role_id>0),
 branch_id bigint NOT NULL CHECK(branch_id=1),
 username_sha256 text NOT NULL CHECK(username_sha256 ~ '^[a-f0-9]{64}$'),
 permissions jsonb NOT NULL CHECK(jsonb_typeof(permissions)='array' AND permissions @> '[24,2109,2118]'),
 refunds jsonb NOT NULL CHECK(jsonb_typeof(refunds)='array' AND jsonb_array_length(refunds) BETWEEN 1 AND 100),
 credits jsonb NOT NULL CHECK(jsonb_typeof(credits)='array' AND jsonb_array_length(credits) BETWEEN 1 AND 100),
 observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL CHECK(expires_at>observed_at AND expires_at<=observed_at+interval '24 hours')
);
ALTER TABLE petatoe_p0913.linked_audit_baseline ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.linked_audit_baseline FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.daftra_p0915_linked_audit_baseline(p_actor uuid,p_issue uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE s jsonb; b petatoe_p0913.linked_audit_baseline%ROWTYPE;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'LINK_DENIED' USING ERRCODE='42501'; END IF;
 s:=public.daftra_p0913_execution_port(p_actor,p_issue,'audit',p_revision);
 IF s->>'reason' IS DISTINCT FROM 'AUDIT_SCOPE_READY' OR s#>>'{snapshot,ledgerState}' IS DISTINCT FROM 'complete' THEN RETURN NULL; END IF;
 SELECT * INTO b FROM petatoe_p0913.linked_audit_baseline WHERE issue_id=p_issue AND settings_revision=p_revision AND fingerprint=s#>>'{snapshot,fingerprint}' AND expires_at>clock_timestamp();
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('issueId',b.issue_id,'fingerprint',b.fingerprint,'revision',b.settings_revision,'staffId',b.staff_id,'roleId',b.role_id,'branchId',b.branch_id,'usernameSha256',b.username_sha256,'permissions',b.permissions,'refunds',b.refunds,'credits',b.credits,'observedAt',b.observed_at,'expiresAt',b.expires_at,'adminVerified',true);
END $$;
REVOKE ALL ON FUNCTION public.daftra_p0915_linked_audit_baseline(uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0915_linked_audit_baseline(uuid,uuid,bigint) TO service_role;
COMMIT;