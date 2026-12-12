// Prints docs/manual/index.html to a PDF (A4, page numbers).
//   node scripts/manual/pdf.cjs [out.pdf]
// Uses Playwright's Chromium (require('playwright')).
const path = require('path');
const { chromium } = require('playwright');
const root = path.resolve(__dirname, '..', '..');
const out = process.argv[2] || path.join(root, 'docs', 'manual', 'OmniMSX-사용설명서.pdf');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto('file://' + path.join(root, 'docs', 'manual', 'index.html'), { waitUntil: 'load' });
  await page.evaluate(async () => {
    for (const img of document.images) img.loading = 'eager';
    await Promise.all([...document.images].map((img) => img.complete ? null : new Promise((r) => { img.onload = img.onerror = r; })));
  });
  await page.emulateMedia({ media: 'print' });
  await page.pdf({
    path: out, format: 'A4', printBackground: true, displayHeaderFooter: true,
    headerTemplate: '<div></div>',
    footerTemplate: '<div style="width:100%;font-size:8pt;color:#888;text-align:center;font-family:sans-serif">OmniMSX 사용 설명서 · <span class="pageNumber"></span> / <span class="totalPages"></span></div>',
    margin: { top: '16mm', bottom: '18mm', left: '14mm', right: '14mm' },
  });
  await browser.close();
  console.log('wrote', out);
})();
