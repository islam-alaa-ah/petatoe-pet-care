// P09.13 internal financial verifier for the proven fully paid non-stock contract.
// Expected account mapping MUST come from independently verified trusted server data.
// No HTTP, credentials, mutation, or authority to advance the ledger.
export function verifyPaidServiceJournals(expected, invoiceJournal, paymentJournal) {
 const fail=reason=>({financialPostingVerified:false,reason});
 const id=x=>{if(typeof x==="number"&&!Number.isSafeInteger(x))throw Error("ID");if(!["string","number"].includes(typeof x)||!/^[1-9]\d{0,14}$/.test(String(x)))throw Error("ID");return String(x);};
 const money=x=>{if(typeof x==="number"&&!Number.isFinite(x))throw Error("MONEY");if(!["string","number"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,2})?$/.test(String(x)))throw Error("MONEY");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 const eq=(a,b)=>id(a)===id(b);
 const date=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
 try{
  if(!expected||expected.accountMappingVerified!==true||expected.branchId!=="1"||!date(expected.executionDate)||expected.currency!=="SAR")return fail("ACCOUNT_MAPPING_HOLD");
  const accounts=expected.accounts, net=money(expected.net),vat=money(expected.vat),gross=money(expected.gross);
  if(net<=0n||vat<=0n||net+vat!==gross||vat!==(net*15n+50n)/100n)return fail("TOTAL_HOLD");
  if(new Set([accounts.client,accounts.sales,accounts.vat,accounts.treasury].map(id)).size!==4)return fail("ACCOUNT_CONFLICT");
  if(eq(invoiceJournal.id,paymentJournal.id))return fail("JOURNAL_ID_CONFLICT");
  const seen=new Set();
  function check(j,type,entity,lines){
   if(!j||j.entity_type!==type||!eq(j.entity_id,entity)||!eq(j.branch_id,expected.branchId)||j.date!==(type==="invoice"?(expected.invoiceDate??expected.executionDate):(expected.paymentDate??expected.executionDate))||j.currency_code!=="SAR"||String(j.is_automatic)!=="1"||String(j.draft)!=="0"||String(j.currency_rate)!=="1")return false;
   if(!Array.isArray(j.journal_transaction)||j.journal_transaction.length!==lines.length||[j.total_debit,j.total_credit,j.currency_debit,j.currency_credit].some(v=>money(v)!==gross))return false;
   const matched=new Set();let debit=0n,credit=0n;
   for(const t of j.journal_transaction){
    const tid=id(t.id), rule=lines.find(l=>l.key===t.subkey);
    if(seen.has(tid)||!rule||matched.has(t.subkey)||!eq(t.journal_id,j.id)||!eq(t.journal_account_id,rule.account)||t.currency_code!=="SAR"||String(t.currency_rate)!=="1")return false;
    const d=money(t.debit),c=money(t.credit);
    if(d!==rule.debit||c!==rule.credit||money(t.currency_debit)!==d||money(t.currency_credit)!==c)return false;
    seen.add(tid);matched.add(t.subkey);debit+=d;credit+=c;
   }
   return debit===gross&&credit===gross&&matched.size===lines.length;
  }
  if(!check(invoiceJournal,"invoice",expected.invoiceId,[{key:"client",account:accounts.client,debit:gross,credit:0n},{key:"sales",account:accounts.sales,debit:0n,credit:net},{key:"1-VAT",account:accounts.vat,debit:0n,credit:vat}]))return fail("INVOICE_JOURNAL_HOLD");
  if(!check(paymentJournal,"invoice_payment",expected.paymentId,[{key:"treasury",account:accounts.treasury,debit:gross,credit:0n},{key:"client",account:accounts.client,debit:0n,credit:gross}]))return fail("PAYMENT_JOURNAL_HOLD");
  return {financialPostingVerified:true,invoiceJournal:id(invoiceJournal.id),paymentJournal:id(paymentJournal.id),reason:"PAID_SERVICE_JOURNALS_MATCH",dispatchAllowed:false};
 }catch{return fail("JOURNAL_SCHEMA_HOLD");}
}
