-- CF-04: correlate the execution-team service policy to its outer request.
DO $guard$ BEGIN IF (SELECT md5(pg_get_expr(polqual,polrelid)) FROM pg_policy WHERE polrelid='public.installation_request_services'::regclass AND polname='installation request services scoped select') IS DISTINCT FROM '6aa58b935c9f081714c6f57ad6783912' THEN RAISE EXCEPTION 'CF04 policy baseline changed'; END IF; END $guard$;
ALTER POLICY "installation request services scoped select" ON public.installation_request_services USING (((EXISTS ( SELECT 1
   FROM installation_requests r
  WHERE ((r.id = installation_request_services.installation_request_id) AND
        CASE
            WHEN ( SELECT ((auth.uid() IS NOT NULL) AND ((current_user_role() = 'super_admin'::app_role) OR ((current_user_role() <> 'viewer'::app_role) AND (current_installation_data_access_mode() = 'all'::text))))) THEN true
            ELSE can_access_installation_request_scope(r.representative_id, r.installation_team_id)
        END))) OR (( SELECT has_screen_permission('installationExecution'::text, 'view'::text) AS has_screen_permission) AND (EXISTS ( SELECT 1
   FROM installation_execution_visits v
  WHERE ((v.installation_request_id = installation_request_services.installation_request_id) AND can_access_installation_team(v.installation_team_id)))))));
