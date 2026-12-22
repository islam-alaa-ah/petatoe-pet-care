-- Disable access while keeping the saved draft prices available for restoration.
REVOKE EXECUTE ON FUNCTION public.daftra_p0933d_exact_price_draft(uuid,uuid,jsonb,bigint,text) FROM authenticated;
