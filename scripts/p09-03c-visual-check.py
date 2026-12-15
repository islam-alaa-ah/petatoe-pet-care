from pathlib import Path
from bs4 import BeautifulSoup
from playwright.sync_api import sync_playwright
root=Path.cwd(); soup=BeautifulSoup((root/'index.html').read_text(),'html.parser'); sec=soup.select_one('#daftraCenterView');sec['class']=[x for x in sec['class'] if x!='hidden'];sec.attrs.pop('inert',None);sec['aria-hidden']='false'; links=''.join('<style>'+ (root/x.get('href').split('?')[0]).read_text(errors='replace')+'</style>' for x in soup.select('link[rel=stylesheet]') if str(x.get('href','')).startswith('assets/') and (root/x.get('href').split('?')[0]).is_file())
html=f'''<!doctype html><html lang="ar" dir="rtl" data-theme="light"><head><meta name="viewport" content="width=device-width,initial-scale=1">{links}</head><body><main>{sec}</main><script>window.CustomerAuth={{getState:()=>({{profile:{{id:'u'}},offline:false}})}};window.PermissionEngine={{can:()=>true}};window.PetatoeLocalization={{t:k=>k.split('.').pop()}};window.customerSupabase={{rpc:async()=>({{data:{{cursor:{{scope:'recent',cycle:3,next_page:2,complete:false,upstream_total:22,from_date:'2026-12-09',to_date:'2026-12-15'}},cached:30,completed:4,failed:0,running:0,logs:[{{cycle:3,scope:'recent',page:1,state:'completed',result_code:'ok',attempts:1,fetched:10,changed:10,started_at:'2026-12-15T14:36:38Z'}}]}}}})}};</script><script src="assets/js/daftra-read-sync.js"></script><script>window.DaftraReadSyncUI.onViewChanged('daftraCenter')</script></body></html>'''
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path='/usr/bin/chromium',args=['--no-sandbox','--disable-dev-shm-usage'])
 for w,theme in [(1440,'light'),(1440,'dark'),(390,'light'),(390,'dark')]:
  page=browser.new_page(viewport={'width':w,'height':900}); errors=[]; page.on('pageerror',lambda e:errors.append(str(e)))
  def route(r):
   from urllib.parse import urlparse
   u=urlparse(r.request.url)
   if u.netloc!='test.local': return r.abort()
   if u.path=='/':return r.fulfill(body=html,content_type='text/html')
   f=root/u.path.lstrip('/')
   if f.is_file():return r.fulfill(path=str(f))
   r.abort()
  page.route('**/*',lambda r:r.abort());page.set_content(html.replace('<script src="assets/js/daftra-read-sync.js"></script>','<script>'+ (root/'assets/js/daftra-read-sync.js').read_text()+'</script>'),wait_until='domcontentloaded');page.evaluate('(theme)=>document.documentElement.dataset.theme=theme',theme)
  page.wait_for_function("document.querySelector('#daftraReadProgress').value>0")
  assert page.locator('#daftraReadProgressText').inner_text()=='10 / 22 (45.45%)'
  cols=page.locator('.daftra-read-metrics').evaluate('(el)=>getComputedStyle(el).gridTemplateColumns.split(" ").length'); assert cols==(4 if w==1440 else 2),cols
  assert page.locator('.daftra-engine-table th').first.evaluate('(el)=>getComputedStyle(el).color')=='rgb(255, 255, 255)'
  page.locator('#daftraReadFull').click();assert page.locator('#daftraReadConfirm').evaluate('(el)=>el.open');page.locator('#daftraReadConfirmNo').click();assert not page.locator('#daftraReadConfirm').evaluate('(el)=>el.open')
  page.locator('#daftraReadAuto').click();assert page.locator('#daftraReadNext').is_disabled();page.locator('#daftraReadPause').click();assert page.locator('#daftraReadNext').is_enabled()
  print(w,theme,'PASS', 'errors',errors);assert not errors
  page.close()
 browser.close()
