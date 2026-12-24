-- BI-04A: register read-only expense report; reuse existing financial snapshot RLS.
INSERT INTO public.app_screens(screen_key,screen_name,group_name,display_order,is_active)
VALUES('daftraExpenses','المصروفات والتكاليف','DAFTRA & Business Intelligence',9005,true);
-- No grants to other roles; existing executive financial snapshot RLS remains unchanged.

