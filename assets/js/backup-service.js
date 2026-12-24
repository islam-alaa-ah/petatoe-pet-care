(function () {
  "use strict";
  const t=key=>window.PetatoeLocalization.t(key);
  const cryptoModule=()=>import("./backup-crypto.mjs?v=18.56.246-CF06");
  function requirePermission(action) {
    const profile=window.CustomerAuth?.getState?.().profile;
    if(profile?.is_active!==true||profile.role!=="super_admin"||!window.CustomerPermissions?.requireAction?.("backups",action,{silent:true})) throw new Error(t("backups.secure.adminOnly"));
  }
  function passphrase(confirm) {
    const first=document.getElementById("backupPassphrase"),second=document.getElementById("backupPassphraseConfirm");
    const value=first?.value||"", repeated=second?.value||"";
    if(first)first.value="";if(second)second.value="";
    if([...value].length<16||[...value].length>256) throw new Error(t("backups.secure.passLength"));
    if(confirm&&value!==repeated) throw new Error(t("backups.secure.passMismatch"));
    return value;
  }
  async function createBackup() {
    requirePermission("export");
    const password=passphrase(true);
    const {data,error}=await window.customerSupabase.functions.invoke("backup-admin",{body:{action:"export_encrypted_snapshot",passphrase:password}});
    if(error||!data?.success||data.backup?.format!=="PETATOE-ENCRYPTED-SNAPSHOT"||data.backup.version!=="3.0"||typeof data.backup.ciphertext!=="string") throw new Error(t("backups.secure.exportFailed"));
    return data;
  }
  async function validateBackup(backup) {
    requirePermission("view");
    const password=passphrase(false);
    try {const {openSnapshot}=await cryptoModule();const {metadata}=await openSnapshot(backup,password);return metadata;}
    catch(_){throw new Error(t("backups.secure.verifyFailed"))}
  }
  async function dryRunRestore(){throw new Error(t("backups.secure.restoreDisabled"))}
  async function restoreBackup(){throw new Error(t("backups.secure.restoreDisabled"))}
  async function listHistory() {
    const {data,error}=await window.customerSupabase.from("backup_operations").select("id,operation_type,file_name,total_records,status,details,created_at,user:user_profiles(full_name,email)").order("created_at",{ascending:false}).limit(100);
    if(error)throw new Error(t("backups.secure.historyFailed"));
    return data||[];
  }
  window.BackupService=Object.freeze({createBackup,validateBackup,dryRunRestore,restoreBackup,listHistory});
})();
