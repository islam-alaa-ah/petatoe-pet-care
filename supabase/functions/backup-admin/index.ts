import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { checkPassphrase, sealSnapshot } from "./backup-crypto.mjs";
const headers = {"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store, private","Pragma":"no-cache","X-Content-Type-Options":"nosniff"};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...headers,"Content-Type":"application/json"}});
Deno.serve(async (request:Request)=>{
  if(request.method==="OPTIONS") return new Response("ok",{headers});
  if(request.method!=="POST") return reply({success:false,code:"METHOD_NOT_ALLOWED"},405);
  try {
    const token=request.headers.get("Authorization");
    if(!token?.startsWith("Bearer ")) return reply({success:false,code:"UNAUTHORIZED"},401);
    const url=Deno.env.get("SUPABASE_URL"),key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if(!url||!key) return reply({success:false,code:"BACKUP_UNAVAILABLE"},503);
    const admin=createClient(url,key,{auth:{autoRefreshToken:false,persistSession:false}});
    const {data:auth,error:authError}=await admin.auth.getUser(token.slice(7).trim());
    if(authError||!auth?.user) return reply({success:false,code:"UNAUTHORIZED"},401);
    const {data:profile,error:profileError}=await admin.from("user_profiles").select("role,is_active").eq("id",auth.user.id).single();
    if(profileError||profile?.is_active!==true||profile.role!=="super_admin") return reply({success:false,code:"BACKUP_ADMIN_REQUIRED"},403);
    if(Number(request.headers.get("Content-Length")||0)>8192) return reply({success:false,code:"BACKUP_REQUEST_TOO_LARGE"},413);
    const bodyText=await request.text();
    if(bodyText.length>8192) return reply({success:false,code:"BACKUP_REQUEST_TOO_LARGE"},413);
    let body;try{body=JSON.parse(bodyText)}catch{return reply({success:false,code:"INVALID_REQUEST"},400)}
    // Legacy export and all restore paths fail closed; no database restore RPC is invoked.
    if(body?.action!=="export_encrypted_snapshot") return reply({success:false,code:"BACKUP_RESTORE_DISABLED"},409);
    try{checkPassphrase(body.passphrase)}catch{return reply({success:false,code:"BACKUP_PASSPHRASE_LENGTH"},400)}
    const {data:raw,error:snapshotError}=await admin.rpc("petatoe_backup_snapshot_text_cf06",{p_actor:auth.user.id});
    if(snapshotError||typeof raw!=="string") return reply({success:false,code:"BACKUP_SNAPSHOT_FAILED"},503);
    const sealed=await sealSnapshot(raw,body.passphrase);
    const stamp=new Date().toISOString(), fileName="petatoe-encrypted-snapshot-"+stamp.replaceAll(":","-")+".json";
    const {error:logError}=await admin.from("backup_operations").insert({operation_type:"export",file_name:fileName,total_records:sealed.metadata.total_records,status:"completed",created_by:auth.user.id,details:{format_version:"3.0",scope:sealed.metadata.scope,table_count:sealed.metadata.table_count,encrypted:true,restore_allowed:false,generated_at:sealed.metadata.generated_at}});
    if(logError) return reply({success:false,code:"BACKUP_AUDIT_FAILED"},503);
    return reply({success:true,file_name:fileName,total_records:sealed.metadata.total_records,table_count:sealed.metadata.table_count,backup:sealed.backup});
  }catch(_){return reply({success:false,code:"BACKUP_FAILED"},500)}
});
