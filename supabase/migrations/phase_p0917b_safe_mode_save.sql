-- Preserve safeupdate, limit revocation to the single controlled authorization row.
BEGIN;
CREATE OR REPLACE FUNCTION public.daftra_p0916_save_mode(p_mode text, p_expected_revision bigint, p_expected_generation bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE s public.daftra_integration_settings%ROWTYPE; m petatoe_p0913.controlled_mode%ROWTYPE; actor uuid:=auth.uid(); want boolean; previous boolean; b jsonb;
BEGIN
 IF actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=actor AND is_active) OR public.has_screen_permission('daftraSettings','view') IS NOT TRUE OR public.has_screen_permission('daftraSettings','edit') IS NOT TRUE THEN RAISE EXCEPTION 'P0916_DENIED' USING ERRCODE='42501'; END IF;
 IF p_mode IS NULL OR p_mode NOT IN ('manual','simulation','controlled') THEN RAISE EXCEPTION 'P0916_MODE_HOLD' USING ERRCODE='23514'; END IF;
 SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton FOR UPDATE;
 SELECT * INTO STRICT m FROM petatoe_p0913.controlled_mode WHERE singleton FOR UPDATE;
 IF p_expected_revision IS DISTINCT FROM s.revision OR p_expected_generation IS DISTINCT FROM m.generation THEN RAISE EXCEPTION 'P0916_SETTINGS_CONFLICT' USING ERRCODE='40001'; END IF;
 want:=p_mode='controlled'; previous:=petatoe_p0913.controlled_mode_active(s.revision);
 IF want AND NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=actor AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'P0916_DENIED' USING ERRCODE='42501'; END IF;
 IF want AND EXISTS(SELECT 1 FROM petatoe_p0913.activation WHERE enabled) THEN RAISE EXCEPTION 'P0916_AUTOMATIC_HOLD'; END IF;
 IF previous IS DISTINCT FROM want OR (CASE WHEN want THEN 'manual' ELSE p_mode END) IS DISTINCT FROM s.requested_mode OR m.enabled IS DISTINCT FROM want THEN
  -- An issued/sent_unknown request remains fenced and recoverable. Disable revokes unused scopes, not financial links.
  DELETE FROM petatoe_p0913.controlled_live_scope WHERE singleton IS TRUE;
  IF (CASE WHEN want THEN 'manual' ELSE p_mode END) IS DISTINCT FROM s.requested_mode THEN
   b:=public.daftra_p09_save_mode(CASE WHEN want THEN 'manual' ELSE p_mode END,s.revision);
   SELECT * INTO STRICT s FROM public.daftra_integration_settings WHERE singleton;
  END IF;
  UPDATE petatoe_p0913.controlled_mode SET enabled=want,settings_revision=s.revision,generation=m.generation+1,changed_at=clock_timestamp() WHERE singleton;
  INSERT INTO petatoe_p0913.controlled_mode_audit(generation,old_enabled,new_enabled,settings_revision,actor,source) VALUES(m.generation+1,previous,want,s.revision,actor,'settings');
 END IF;
 RETURN public.daftra_p0916_get_mode();
END $function$
;
COMMIT;
