import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {PGlite} from '/workspace/scratch/ee34533ac7a2/net05a/tools/pglite/node_modules/@electric-sql/pglite/dist/index.js';
const ROOT='/workspace/scratch/ec9d860f3169';
const W=path.join(ROOT,'analysis/obl-02'),P=path.join(ROOT,'deliverables/OBL-02-Data-Foundation');
const live=JSON.parse(fs.readFileSync(path.join(ROOT,'analysis/obl-01-production-baseline.json'),'utf8'));
const read=f=>fs.readFileSync(path.join(P,f),'utf8');
const quote=x=>"'"+String(x).replaceAll("'","''")+"'";
const checks=[];
const check=(name,fn)=>{fn();checks.push({name,pass:true});};
async function fixture(broadDefaults=false){
 const db=await PGlite.create();
 await db.exec(`CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS; CREATE ROLE authenticator;
 CREATE SCHEMA auth; CREATE TABLE auth.users(id uuid PRIMARY KEY);
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 GRANT USAGE ON SCHEMA auth TO authenticated,anon,service_role;
 CREATE TYPE public.app_role AS ENUM (${live.roles.map(quote).join(',')});
 CREATE TABLE public.sales_representatives(id uuid PRIMARY KEY);
 `);
 for(const name of ['app_screens','role_screen_permissions','app_translations','user_profiles']){
  const r=live.relations.find(x=>x.relation===`public.${name}`);
  await db.exec(`CREATE TABLE public.${name} (${r.columns.map(c=>`${c.name} ${c.type}${c.default?' DEFAULT '+c.default:''}${c.not_null?' NOT NULL':''}`).join(',')});`);
  for(const c of r.constraints)await db.exec(`ALTER TABLE public.${name} ADD CONSTRAINT ${c.name} ${c.definition};`);
  await db.exec(`ALTER TABLE public.${name} ENABLE ROW LEVEL SECURITY;`);
 }
 for(const s of live.screens)await db.query('INSERT INTO public.app_screens SELECT * FROM jsonb_populate_record(NULL::public.app_screens,$1::jsonb)',[JSON.stringify(s)]);
 await db.exec(`INSERT INTO public.app_translations(translation_key,screen_key,module_name,text_type,ar_text,en_text,default_ar,default_en) VALUES ('fixture.custom','shared','core','label','ترجمة مخصصة','Custom translation','افتراضي','Default'),('sidebar.dashboard','sidebar','navigation','navigation','لوحة التحكم','Dashboard','لوحة التحكم','Dashboard');
 INSERT INTO public.role_screen_permissions(role,screen_key,can_view) VALUES ('viewer','dashboard',true);
 GRANT SELECT ON public.app_screens,public.role_screen_permissions TO authenticated;
 CREATE FUNCTION public.fixture_registry_read() RETURNS boolean LANGUAGE sql STABLE AS $$SELECT true$$;
 CREATE POLICY fixture_registry_read ON public.app_screens FOR SELECT TO authenticated USING(true);
 CREATE POLICY fixture_permissions_read ON public.role_screen_permissions FOR SELECT TO authenticated USING(true);
 `);
 for(const name of ['current_user_role','has_screen_permission'])await db.exec(fs.readFileSync(path.join(W,'reference',name+'.sql'),'utf8'));
 await db.exec(`REVOKE ALL ON FUNCTION public.has_screen_permission(text,text) FROM PUBLIC,anon; GRANT EXECUTE ON FUNCTION public.has_screen_permission(text,text) TO authenticated,service_role;
 CREATE FUNCTION public.get_installation_schedule_global() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,auth AS $$SELECT '[]'::jsonb$$;
 CREATE TABLE public.fixture_business(id int PRIMARY KEY,secret text);
 INSERT INTO public.fixture_business VALUES(1,'BUSINESS_MUST_BE_PRESERVED');
 `);
 for(let i=0;i<live.protected_security_views.length;i++){
  const name=live.protected_security_views[i].view.split('.')[1];
  await db.exec(`CREATE VIEW public.${name} WITH(security_invoker=true) AS SELECT ${i}::int AS fixture_value;GRANT SELECT ON public.${name} TO authenticated,service_role;`);
 }
 if(broadDefaults)await db.exec(`ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon,authenticated,service_role;
 ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon,authenticated,service_role;
 ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon,authenticated,service_role;`);
 return db;
}

export {fixture,quote};
