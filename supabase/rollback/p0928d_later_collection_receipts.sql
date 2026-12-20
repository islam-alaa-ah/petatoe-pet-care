-- Apply only after rolling back the Edge adapter and confirming the scope is unused.
BEGIN;
DO $rollback$ BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.later_collection_receipts) OR EXISTS(SELECT 1 FROM petatoe_p0913.expanded_dispatch_activation WHERE enabled) THEN
  RAISE EXCEPTION 'P0928D_ROLLBACK_HOLD';
 END IF;
END $rollback$;
DROP FUNCTION public.daftra_p0928_later_collection_port(uuid,uuid,bigint,text,jsonb);
DROP TABLE petatoe_p0913.later_collection_receipts;
COMMIT;
