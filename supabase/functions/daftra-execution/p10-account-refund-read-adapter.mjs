// Read-only refund adapter: complete branch scan, exact detail and journal scope. No POST route.
export function createRefundReadAdapter({list,request}){
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const branchOne=x=>{if(x!==1)throw Error("P10_REFUND_BRANCH_HOLD")};
 const marker=x=>typeof x==="string"&&/^PETATOE-P10-REFUND:[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const expenseScope=r=>id(r?.id)&&String(r.branch_id)==="1"&&(r.note===null||typeof r.note==="string");
 return Object.freeze({
  async readExpenseReferences(reference,branch){
   branchOne(branch);if(!marker(reference))throw Error("P10_REFUND_REFERENCE_HOLD");
   // Do not trust note/client filters for absence. Read the bounded branch listing and partition locally.
   const all=await list("/api2/expenses","Expense",{},true,expenseScope,10);
   if(!Array.isArray(all)||all.length>1000||!all.every(expenseScope)||new Set(all.map(x=>String(x.id))).size!==all.length)throw Error("P10_REFUND_EXPENSE_COVERAGE_HOLD");
   return {complete:true,rows:all.filter(r=>typeof r.note==="string"&&r.note.includes(reference))};
  },
  async readExpenseDetail(value,branch){
   branchOne(branch);if(!id(value))throw Error("P10_REFUND_ID_HOLD");
   const x=await request("/api2/expenses/"+String(value)+".json",{},{oauth:true}),r=x?.data?.Expense;
   if(!expenseScope(r)||String(r.id)!==String(value))throw Error("P10_REFUND_EXPENSE_DETAIL_HOLD");
   return r;
  },
  async readExpenseJournals(value,branch){
   branchOne(branch);if(!id(value))throw Error("P10_REFUND_ID_HOLD");
   const scope=r=>id(r?.id)&&String(r.branch_id)==="1"&&r.entity_type==="expense"&&String(r.entity_id)===String(value);
   const all=await list("/api2/journals.json","Journal",{entity_type:"expense",entity_id:String(value)},true,scope,1);
   if(!Array.isArray(all)||all.length>100||!all.every(scope)||new Set(all.map(x=>String(x.id))).size!==all.length)throw Error("P10_REFUND_JOURNAL_COVERAGE_HOLD");
   return {complete:true,rows:all};
  }
 });
}
