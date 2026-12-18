from pathlib import Path
import sys
from playwright.sync_api import sync_playwright
base=Path(sys.argv[1] if len(sys.argv)>1 else '.').resolve()
fixture='''<!doctype html><html lang="ar" dir="rtl"><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body><main class="daftra-foundation-view"><div id="daftraInvoiceWorkspace" hidden></div></main><script>
window.calls=[];window.allowed=true;window.profile={id:'test-actor',role:'super_admin'};window.offline=false;
window.CustomerAuth={getState:()=>({profile:window.profile,offline:window.offline})};window.PermissionEngine={can:()=>window.allowed};
window.customerSupabase={rpc:async (...args)=>{calls.push(args);return {data:{code:'P090607_INVOICE_WORKSPACE',mode:'manual',revision:4,dispatchAllowed:false,preview:[],queue:[{requestNumber:'INS-TEST',customerName:'Test <img onerror=alert(1)>',executionDate:'2026-12-18',visitCount:1,status:'awaiting_issue',net:300,gross:345,lines:[{name:'Service',quantity:1,unitPrice:300}]}]}}}};
</script></body></html>'''
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path='/usr/bin/chromium',headless=True,args=['--no-sandbox'])
 count=0
 for lang in ['ar','en']:
  for theme in ['light','dark']:
   for width,height in [(1280,800),(390,844)]:
    page=browser.new_page(viewport={'width':width,'height':height});errors=[];page.on('pageerror',lambda err:errors.append(str(err)))
    page.set_content(fixture);page.evaluate('([l,t])=>{document.documentElement.lang=l;document.documentElement.dir=l==="ar"?"rtl":"ltr";document.documentElement.dataset.theme=t}',[lang,theme]);page.add_style_tag(path=str(base/'assets/css/daftra-foundation.css'));page.add_style_tag(path=str(base/'assets/css/daftra-invoice-workspace.css'));page.add_script_tag(path=str(base/'assets/js/daftra-invoice-workspace.js'));page.evaluate('DaftraInvoiceWorkspace.onViewChanged("daftraIssueInvoice")');page.locator('.diw-record summary').click();trigger=page.locator('.diw-review-trigger');trigger.click();dialog=page.locator('dialog[open]');dialog.wait_for();assert '300.00' in dialog.inner_text() and '345.00' in dialog.inner_text() and '45' in dialog.inner_text();assert dialog.locator('img').count()==0;assert dialog.locator('button:disabled').count()==1;assert page.evaluate('document.activeElement===document.querySelector("dialog button:last-child")');box=dialog.bounding_box();assert box and box['x']>=0 and box['x']+box['width']<=width+1 and box['y']>=0 and box['y']+box['height']<=height+1;assert page.evaluate('getComputedStyle(document.querySelector("dialog")).backgroundColor')==('rgb(20, 38, 59)' if theme=='dark' else 'rgb(245, 248, 252)');page.keyboard.press('Escape');assert dialog.count()==0;trigger.click();dialog.locator('button:last-child').click();assert dialog.count()==0;trigger.click();page.evaluate('window.allowed=false;window.dispatchEvent(new Event("kyum-navigation-permissions-applied"))');assert dialog.count()==0;assert page.evaluate('calls.length===1 && calls[0][0]==="daftra_p09_invoice_workspace"');assert not errors,errors;page.close();count+=1;print(f'PASS {lang} {theme} {width}x{height}: modal layout, theme, amounts, focus, Escape, close, permission revocation, no writes')
 browser.close();print(f'TOTAL {count}/{count} browser scenarios')
