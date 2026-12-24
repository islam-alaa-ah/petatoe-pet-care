import {assertPublicPath,assertNoPrivilegedCredential,assertPublicBundle} from '../scripts/assert-public-bundle.mjs';
import {fileURLToPath} from 'node:url';
const test=function test(assertPublicPath,assertNoPrivilegedCredential){
 let n=0;const ok=fn=>{fn();n++};const bad=fn=>{let denied=false;try{fn()}catch(e){denied=/PETATOE_PUBLIC_BUNDLE_REJECTED/.test(e.message)}if(!denied)throw Error("expected reject");n++};
 for(const x of ["index.html","_headers","version.json","assets/js/app.js","assets/images/icon.svg","assets/fonts/am1/LICENSE.txt","assets/vendor/noble-hashes-2.0.1/package.json"])ok(()=>assertPublicPath(x));
 for(const x of ["supabase/migrations/a.sql","docs/a.md","assets/.env","assets/data/customers.csv","assets/js/.secret.js","assets/backup.zip","assets/../index.html","assets/a.map","assets/data.json","assets/key.pem"])bad(()=>assertPublicPath(x));
 ok(()=>assertPublicPath("assets/js",true));bad(()=>assertPublicPath("sql",true));
 ok(()=>assertNoPrivilegedCredential("sb_publishable_example_public_key","assets/js/config.js"));
 bad(()=>assertNoPrivilegedCredential("sb_secret_"+ "A".repeat(30),"assets/js/config.js"));
 bad(()=>assertNoPrivilegedCredential("-----BEGIN RSA PRIVATE KEY-----","assets/js/config.js"));
 const fakeJwt="eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiZmFrZSJ9.signature123";
 bad(()=>assertNoPrivilegedCredential(fakeJwt,"assets/js/config.js",()=>JSON.stringify({role:"service_role"})));
 ok(()=>assertNoPrivilegedCredential(fakeJwt,"assets/js/config.js",()=>JSON.stringify({role:"anon"})));
 return n;
};
console.log('CF_PUBLIC_BUNDLE_PASS '+test(assertPublicPath,assertNoPrivilegedCredential));
await assertPublicBundle(fileURLToPath(new URL('../',import.meta.url)));
console.log('CF_ACTUAL_BUNDLE_PASS');
