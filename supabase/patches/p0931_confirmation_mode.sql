-- P09.31C candidate patch; reviewed separately before production deployment.
-- A scoped UI mode read; no financial permission or setting mutation.
BEGIN;
CREATE FUNCTION public.daftra_p0931_confirmation_mode(p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE;
 m petatoe_p0913.controlled_mode%ROWTYPE;
 enabled boolean;
 caller uuid:=auth.uid();
BEGIN
 IF caller IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=caller AND is_active)
 OR public.has_screen_permission('installationCompletion','view') IS NOT TRUE
 OR public.has_screen_permission('installationCompletion','edit') IS NOT TRUE
 OR NOT EXISTS(SELECT 1 FROM public.installation_requests r WHERE r.id=p_request
 AND public.can_access_installation_request_scope(r.representative_id,r.installation_team_id) IS TRUE)
 THEN RAISE EXCEPTION 'P0931_MODE_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton;
 enabled:=petatoe_p0913.controlled_mode_active(s.revision);
 RETURN jsonb_build_object('code','P0931_CONFIRMATION_MODE','requested_mode',s.requested_mode,
 'selected_mode',CASE WHEN enabled THEN 'controlled' ELSE s.requested_mode END,
 'controlled_enabled',enabled,'revision',s.revision,'controlled_generation',m.generation,
 'dispatchAllowed',false);
END;
$function$;
REVOKE ALL ON FUNCTION public.daftra_p0931_confirmation_mode(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.daftra_p0931_confirmation_mode(uuid) TO authenticated;
COMMIT;
