-- Run after user-driven probe and simulation. No external or financial writes.
SELECT kind,settings_revision,state,result_code,count(*) AS records
FROM public.daftra_engine_operations GROUP BY kind,settings_revision,state,result_code ORDER BY settings_revision,kind,state;
