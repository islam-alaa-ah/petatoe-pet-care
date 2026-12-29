with a as (select '["10","22","2","1","6","0",null,null,"9"]'::jsonb r)
select petatoe_p0913.matches_external_review(r,r,6,6,3,3,now()+interval '1 minute',false) ok,
not petatoe_p0913.matches_external_review(r,r,6,6,3,3,now(),false) expired,
not petatoe_p0913.matches_external_review(r,r,6,6,3,3,now()+interval '1 minute',true) managed,
not petatoe_p0913.matches_external_review(r,r,6,7,3,3,now()+interval '1 minute',false) stale,
not petatoe_p0913.matches_external_review(r,r||'["8"]',6,6,3,3,now()+interval '1 minute',false) changed from a;