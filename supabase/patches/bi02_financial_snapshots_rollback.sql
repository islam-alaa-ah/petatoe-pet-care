-- Disable access without deleting historical financial evidence.
REVOKE SELECT ON TABLE public.daftra_bi_financial_snapshots FROM authenticated;
