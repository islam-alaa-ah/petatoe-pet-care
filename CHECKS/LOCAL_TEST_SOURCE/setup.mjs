import fs from 'node:fs';import {fixture,quote} from './fixture.mjs';
export async function baseline(){const db=await fixture(true);await db.exec(fs.readFileSync('analysis/obl-02/schema.sql','utf8'));await db.exec(fs.readFileSync('analysis/obl-04/baseline/REFERENCE/BUSINESS_API_REVIEW_ONLY.txt','utf8'));
 await db.exec("INSERT INTO app_screens(screen_key,screen_name,group_name,display_order,is_active) VALUES('obligations','إدارة الالتزامات','الرئيسية',11,true);INSERT INTO role_screen_permissions(role,screen_key,can_view,can_add,can_edit,can_delete,can_export) VALUES('super_admin','obligations',true,true,true,true,true);");
 const cat=JSON.parse(fs.readFileSync('analysis/obl-04/baseline/REFERENCE/TRANSLATION_CATALOG.json','utf8'));
 await db.exec('INSERT INTO app_translations(translation_key,screen_key,module_name,text_type,ar_text,en_text,default_ar,default_en,is_active) VALUES '+cat.map(r=>'('+['key','screenKey','moduleName','type','ar','en','ar','en'].map(k=>quote(r[k])).join(',')+',true)').join(','));return db;}
export async function inspection(db){return (await db.query(fs.readFileSync('analysis/obl-04/inspect.sql','utf8'))).rows[0].inspection;}
