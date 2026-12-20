-- Read-only; run on production before installing the candidate. Any mismatch requires review.
select n.nspname,p.proname,encode(sha256(convert_to(pg_get_functiondef(p.oid),'UTF8')),'hex') as current_hash,
 case p.proname when 'build_collection_plan' then '0626ce7b8022d158209acd964451c8827ab07ed091bb982357cda0fa97659855' else '297b4ee12361c99f623bf6b9e3ffcdde5a1934bd743450273f4b9bac562ae1ae' end as expected_hash,
 pg_get_userbyid(p.proowner) as owner,p.proacl::text
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where p.oid in ('petatoe_p0913.build_collection_plan(uuid,uuid,uuid,uuid[],jsonb,text)'::regprocedure,'public.daftra_p0930_known_customer_documents(uuid,uuid,bigint)'::regprocedure);
