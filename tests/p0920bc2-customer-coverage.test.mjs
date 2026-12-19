import assert from "node:assert/strict";
import {canonicalCustomerCoverage} from "../supabase/functions/daftra-execution/appointment-preflight.mjs";
const row={"id":2,"business_name":"Example","first_name":null,"last_name":null,"phone1":null,"phone2":"0500000000","branch_id":1,"suspend":0},coverage={readComplete:true,total:2,rows:[row,{...row,id:1}]};
assert.deepEqual(canonicalCustomerCoverage(coverage),canonicalCustomerCoverage({...coverage,rows:[...coverage.rows].reverse()}));
assert.equal(canonicalCustomerCoverage(coverage).rows[0][0],"1");
assert.throws(()=>canonicalCustomerCoverage({...coverage,rows:[row,row]}));
assert.throws(()=>canonicalCustomerCoverage({...coverage,total:3}));
console.log("P09.20BC2 coverage PASS");
