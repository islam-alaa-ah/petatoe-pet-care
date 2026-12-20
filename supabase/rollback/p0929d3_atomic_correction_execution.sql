-- Remove only unused facade; preserve all correction and claim history.
BEGIN;
DO $f$ BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.correction_cycles WHERE dispatch_claimed_at IS NOT NULL AND state<>'released') THEN RAISE EXCEPTION 'P0929D3_RECOVERY_PENDING';END IF;
END $f$;
DROP FUNCTION public.daftra_p0929_correction_execution_port(uuid,uuid,bigint,text,jsonb);
COMMIT;
