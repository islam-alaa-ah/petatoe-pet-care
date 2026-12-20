-- Only before any work or evidence is recorded by P09.27C2B.
-- Remove the deployed Edge route and UI first. Never delete active warehouse work.
DO $guard$ BEGIN
 IF EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_actions)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.warehouse_transfer_movements)
 OR EXISTS(SELECT 1 FROM petatoe_p0913.inventory_finalization_evidence e JOIN petatoe_p0913.inventory_dispatch_pending p ON p.issue=e.issue) THEN RAISE EXCEPTION 'P0927_WAREHOUSE_ROLLBACK_HOLD';END IF;
END $guard$;
DROP FUNCTION public.daftra_p0927_warehouse_workflow(uuid,uuid,text,jsonb);
DROP TABLE petatoe_p0913.warehouse_transfer_movements;
DROP TABLE petatoe_p0913.warehouse_actions;
