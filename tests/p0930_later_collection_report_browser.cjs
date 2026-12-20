const assert = require('node:assert/strict');
const fs = require('node:fs');
const { chromium } = require('playwright');

const index = fs.readFileSync('index.html', 'utf8');
const reportSection = index.slice(index.indexOf('<section id="salesReportsView"'));
const section = reportSection.slice(0, reportSection.indexOf('<section id="dailyPerformanceReportView"'))
 .replace('view-section hidden', 'view-section').replace('aria-hidden="true"', 'aria-hidden="false"');
const css = fs.readFileSync('assets/css/sales-reports.css', 'utf8');

async function run() {
 const browser = await chromium.launch({
  executablePath: process.env.PETATOE_BROWSER_PATH,
  headless: true, args: ['--no-sandbox', '--disable-dev-shm-usage']
 });
 let checks = 0;
 try {
  for (const width of [1440, 390]) for (const theme of ['light', 'dark']) for (const language of ['ar', 'en']) {
   const page = await browser.newPage({ viewport: { width, height: 900 }, isMobile: width === 390 });
   const errors = [];
   page.on('pageerror', error => errors.push(error.message));
   await page.route('**/*', route => route.abort());
   await page.setContent(`<html lang="${language}" dir="${language === 'ar' ? 'rtl' : 'ltr'}" data-theme="${theme}"><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body>${section}</body></html>`);
   await page.addStyleTag({ content: css });
   await page.evaluate(language => {
    window.fixture = { allowed: true, calls: [] };
    window.CustomerAuth = { getState: () => ({ profile: { id: 'fixture' } }) };
    window.PermissionEngine = { can: () => fixture.allowed };
    window.PetatoeLocalization = { getLanguage: () => language };
    window.customerSupabase = {
     rpc(name, params) {
      if (name === 'sales_reports_rows_r44r38r20r35') return {
       range: async () => ({ data: ['2026-02-02', '2026-01-03'].map((day, n) => ({
        row_id: String(n), invoice_number: String(n), invoice_date: day, amount_before_tax: 100,
        tax_amount: 15, amount_incl_tax: 115, payment_method: 'نقدي', status: 'صادرة'
       })) })
      };
      if (name !== 'daftra_p0930_later_collection_report') throw Error(name);
      fixture.calls.push(params);
      return Promise.resolve({ data: params.p_month === 2 ? [] : [
       { method: 'bank', receipt_count: 2, received: 100, reversed: 20 }
      ] });
     }
    };
   }, language);
   await page.addScriptTag({ path: 'assets/js/sales-reports.js' });
   await page.evaluate(() => SalesReportsUI.activate());
   const panel = page.locator('#salesReportsLaterCollections');
   await page.locator('#salesReportsYear').selectOption('2026');
   await page.locator('#salesReportsMonth').selectOption('1');
   await page.locator('#applySalesReportsFilters').click();
   try { await panel.getByText('80.00 SAR', { exact: true }).waitFor({ timeout: 7000 }); }
   catch (error) {
    console.error({ errors, calls: await page.evaluate(() => fixture.calls), text: await panel.textContent() });
    throw error;
   }
   assert.equal(await panel.locator('table tbody tr').count(), 1);
   await page.locator('#salesReportsYear').selectOption('2026');
   await page.locator('#salesReportsMonth').selectOption('2');
   await page.locator('#applySalesReportsFilters').click();
   await panel.getByText(language === 'ar' ? 'لا توجد دفعات لاحقة أو قيود عكس مثبتة في الفترة.' : 'No verified later receipts or reversals in this period.').waitFor();
   assert.equal(await panel.locator('table').count(), 0);
   assert.deepEqual(await page.evaluate(() => fixture.calls.at(-1)), { p_year: 2026, p_month: 2 });
   await page.evaluate(() => {
    fixture.allowed = false;
    window.dispatchEvent(new Event('kyum-navigation-permissions-applied'));
   });
   assert.equal(await panel.isVisible(), false);
   assert.deepEqual(errors, []);
   await page.close();
   checks++;
  }
  console.log(`P0930_LATER_REPORT_BROWSER_PASS ${checks}/8`);
 } finally {
  await browser.close();
 }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
