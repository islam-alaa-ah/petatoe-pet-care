-- Disable new expanded dispatch while retaining all invoice/receipt evidence.
BEGIN;
SELECT 1 FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
SELECT 1 FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
UPDATE petatoe_p0913.expanded_dispatch_activation SET enabled=false,settings_revision=NULL WHERE singleton;
ALTER TABLE petatoe_p0913.expanded_dispatch_activation ADD CONSTRAINT expanded_dispatch_acceptance_hold CHECK (NOT enabled);
COMMIT;
