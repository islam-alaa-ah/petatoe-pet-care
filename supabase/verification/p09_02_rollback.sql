-- P09.02 ONLY. Roll back frontend first, then run. Retain data and audit. Do not run after later P09 phases without review.
begin;
revoke execute on function public.daftra_p09_get_settings() from authenticated;
revoke execute on function public.daftra_p09_save_mode(text,bigint) from authenticated;
update public.app_screens set is_active=false where screen_key in ('daftraExecutive', 'daftraSales', 'daftraInventory', 'daftraAnalytics', 'daftraZatca', 'daftraAlerts', 'daftraCenter', 'daftraSettings', 'daftraIssueInvoice', 'daftraConfirmNoInvoice', 'daftraFullReturn', 'daftraPartialReturn', 'daftraCreditNote', 'daftraCorrection', 'daftraStockRequest', 'daftraStockApprove', 'daftraStockReceive', 'daftraSyncReview');
commit;
-- Effective mode was always manual. Settings and audit history retained unchanged.
-- Re-enable via a separately reviewed migration; do not silently re-grant permissions.
