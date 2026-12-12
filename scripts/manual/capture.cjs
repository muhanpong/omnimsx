// Captures the manual's screenshots (docs/manual/img) from the repo's web UI:
// the launcher with a mocked Tauri invoke, the in-game menu with its own mock
// bridge. Values (games, machines, saves) are example data.
//   python3 -m http.server 8765 --bind 127.0.0.1 &   (from the repo root)
//   node scripts/manual/capture.cjs . /tmp/shots
// then convert to JPEG (max 620px wide) into docs/manual/img.
const { chromium } = require('playwright');
const fs = require('fs');
const repo = process.argv[2], out = process.argv[3];
// sha1 of the example 'imported' system ROMs: a few real machines + FM-PAC + FS-FD1A
const path = require('path');
const M = JSON.parse(fs.readFileSync(path.join(repo, 'dist/machines.json'), 'utf8'));
const E = JSON.parse(fs.readFileSync(path.join(repo, 'dist/extensions.json'), 'utf8'));
const sha = [...new Set([...M.filter((m) => ['Panasonic_FS-A1GT', 'Panasonic_FS-A1WSX', 'Sony_HB-F1XD', 'Philips_NMS_8245'].includes(m.id)),
  ...E.filter((e) => ['fmpac', 'Panasonic_FS-FD1A'].includes(e.id))].flatMap((x) => x.roms.map((r) => r[1][0])))];
const now = Math.floor(Date.now() / 1000);

const mock = `
window.__CAP_SHA = ${JSON.stringify(sha)};
window.__CAP_EMPTY = location.hash === '#empty';
window.__TAURI__ = { app: { getVersion: async () => '0.19.3' }, core: { invoke: async (cmd, a) => {
  const roms = window.__CAP_EMPTY ? [] : [
    { name: 'Hydlide.rom', path: 'share/software/roms/Hydlide.rom', kind: 'ROM', size: 32768 },
    { name: 'Sorcerian (Disk 1).dsk', path: 'share/software/disks/Sorcerian (Disk 1).dsk', kind: 'DSK', size: 737280 },
    { name: 'Sorcerian (Disk 2).dsk', path: 'share/software/disks/Sorcerian (Disk 2).dsk', kind: 'DSK', size: 737280 },
    { name: 'Sorcerian (Disk 3).dsk', path: 'share/software/disks/Sorcerian (Disk 3).dsk', kind: 'DSK', size: 737280 },
    { name: 'my_homebrew.rom', path: 'ref:3/my_homebrew.rom', kind: 'ROM', size: 16384, outside: true },
    { name: 'Zanac.cas', path: 'share/software/tapes/Zanac.cas', kind: 'CAS', size: 40000 },
  ];
  switch (cmd) {
    case 'storage_status': return { granted: true, root: 'Documents/OmniMSX', needsBios: window.__CAP_EMPTY, duplicates: [] };
    case 'list_roms': return roms;
    case 'system_roms': return { sha1s: window.__CAP_EMPTY ? [] : window.__CAP_SHA, count: window.__CAP_EMPTY ? 0 : 13 };
    case 'pending_open': return null;
    case 'auto_thumb': return {};
    case 'received_files': return { mode: 'ask' };
    case 'orientation': return { mode: 'auto' };
    case 'system_bars': return { hide: true, cutout: false, launcher: false };
    case 'perf_report': return null;
    case 'diagnostics': return { android: '15', device: 'Pixel 8', abi: 'arm64-v8a', gl: 'OpenGL ES 3.2', session: 'openMSX 21.0-dev · Panasonic_FS-A1GT', log: '-' };
    default: return {};
  }
} } };
if (!window.__CAP_EMPTY) {
  localStorage.setItem('machine', 'Panasonic_FS-A1GT');
  localStorage.setItem('recentMachines', JSON.stringify(['Panasonic_FS-A1GT', 'Sony_HB-F1XD', 'C-BIOS_MSX2+']));
  localStorage.setItem('played', JSON.stringify({ 'share/software/roms/Hydlide.rom': ${now - 1800}, 'share/software/disks/Sorcerian (Disk 1).dsk': ${now - 90000} }));
  localStorage.setItem('last', JSON.stringify({ name: 'Hydlide', entry: { name: 'Hydlide.rom', path: 'share/software/roms/Hydlide.rom', kind: 'ROM' }, machine: 'Panasonic_FS-A1GT' }));
} else localStorage.clear();
`;

