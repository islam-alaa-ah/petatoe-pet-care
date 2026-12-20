-- Run only with correction dispatch disabled. Never erase a claim.
BEGIN;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE dispatch_claimed_at IS NOT NULL) THEN RAISE EXCEPTION 'P0929D_ROLLBACK_HAS_CLAIMS';END IF;
END $f$;
DROP FUNCTION public.daftra_p0929_correction_dispatch_port(uuid,uuid,bigint,text,jsonb);
DROP FUNCTION petatoe_p0913.correction_dispatch_body(petatoe_p0913.correction_cycles);
ALTER TABLE petatoe_p0913.correction_cycles DROP CONSTRAINT p0929d_dispatch_integrity,
 DROP COLUMN dispatch_body,DROP COLUMN dispatch_sha256,DROP COLUMN dispatch_claimed_at;
COMMIT;
