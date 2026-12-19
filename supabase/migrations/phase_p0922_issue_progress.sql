-- P09.22: informational execution progress only. Existing financial guards are unchanged.
CREATE TABLE petatoe_p0913.issue_progress (
 issue_id uuid NOT NULL REFERENCES public.daftra_invoice_issue_requests(id) ON DELETE RESTRICT,
 run_id uuid NOT NULL, action text NOT NULL CHECK(action IN ('issue','resume')),
 stage smallint NOT NULL CHECK(stage BETWEEN 1 AND 7),
 state text NOT NULL CHECK(state IN ('running','hold','complete')),
 reason text CHECK(reason ~ '^[A-Z0-9_]{1,90}$'),
 started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(issue_id,run_id),
 CHECK((state='complete' AND stage=7) OR (state<>'complete' AND stage<7)),
 CHECK((state='hold')=(reason IS NOT NULL))
);
ALTER TABLE petatoe_p0913.issue_progress ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON petatoe_p0913.issue_progress FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.daftra_p0922_progress_write(p_actor uuid,p_issue uuid,p_run uuid,p_action text,p_stage integer,p_state text,p_reason text DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' OR p_run IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=p_actor AND is_active AND role='super_admin') OR NOT EXISTS(SELECT 1 FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=p_actor AND status IN ('awaiting_issue','complete')) THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 IF p_action NOT IN ('issue','resume') OR p_stage NOT BETWEEN 1 AND 7 OR p_state NOT IN ('running','hold','complete') OR (p_state='hold') IS DISTINCT FROM (p_reason IS NOT NULL) OR (p_reason IS NOT NULL AND p_reason !~ '^[A-Z0-9_]{1,90}$') THEN RAISE EXCEPTION 'PROGRESS_INPUT'; END IF;
 INSERT INTO petatoe_p0913.issue_progress(issue_id,run_id,action,stage,state,reason) VALUES(p_issue,p_run,p_action,p_stage,p_state,p_reason)
 ON CONFLICT(issue_id,run_id) DO UPDATE SET stage=excluded.stage,state=excluded.state,reason=excluded.reason,updated_at=clock_timestamp()
 WHERE issue_progress.state='running' AND issue_progress.action=excluded.action AND excluded.stage>=issue_progress.stage;
 RETURN FOUND;
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0922_progress_write(uuid,uuid,uuid,text,integer,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0922_progress_write(uuid,uuid,uuid,text,integer,text,text) TO service_role;
CREATE FUNCTION public.daftra_p0922_progress_read(p_issue uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE q public.daftra_invoice_issue_requests%ROWTYPE; p petatoe_p0913.issue_progress%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.user_profiles WHERE id=auth.uid() AND is_active AND role='super_admin') THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM public.daftra_invoice_issue_requests WHERE id=p_issue AND actor_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'PROGRESS_DENIED' USING ERRCODE='42501'; END IF;
 SELECT * INTO p FROM petatoe_p0913.issue_progress WHERE issue_id=q.id ORDER BY started_at DESC,run_id DESC LIMIT 1;
 RETURN jsonb_build_object('code','P0922_PROGRESS','issueId',q.id,'queueState',q.status,'stage',CASE WHEN q.status='complete' THEN 7 ELSE coalesce(p.stage,0) END,'state',CASE WHEN q.status='complete' THEN 'complete' ELSE coalesce(p.state,'idle') END,'reason',CASE WHEN q.status='complete' THEN NULL ELSE p.reason END,'action',p.action,'updatedAt',p.updated_at,'fresh',coalesce(p.updated_at>statement_timestamp()-interval '180 seconds',false));
END $f$;
REVOKE ALL ON FUNCTION public.daftra_p0922_progress_read(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.daftra_p0922_progress_read(uuid) TO authenticated;