(async () => {
  const browser = await chromium.launch();
  const shot = async (page, name) => { await page.waitForTimeout(350); await page.screenshot({ path: `${out}/${name}.png` }); };
  const P = { viewport: { width: 412, height: 915 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true };
  const L = { viewport: { width: 915, height: 412 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true };

  // ---------- launcher ----------
  const ctx = await browser.newContext(P);
  await ctx.addInitScript(mock);
  const lp = await ctx.newPage();
  const lurl = 'http://127.0.0.1:8765/dist/index.html';
  await lp.goto(lurl); await lp.waitForTimeout(800);
  await lp.evaluate(() => { localStorage.setItem('biosSkipped', '1'); });
  await shot(lp, 'l-library');
  await lp.click('#toSettings'); await shot(lp, 'l-settings');
  await lp.evaluate(() => window.scrollTo(0, 2000)); await shot(lp, 'l-settings-2');
  await lp.click('#toDefaultMachine'); await lp.waitForTimeout(600); await shot(lp, 'l-machine-picker');
  await lp.goBack(); await lp.waitForTimeout(300);
  await lp.click('#toRomStatus'); await lp.waitForTimeout(600); await shot(lp, 'l-rom-status');
  await lp.goBack(); await lp.waitForTimeout(300);
  await lp.click('#toHelp'); await lp.waitForTimeout(600); await shot(lp, 'l-help');
  await lp.goBack(); await lp.waitForTimeout(300);
  await lp.click('#toBios'); await shot(lp, 'l-bios');
  await lp.goto(lurl); await lp.waitForTimeout(800);
  await lp.click('#list li:nth-child(1) .more'); await lp.waitForTimeout(900); await shot(lp, 'l-game');
  await lp.evaluate(() => window.scrollTo(0, 2000)); await shot(lp, 'l-game-2');
  await lp.goto(lurl); await lp.waitForTimeout(800);
  await lp.evaluate(() => Pages.askKeep([{ name: 'Penguin Adventure.rom', path: 'x', kind: 'ROM' }], () => {}));
  await shot(lp, 'l-received');
  // hold bar on a library row (press and hold, then screenshot before lifting)
  await lp.goto(lurl); await lp.waitForTimeout(800);
  const row = await lp.$('#list li:nth-child(1) .item'); const bb = await row.boundingBox();
  await lp.mouse.move(bb.x + 80, bb.y + bb.height / 2); await lp.mouse.down(); await lp.waitForTimeout(700);
  await shot(lp, 'l-hold'); await lp.mouse.up();
  await ctx.close();
  const ectx = await browser.newContext(P);
  await ectx.addInitScript(mock);
  const ep = await ectx.newPage();
  await ep.goto(lurl + '#empty'); await ep.waitForTimeout(900);
  await ep.evaluate(() => { if (Nav.depth()) Nav.home(); }); await ep.waitForTimeout(300);
  await shot(ep, 'l-library-empty');
  await ectx.close();

  // ---------- in-game menu ----------
  const ig = 'http://127.0.0.1:8765/src-tauri/gen/android/app/src/main/assets/ingame/index.html';
  for (const [mode, opt] of [['p', P], ['l', L]]) {
    const c = await browser.newContext(opt);
    const g = await c.newPage();
    await g.goto(ig); await g.waitForTimeout(700);
    const tabs = await g.$$('#tabs .tab');
    const names = ['game', 'media', 'video', 'sound', 'input', 'speed', 'ext', 'cheat'];
    for (let i = 0; i < names.length; i++) {
      if (mode === 'l' && i > 0) break;
      await (await g.$$('#tabs .tab'))[i].click(); await shot(g, `m-${mode}-${names[i]}`);
    }
    if (mode === 'p') {
      await (await g.$$('#tabs .tab'))[0].click();
      await g.evaluate(() => go('game.rewind')); await shot(g, 'm-p-rewind');
      await g.evaluate(() => { ui.stack = []; ui.tab = 'media'; render(); openMapper('carta', '/x/roms/nemesis2.rom'); }); await shot(g, 'm-p-mapper');
      await g.evaluate(() => { ui.stack = []; ui.tab = 'speed'; render(); go('speed.slow'); }); await shot(g, 'm-p-slow');
      await g.evaluate(() => { ui.stack = []; ui.tab = 'input'; render(); go('input.port', { port: 'joyporta' }); }); await shot(g, 'm-p-port');
      await g.evaluate(() => { ui.stack = []; ui.tab = 'game'; render(); window.onIncoming(JSON.stringify([{ name: 'sorcerian-2.dsk', path: '/x/share/software/disks/sorcerian-2.dsk', rel: 'x', kind: 'DSK', ask: false }])); }); await shot(g, 'm-p-incoming');
      await g.evaluate(() => { localStorage.setItem('advanced', 'on'); ui.stack = []; ui.tab = 'adv'; render(); }); await shot(g, 'm-p-console');
      await g.evaluate(() => { localStorage.setItem('advanced', 'off'); ui.stack = []; ui.tab = 'game'; render(); });
      // hold bar on a tab
      const t = (await g.$$('#tabs .tab'))[0]; const tb = await t.boundingBox();
      await g.mouse.move(tb.x + tb.width / 2, tb.y + tb.height / 2); await g.mouse.down(); await g.waitForTimeout(700);
      await shot(g, 'm-p-hold'); await g.mouse.up();
    }
    await c.close();
  }
  await browser.close();
})();
