CREATE FUNCTION public.petatoe_backup_snapshot_text_cf06(p_actor uuid) RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO pg_catalog,pg_temp AS $fn$ SELECT public.petatoe_backup_snapshot_cf06(p_actor)::text $fn$;
REVOKE ALL ON FUNCTION public.petatoe_backup_snapshot_text_cf06(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.petatoe_backup_snapshot_text_cf06(uuid) TO service_role;
