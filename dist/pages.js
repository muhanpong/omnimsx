// OmniMSX launcher pages: game profile, machine picker, BIOS/ROM status and
// info/help (Machine, Settings and Help menu panel proposals, 2026-12-12).
// Rules: no drop-downs, no floating windows. Pages replace the screen and
// the back arrow returns; choices are chips or full-width rows.
'use strict';

const Pages = (() => {
  const h = (tag, props, ...kids) => {
    const e = document.createElement(tag);
    if (props) for (const [k, v] of Object.entries(props)) {
      if (k === 'class') e.className = v;
      else if (k.startsWith('on')) e[k] = v;
      else if (v !== undefined && v !== null && v !== false) e.setAttribute(k, v === true ? '' : v);
    }
    for (const k of kids.flat()) if (k !== null && k !== undefined && k !== false) e.append(k);
    return e;
  };
  const el = (id) => document.getElementById(id);

  // ---------- machines ----------
  const CBIOS = [
    { id: 'C-BIOS_MSX1', mf: 'C-BIOS', code: 'MSX1', type: 'MSX', region: 'int', year: '', roms: [], slots: 2, has: [] },
    { id: 'C-BIOS_MSX2', mf: 'C-BIOS', code: 'MSX2', type: 'MSX2', region: 'int', year: '', roms: [], slots: 2, has: [] },
    { id: 'C-BIOS_MSX2+', mf: 'C-BIOS', code: 'MSX2+', type: 'MSX2+', region: 'int', year: '', roms: [], slots: 2, has: ['fm'] },
    { id: 'C-BIOS_MSX2+_JP', mf: 'C-BIOS', code: 'MSX2+ 일본판', type: 'MSX2+', region: 'jp', year: '', roms: [], slots: 2, has: ['fm'] },
  ];
  let machines = CBIOS.slice();
  let romSet = null;          // Set of sha1 in share/systemroms, null until read
  let romCount = 0;
  const ready = fetch('machines.json').then((r) => r.json()).then((list) => { machines = CBIOS.concat(list); }).catch(() => {});

  async function loadRoms(force) {
    if (romSet && !force) return;
    const invoke = window.__TAURI__ ? window.__TAURI__.core.invoke : null;
    if (!invoke) { romSet = new Set(); return; }
    try { const r = await invoke('system_roms'); romSet = new Set(r.sha1s || []); romCount = r.count || 0; }
    catch (e) { romSet = new Set(); }
  }
  const byId = (id) => machines.find((m) => m.id === id);
  function machineLabel(id) {
    const m = byId(id);
    if (!m) return id || '';
    return m.mf === 'C-BIOS' ? 'C-BIOS ' + m.code : m.mf + ' ' + m.code;
  }
  // usable when every ROM the machine needs has a matching sha1 in systemroms
  function status(m) {
    if (!m.roms.length) return { usable: true, missing: [] };
    if (!romSet) return { usable: false, missing: [], unknown: true };
    const missing = m.roms.filter(([, shas]) => !shas.some((s) => romSet.has(s))).map(([dev]) => dev);
    return { usable: missing.length === 0, missing };
  }
  const GEN = [['all', '전체'], ['MSX', 'MSX1'], ['MSX2', 'MSX2'], ['MSX2+', 'MSX2+'], ['MSXturboR', 'turbo R']];
  const REGION = [['all', '전체'], ['jp', '일본'], ['eu', '유럽'], ['kr', '한국'], ['br', '브라질'], ['etc', '기타']];
  const EU = new Set(['eu', 'uk', 'fr', 'de', 'es', 'it', 'be/fr', 'dk', 'se', 'se/fi', 'pl', 'ru']);
  const regionOf = (r) => (r === 'jp' || r === 'kr' || r === 'br') ? r : EU.has(r) ? 'eu' : 'etc';
  const REGION_NAME = { jp: '일본', eu: '유럽', kr: '한국', br: '브라질', etc: '기타' };

  const RANK = { MSXturboR: 0, 'MSX2+': 1, MSX2: 2, MSX: 3 };
  const order = (a, b) => (a.mf === 'C-BIOS') - (b.mf === 'C-BIOS') || RANK[a.type] - RANK[b.type] || machineLabel(a.id).localeCompare(machineLabel(b.id));
  // Real machines that can start now, newest generation first.
  async function usableReal(force) {
    await ready; await loadRoms(force);
    return machines.filter((m) => m.roms.length && status(m).usable).sort(order);
  }
  // Well-known picks to show first (turbo R, then popular MSX2+/MSX2).
  const FAVOURITE = ['Panasonic_FS-A1GT', 'Panasonic_FS-A1ST', 'Panasonic_FS-A1WSX', 'Sony_HB-F1XV', 'Panasonic_FS-A1F', 'Sony_HB-F1XD', 'Philips_NMS_8245', 'Sony_HB-75P', 'Daewoo_CPC-400S'];
  function representatives(list, n) {
    const fav = FAVOURITE.map((id) => list.find((m) => m.id === id)).filter(Boolean);
    return fav.concat(list.filter((m) => !fav.includes(m))).slice(0, n);
  }

  function recent() { return JSON.parse(localStorage.getItem('recentMachines') || '[]'); }
  function noteRecent(id) {
    if (!id) return;
    const r = recent().filter((x) => x !== id); r.unshift(id);
    localStorage.setItem('recentMachines', JSON.stringify(r.slice(0, 6)));
  }

  // ---------- game profiles ----------
  // Stored per game file name. Empty fields follow the launcher defaults.
  const keyOf = (entry) => 'profile:' + (entry ? entry.name : '_boot');
  function profileFor(entry) { return JSON.parse(localStorage.getItem(keyOf(entry)) || '{}'); }
  function saveProfile(entry, p) {
    const clean = Object.fromEntries(Object.entries(p).filter(([, v]) => v !== null && v !== undefined && v !== ''));
    if (Object.keys(clean).length) localStorage.setItem(keyOf(entry), JSON.stringify(clean));
    else localStorage.removeItem(keyOf(entry));
  }
  const VIDEO = {
    pixel: { scale_algorithm: 'simple', scanline: 0, blur: 0, glow: 0 },
    crt: { scale_algorithm: 'simple', scanline: 35, blur: 40, glow: 15 },
    tv: { scale_algorithm: 'TV', scanline: 20, blur: 0, glow: 0 },
    smooth: { scale_algorithm: 'hq', scanline: 0, blur: 0, glow: 0 },
  };
  const CLOCK = [['', '기본'], ['5369318', '5.37MHz'], ['7159090', '7.16MHz']];
  // Tcl start-up commands for a profile; each in catch (a failing start-up
  // command would stop openMSX from starting).
  function profileCommands(p) {
    if (!p) return [];
    const c = [];
    if (p.video && VIDEO[p.video]) for (const [k, v] of Object.entries(VIDEO[p.video])) c.push(`set ${k} ${v}`);
    if (p.reverse === 'on') c.push('reverse start');
    if (p.reverse === 'off') c.push('reverse stop');
    if (p.clock) { c.push('set z80_freq_locked false'); c.push('set z80_freq ' + Number(p.clock)); }
    // 절전 모드 (same as in-game 속도 › 느린 기기용)
    if (p.power === 'on') { c.push('set accuracy line'); c.push('set resampler fast'); c.push('set maxframeskip 6'); }
    if (p.machine) noteRecent(p.machine);
    return c.map((x) => `catch {${x}}`);
  }

  // ---------- page stack ----------
  // Every page is one step in Nav (app.js), so the ← button and the Android
  // back button take the same way back, to the same scroll position.
  const stack = [];
  function push(title, fill, foot) {
    Nav.enter(() => { stack.pop(); });
    stack.push({ title, fill, foot });
    draw();
  }
  function replaceTop(title, fill, foot) { stack[stack.length - 1] = { title, fill, foot }; draw(true); }
  const pop = () => Nav.back();
  // Redraw in place (a chip was tapped): keep the scroll position.
  function redraw() { if (stack.length) draw(true); }
  function draw(keep) {
    const top = stack[stack.length - 1];
    const y = window.scrollY;
    el('pageTitle').textContent = top.title;
    const body = el('pageBody'); body.textContent = ''; top.fill(body);
    const foot = el('pageFoot'); foot.textContent = '';
    foot.hidden = !top.foot; if (top.foot) top.foot(foot);
    show('page'); window.scrollTo(0, keep ? y : 0);
  }
  el('pageBack').onclick = () => Nav.back();

  const label = (t) => h('h2', { class: 'label' }, t);
  const hint = (t) => h('p', { class: 'hint' }, t);
  function chips(options, current, onpick) {
    const seg = h('div', { class: 'seg' });
    for (const [v, l] of options) seg.append(h('button', { class: String(v) === String(current) ? 'on' : '', onclick: () => onpick(v) }, l));
    return seg;
  }
  const navRow = (text, sub, onclick) => h('button', { class: 'row rowbtn', onclick }, text, h('span', { class: 'sub' }, (sub ? sub + ' ' : '') + '›'));

  // ---------- game page ----------
  // Design v1 C: title = the game's name (file name in the head card); first
  // screen = machine, style, usable extensions; the rest under 더 보기.
  function openGame(entry) {
    const title = window.titleOf ? titleOf(entry.name) : entry.name;
    push(title, (body) => {
      const p = profileFor(entry);
      const def = state.machine;
      const th = window.mediaThumb ? mediaThumb(entry.kind, 'big') : h('div', { class: 'thumb big ' + entry.kind }, entry.kind);
      body.append(h('div', { class: 'gamehead' }, th,
        h('div', { class: 'grow' }, h('div', { class: 'title' }, title),
          h('div', { class: 'sub' }, entry.disks && entry.disks.length > 1 ? entry.disks.map((d) => d.name).join(', ') : entry.name),
          h('div', { class: 'sub' }, machineLabel(p.machine || def) + (p.machine ? '' : ' (기본 기종)')))));

      // Settings changed in the game menu are remembered per game (ingame.js
      // rememberChanges) and win over the ones here; say so, and offer to forget.
      const memBox = h('div');
      body.append(memBox);
      if (invoke) invoke('game_memory', { name: entry.path }).then((m) => {
        if (!m || !m.count) return;
        memBox.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, '게임 중 바꾼 설정 ' + m.count + '개 기억됨',
          h('div', { class: 'sub' }, '화면·소리·확장. 아래 설정보다 우선합니다')),
          h('button', { class: 'ghost', onclick: async () => { await invoke('game_memory', { name: entry.path, clear: true }); memBox.textContent = ''; } }, '지우기')));
      }).catch(() => {});
      body.append(label('기종'));
      const opts = [['', '기본 (' + machineLabel(def) + ')']];
      for (const id of recent()) if (id !== def && opts.length < 4) opts.push([id, machineLabel(id)]);
      if (p.machine && !opts.some(([v]) => v === p.machine)) opts.push([p.machine, machineLabel(p.machine)]);
      body.append(chips(opts, p.machine || '', (v) => { p.machine = v || null; saveProfile(entry, p); redraw(); }),
        navRow('다른 기종 고르기', '', () => openPicker('이 게임의 기종', p.machine || def, (id) => {
          p.machine = id === def ? null : id; saveProfile(entry, p); noteRecent(id);
        })));

      // No 기본값 chip: nothing selected = the app default; tap again to clear.
      body.append(label('화면 스타일'),
        chips([['pixel', '선명'], ['crt', 'CRT'], ['tv', 'TV'], ['smooth', '부드럽게']], p.video || '', (v) => { p.video = p.video === v ? '' : v; saveProfile(entry, p); redraw(); }));

      extSection(body, entry, p);

      const more = [p.reverse ? '되감기 ' + (p.reverse === 'on' ? '켬' : '끔') : '', p.clock ? 'CPU ' + (CLOCK.find(([v]) => v === p.clock) || ['', p.clock])[1] : ''].filter(Boolean).join(' · ');
      body.append(navRow('더 보기', more || '되감기 · 절전 · CPU 클럭', () => openGameMore(entry, title)));
      if (Object.keys(p).length) {
        body.append(h('div', { class: 'stack' }, h('button', { class: 'ghost wide', onclick: () => { saveProfile(entry, {}); redraw(); } }, '이 게임 설정 지우기')));
      }
    }, (foot) => {
      foot.append(h('button', { class: 'primary', onclick: () => { Nav.home(); launch(entry); } }, '▶ 시작'));
    });
  }

  function openGameMore(entry, title) {
    push(title + ' · 더 보기', (body) => {
      const p = profileFor(entry);
      body.append(label('되감기 기록'),
        chips([['', '기본값'], ['on', '켬'], ['off', '끔']], p.reverse || '', (v) => { p.reverse = v; saveProfile(entry, p); redraw(); }));
      powerSection(body, entry, p);
      body.append(label('CPU 클럭'),
        chips(CLOCK, p.clock || '', (v) => { p.clock = v; saveProfile(entry, p); redraw(); }),
        hint('기본 3.58MHz보다 빠르게 하면 느린 게임이 부드러워지지만, 음악 속도나 타이밍이 틀어지는 게임도 있습니다.'));
    });
  }

  // ---------- extensions (확장기기) ----------
  // extensions.json: the extensions shipped in share/extensions, with the
  // cartridge slot they take (slot 0 = I/O only) and the ROMs they need.
  // Stored per game as profile.ext = [ids]; launch passes them as -ext.
  let exts = [];
  let extLoaded = false;
  const extReady = fetch('extensions.json').then((r) => r.json()).then((l) => { exts = l; }).catch(() => {}).then(() => { extLoaded = true; });
  let machinesLoaded = false; ready.then(() => { machinesLoaded = true; });
  const extById = (id) => exts.find((e) => e.id === id);
  // Display names and categories come from extensions.json (scripts/ext_cat.py), same as the in-game menu.
  const extLabel = (e) => e.name || ((e.mf && e.mf !== 'openMSX Team' ? e.mf + ' ' : '') + (e.code || e.id.replace(/_/g, ' ')));
  function extOk(e) { return !e.roms.length || (!!romSet && e.roms.every(([, shas]) => shas.some((x) => romSet.has(x)))); }
  // Uses first; each picks the first model whose ROMs are present.
  const USES = [
    { key: 'disk', name: '디스크 드라이브', sub: '디스크 게임에 필요', has: 'fdc', ids: ['Panasonic_FS-FD1A', 'Sony_HBD-F1', 'Philips_VY_0010', 'Sony_HBD-50', 'Yamaha_FD-05', 'Toshiba_HX-F101PE'] },
    { key: 'fm', name: 'FM 음원 (MSX-MUSIC)', sub: '많은 일본 게임의 FM 음악', has: 'fm', ids: ['fmpac', 'Checkmark_FM_Stereo_PAK'] },
    { key: 'scc', name: 'SCC 음원', sub: '코나미 SCC 음악 (디스크판·개조판)', ids: ['scc', 'scc+'] },
    { key: 'audio', name: 'MSX-AUDIO', sub: 'Y8950 · 일부 게임과 음악 소프트', has: 'audio', ids: ['Philips_NMS_1205', 'Panasonic_FS-CA1', 'audio'] },
    { key: 'moon', name: 'MoonSound', sub: 'OPL4 · 자작 게임과 음악 디스크', ids: ['moonsound'] },
    { key: 'ram', name: '메모리 확장', sub: '메모리 매퍼 4MB', ids: ['ram4mb'] },
    { key: 'hdd', name: '하드디스크 (IDE)', sub: 'Nextor 하드디스크 이미지', ids: ['SunriseIDE_Nextor', 'ide', 'Beer_IDE'] },
    { key: 'midi', name: 'MIDI', sub: 'MIDI 인터페이스', ids: ['MIDI_Interface_3'] },
    { key: 'gfx', name: 'GFX9000', sub: 'V9990 그래픽 카드', ids: ['gfx9000'] },
    { key: 'v9968', name: 'V9968 카트리지', sub: 'HRA! V9968 그래픽 확장 · 화면 출력은 게임 메뉴 › 화면', ids: ['HRA_V9968'] },
  ];
  // Category chips (design: extensions/handoff.md). A chip may hold several cats.
  const CAT = [['rec', '추천'], ['sound', '소리'], ['fdd', '디스크 드라이브'], ['hdd', '하드디스크·SD'], ['flash', '멀티롬·저장 카트리지'],
    ['mem', '메모리'], ['gfx', '그래픽'], ['comm', 'MIDI·통신'], ['jp', '일본어'], ['etc', '기타·개발용'], ['all', '전체']];
  const CHIP_CATS = { flash: ['flash', 'sram'] };
  const catOf = (e) => e.cat || 'etc';
  const REC = ['fmpac', 'scc', 'moonsound', '*fdd', 'ram4mb', 'gfx9000', 'MegaFlashROM_SCC+_SD'];
  // 추천: a few well-known ones; the disk drive is the first one whose ROM is here.
  function recommended() {
    const fdd = USES[0].ids.map(extById).filter(Boolean).find(extOk)
      || exts.find((e) => e.cat === 'fdd' && extOk(e)) || extById(USES[0].ids[0]);
    return REC.map((id) => (id === '*fdd' ? fdd : extById(id))).filter(Boolean);
  }
  function inChip(e, chip) {
    if (chip === 'all') return true;
    if (chip === 'rec') return recommended().includes(e);
    return (CHIP_CATS[chip] || [chip]).includes(catOf(e));
  }
  const machineOf = (p) => byId((p && p.machine) || state.machine) || { slots: 2, has: [] };
  // Cartridge slots: the machine's external slots (+3 with a slot expander)
  // minus the game cartridge and every extension that takes a slot.
  function slots(m, entry, ids) {
    const list = ids.map(extById).filter(Boolean);
    const total = (m.slots === undefined ? 2 : m.slots) + list.reduce((a, e) => a + (e.adds ? e.adds - 1 : 0), 0);
    const cart = entry && entry.kind === 'ROM' ? 1 : 0;
    const used = cart + list.reduce((a, e) => a + e.slot, 0);
    return { total, used, free: total - used, cart };
  }
  // A disk game on a machine without a drive gets the first usable drive.
  function autoDisk(m, entry, ids) {
    if (!entry || entry.kind !== 'DSK' || (m.has || []).includes('fdc')) return null;
    if (ids.some((id) => USES[0].ids.includes(id) || /disk drive|disk interface/.test((extById(id) || {}).type || ''))) return null;
    return USES[0].ids.map(extById).find((e) => e && extOk(e)) || null;
  }
  async function profileExts(p, entry, machine) {
    await Promise.all([ready, extReady, loadRoms()]);
    const m = byId(machine) || { slots: 2, has: [] };
    const ids = ((p && p.ext) || []).filter((id) => { const e = extById(id); return e && extOk(e); });
    const d = autoDisk(m, entry, ids);
    if (d) ids.unshift(d.id);
    return ids;
  }

  let showNeedRom = false;
  function extSection(body, entry, p) {
    const box = h('div');
    body.append(label('확장기기'), box);
    // fill now when the data is in, so a redraw keeps the page height (and
    // the scroll position the back step restores)
    if (extLoaded && machinesLoaded && romSet) fillExt(box, entry, p);
    else { box.append(hint('불러오는 중…')); Promise.all([ready, extReady, loadRoms()]).then(() => fillExt(box, entry, p)); }
  }
  function setExt(entry, p, ids) { p.ext = ids.length ? ids : null; saveProfile(entry, p); redraw(); }
  function fillExt(box, entry, p) {
    box.textContent = '';
    const m = machineOf(p);
    const ids = (p.ext || []).filter(extById);
    const sl = slots(m, entry, ids);
    box.append(h('div', { class: 'row' }, '카트리지 슬롯',
      h('span', { class: 'sub ' + (sl.free < 0 ? 'bad' : '') }, sl.total + '개 중 ' + Math.max(sl.free, 0) + '개 남음' + (sl.cart ? ' (게임 카트 1)' : ''))));
    const ad = autoDisk(m, entry, ids);
    if (entry && entry.kind === 'DSK' && !(m.has || []).includes('fdc')) {
      box.append(hint(ad ? '이 기종엔 디스크 드라이브가 없어서, 실행할 때 ' + extLabel(ad) + '를 자동으로 넣습니다.'
        : '디스크 게임인데 이 기종엔 디스크 드라이브가 없고, 쓸 수 있는 외장 드라이브 ROM도 없습니다. 드라이브가 있는 기종을 고르거나 시스템 ROM을 가져오세요.'));
    }
    const needRom = [];
    for (const u of USES) {
      const built = u.has && (m.has || []).includes(u.has);
      const onId = ids.find((id) => u.ids.includes(id));
      const cands = u.ids.map(extById).filter(Boolean);
      const usable = cands.filter(extOk);
      let sub, cls = '', act;
      if (built) { sub = '기종에 내장'; cls = 'ok'; act = null; }
      else if (onId) { sub = extLabel(extById(onId)) + (extById(onId).slot ? ' · 슬롯 1' : ' · 슬롯 안 씀'); act = () => setExt(entry, p, ids.filter((x) => x !== onId)); }
      else if (!usable.length) { needRom.push(u); continue; }
      else if (usable[0].slot && sl.free < 1) { sub = '빈 슬롯 없음'; cls = 'bad'; act = null; }
      else { sub = (u.key === 'disk' && ad ? '자동으로 넣음 · ' : '') + extLabel(usable[0]); act = () => setExt(entry, p, ids.concat(usable[0].id)); }
      const sw = h('span', { class: 'switch' + (onId || built ? ' on' : '') + (act ? '' : ' off'), role: 'switch', 'aria-checked': onId || built ? 'true' : 'false' });
      box.append(h('button', { class: 'row rowbtn ext', disabled: !act, onclick: act || undefined },
        h('span', { class: 'grow' }, h('span', { class: 'name' }, u.name), h('span', { class: 'sub ' + cls }, sub)), sw));
      if (onId && usable.length > 1) {
        box.append(chips(usable.map((e) => [e.id, extLabel(e)]), onId, (v) => setExt(entry, p, ids.map((x) => (x === onId ? v : x)))));
      }
    }
    // Uses whose ROMs are missing: one folded row, opened in place.
    if (needRom.length) {
      box.append(h('button', { class: 'row rowbtn', 'aria-expanded': String(!!showNeedRom), onclick: () => { showNeedRom = !showNeedRom; redraw(); } },
        'ROM이 없어 못 쓰는 확장 ' + needRom.length + '개', h('span', { class: 'sub' }, showNeedRom ? '접기' : '보기 ›')));
      if (showNeedRom) for (const u of needRom) {
        box.append(h('button', { class: 'row rowbtn ext', onclick: () => openUse(u, entry, p) },
          h('span', { class: 'grow' }, h('span', { class: 'name' }, u.name), h('span', { class: 'sub bad' }, 'ROM 필요 ›'))));
      }
    }
    // extensions chosen from the full list that are not one of the uses
    const others = ids.filter((id) => !USES.some((u) => u.ids.includes(id)));
    for (const id of others) {
      const e = extById(id);
      box.append(h('button', { class: 'row rowbtn ext', onclick: () => openExt(e, entry, p) },
        h('span', { class: 'grow' }, h('span', { class: 'name' }, extLabel(e)), h('span', { class: 'sub ' + (extOk(e) ? '' : 'bad') }, (extOk(e) ? '' : 'ROM 필요 · ') + (e.slot ? '슬롯 1' : '슬롯 안 씀'))),
        h('span', { class: 'switch on', role: 'switch', 'aria-checked': 'true' })));
    }
    if (sl.free < 1 && !ids.includes('slotexpander')) {
      box.append(hint('빈 슬롯이 없습니다. 슬롯 확장기를 넣으면 슬롯 하나가 넷으로 늘어나고, 슬롯이 많은 기종을 골라도 됩니다.'),
        h('div', { class: 'seg' }, h('button', { onclick: () => setExt(entry, p, ids.concat('slotexpander')) }, '+ 슬롯 확장기'),
          h('button', { onclick: () => openPicker('이 게임의 기종', p.machine || state.machine, (id) => { p.machine = id === state.machine ? null : id; saveProfile(entry, p); noteRecent(id); }, { slots: sl.used + 1 }) }, '슬롯 많은 기종 ›')));
    }
    box.append(navRow('모든 확장기기', exts.length + '개', () => openExtList(entry, p)));
  }
  // A use whose models all need ROMs: list the models with their ROM state.
  function openUse(u, entry, p) {
    push(u.name, (body) => {
      body.append(hint(u.sub + '. 아래 기기 중 하나의 ROM을 가져오면 켤 수 있습니다. 파일 이름은 상관없고 내용(sha1)으로 찾습니다.'));
      for (const e of u.ids.map(extById).filter(Boolean)) body.append(extRow(e, entry, p));
    }, (foot) => foot.append(h('button', { class: 'primary', onclick: () => openBios() }, '시스템 ROM 가져오기')));
  }
  function extRow(e, entry, p) {
    const on = (p.ext || []).includes(e.id);
    const sub = [catName(catOf(e)), e.slot ? '슬롯 1' : '슬롯 안 씀', extOk(e) ? null : 'ROM 필요', on ? '켜짐' : null].filter(Boolean).join(' · ');
    return h('button', { class: 'item' + (on ? ' on' : ''), onclick: () => openExt(e, entry, p) },
      h('div', { class: 'thumb ' + (extOk(e) ? 'SYS' : 'NEED') }, e.slot ? 'CART' : 'I/O'),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, extLabel(e)), h('div', { class: 'sub' }, sub)));
  }
  const catName = (c) => (CAT.find(([k]) => (CHIP_CATS[k] || [k]).includes(c)) || ['', ''])[1];
  const extPick = { q: '', cat: 'rec' };
  function openExtList(entry, p) {
    extPick.q = ''; extPick.cat = 'rec';
    push('모든 확장기기', (body) => {
      const search = h('input', { type: 'search', placeholder: '이름 검색 (예: FM-PAC, SCC, IDE)', value: extPick.q });
      const list = h('div', { class: 'list' });
      const drawList = () => {
        list.textContent = '';
        const q = extPick.q.trim().toLowerCase();
        const items = exts.filter((e) => inChip(e, extPick.cat)
          && (!q || (extLabel(e) + ' ' + e.id + ' ' + e.type).toLowerCase().includes(q)));
        const on = items.filter((e) => (p.ext || []).includes(e.id));
        const ok = items.filter((e) => !on.includes(e) && extOk(e));
        const need = items.filter((e) => !on.includes(e) && !extOk(e));
        if (on.length) { list.append(label('이 게임에 켠 것 (' + on.length + ')')); on.forEach((e) => list.append(extRow(e, entry, p))); }
        list.append(label('바로 쓸 수 있음 (' + ok.length + ')')); ok.forEach((e) => list.append(extRow(e, entry, p)));
        if (need.length) { list.append(label('ROM 필요 (' + need.length + ')')); need.forEach((e) => list.append(extRow(e, entry, p))); }
      };
      search.oninput = () => { extPick.q = search.value; drawList(); };
      const counted = CAT.map(([k, l]) => [k, l + ' ' + exts.filter((e) => inChip(e, k)).length]);
      const row = chips(counted, extPick.cat, (v) => { extPick.cat = v; redraw(); });
      row.classList.add('scrollseg');
      body.append(h('label', { class: 'search' }, search), row, list);
      const on = row.querySelector('.on'); if (on) requestAnimationFrame(() => on.scrollIntoView({ inline: 'nearest', block: 'nearest' }));
      drawList();
    });
  }
  function openExt(e, entry, p) {
    push(extLabel(e), (body) => {
      body.append(h('div', { class: 'row' }, '종류', h('span', { class: 'sub' }, e.type || catName(catOf(e)))),
        e.mf ? h('div', { class: 'row' }, '제조사', h('span', { class: 'sub' }, e.mf + (e.year ? ' · ' + e.year : ''))) : '',
        h('div', { class: 'row' }, '카트리지 슬롯', h('span', { class: 'sub' }, e.adds ? '1개 써서 ' + e.adds + '개로 늘림' : e.slot ? '1개 씀' : '안 씀 (I/O 장치)')),
        h('div', { class: 'row' }, 'openMSX 이름', h('span', { class: 'sub' }, e.id)));
      if (e.roms.length) {
        body.append(label('필요한 ROM'));
        for (const [dev, shas] of e.roms) {
          const ok = romSet && shas.some((x) => romSet.has(x));
          body.append(h('div', { class: 'row' }, dev, h('span', { class: 'sub ' + (ok ? 'ok' : 'bad') }, ok ? '있음' : '없음')));
        }
      }
      const ids = p.ext || [];
      if (!ids.includes(e.id) && extOk(e) && e.slot && slots(machineOf(p), entry, ids).free < 1) body.append(hint('빈 카트리지 슬롯이 없습니다. 다른 확장기기를 빼거나 슬롯 확장기를 넣으세요.'));
    }, (foot) => {
      const ids = p.ext || [];
      if (ids.includes(e.id)) foot.append(h('button', { class: 'ghost wide', onclick: () => setExt(entry, p, ids.filter((x) => x !== e.id)) }, '이 게임에서 빼기'));
      else if (!extOk(e)) foot.append(h('button', { class: 'primary', onclick: () => openBios() }, '시스템 ROM 가져오기'));
      else if (e.slot && slots(machineOf(p), entry, ids).free < 1) foot.append(h('button', { class: 'primary', disabled: true }, '빈 슬롯 없음'));
      else foot.append(h('button', { class: 'primary', onclick: () => { setExt(entry, p, ids.concat(e.id)); Nav.back(); } }, '이 게임에 넣기'));
    });
  }

  // ---------- performance (last run was slow) ----------
  // perf_report: what the game screen measured on this device (filesDir/perf/<game>.json).
  const perfCache = {};
  const gameKey = (entry) => (entry ? entry.name : '').replace(/\.[^.]*$/, '').replace(/[^A-Za-z0-9가-힣_-]+/g, '_').slice(0, 40) || 'msx';
  function powerSection(body, entry, p) {
    const key = gameKey(entry);
    const box = h('div');
    body.append(label('절전 모드'), box);
    const fill = (perf) => {
      box.textContent = '';
      if (perf && perf.slow) {
        let r = Number(perf.ratio); if (r > 0 && r <= 1.5) r *= 100;
        box.append(h('div', { class: 'reason' }, '지난번 이 기기에서 느렸어요' + (r ? ' · 평균 속도 ' + Math.round(r) + '%' : '') + (p.power === 'on' ? '' : ' · 절전 모드로 시작하면 나아질 수 있습니다')));
      }
      box.append(chips([['', '기본값'], ['on', '절전 모드로 시작'], ['off', '끔']], p.power || '', (v) => { p.power = v; saveProfile(entry, p); redraw(); }),
        hint('그리기 정확도와 소리 품질을 낮추고 프레임을 건너뜁니다. 게임 중에는 속도 › 느린 기기용에서 바꿉니다.'));
    };
    if (key in perfCache) { fill(perfCache[key]); return; }
    fill(null);
    const invoke = window.__TAURI__ ? window.__TAURI__.core.invoke : null;
    if (!invoke) return;
    invoke('perf_report', { game: key }).then((r) => { perfCache[key] = r || null; if (r && r.slow) redraw(); }).catch(() => { perfCache[key] = null; });
  }

  // ---------- machine picker ----------
  const pick = { q: '', gen: 'all', region: 'all', showNeed: false };
  function openPicker(title, current, onPicked, need) {
    pick.q = ''; pick.showNeed = false; pick.minSlots = need && need.slots ? need.slots : 0;
    const base = Nav.depth();
    const onPick = (id) => { onPicked(id); Nav.back(Nav.depth() - base); };
    push(title, (body) => { body.append(h('p', { class: 'hint' }, '불러오는 중…')); });
    Promise.all([ready, loadRoms()]).then(() => replaceTop(title, (body) => fillPicker(body, current, onPick)));
  }
  function machineRow(m, current, onPick) {
    const st = status(m);
    const sub = [m.type.replace('MSXturboR', 'turbo R'), REGION_NAME[regionOf(m.region)], m.year].filter(Boolean).join(' · ')
      + (st.usable ? '' : ' · ROM ' + st.missing.length + '개 필요') + (pick.minSlots ? ' · 슬롯 ' + (m.slots || 0) : '');
    return h('button', { class: 'item' + (m.id === current ? ' on' : ''), onclick: () => openMachine(m, onPick) },
      h('div', { class: 'thumb ' + (st.usable ? 'SYS' : 'NEED') }, m.type === 'MSX' ? 'MSX1' : m.type.replace('MSXturboR', 'tR')),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, machineLabel(m.id)), h('div', { class: 'sub' }, sub)),
      m.id === current ? h('span', { class: 'sub' }, '사용 중') : null);
  }
  function fillPicker(body, current, onPick) {
    const search = h('input', { type: 'search', placeholder: '기종 이름 검색 (예: FS-A1GT, HB-F1XD)', value: pick.q });
    const list = h('div', { class: 'list' });
    const drawList = () => {
      list.textContent = '';
      const q = pick.q.trim().toLowerCase();
      const match = (m) => (pick.gen === 'all' || m.type === pick.gen) && (pick.region === 'all' || regionOf(m.region) === pick.region)
        && (!pick.minSlots || (m.slots || 0) >= pick.minSlots)
        && (!q || machineLabel(m.id).toLowerCase().includes(q) || m.id.toLowerCase().includes(q));
      const items = machines.filter(match);
      const rec = recent().map(byId).filter((m) => m && match(m));
      const usable = items.filter((m) => status(m).usable).sort(order);
      const need = items.filter((m) => !status(m).usable);
      if (rec.length && !q) { list.append(label('최근')); rec.forEach((m) => list.append(machineRow(m, current, onPick))); }
      list.append(label('사용 가능 (' + usable.length + ')'));
      usable.forEach((m) => list.append(machineRow(m, current, onPick)));
      if (need.length) {
        list.append(h('button', { class: 'row rowbtn', onclick: () => { pick.showNeed = !pick.showNeed; drawList(); } },
          'BIOS 필요 (' + need.length + ')', h('span', { class: 'sub' }, pick.showNeed ? '접기' : '펼치기')));
        if (pick.showNeed) need.slice(0, 120).forEach((m) => list.append(machineRow(m, current, onPick)));
      }
    };
    search.oninput = () => { pick.q = search.value; drawList(); };
    body.append(h('label', { class: 'search' }, search),
      // (DOM append writes a null child as the text "null": spread instead)
      ...(pick.minSlots ? [h('div', { class: 'seg' }, h('button', { class: 'on', onclick: () => { pick.minSlots = 0; redraw(); } }, '카트리지 슬롯 ' + pick.minSlots + '개 이상 ✕'))] : []),
      chips(GEN, pick.gen, (v) => { pick.gen = v; redraw(); }),
      chips(REGION, pick.region, (v) => { pick.region = v; redraw(); }),
      list);
    drawList();
  }
  function openMachine(m, onPick) {
    let st = status(m);
    push(machineLabel(m.id), (body) => {
      st = status(m);
      body.append(h('div', { class: 'row' }, '세대', h('span', { class: 'sub' }, m.type.replace('MSXturboR', 'MSX turbo R'))),
        h('div', { class: 'row' }, '지역', h('span', { class: 'sub' }, REGION_NAME[regionOf(m.region)] + (m.region ? ' (' + m.region + ')' : ''))),
        ...(m.year ? [h('div', { class: 'row' }, '출시', h('span', { class: 'sub' }, m.year))] : []),
        h('div', { class: 'row' }, 'openMSX 이름', h('span', { class: 'sub' }, m.id)));
      if (!m.roms.length) body.append(hint('C-BIOS는 openMSX에 들어 있는 무료 BIOS입니다. ROM 없이 바로 켜지지만 BASIC과 디스크 BIOS는 없습니다.'));
      else {
        body.append(label('필요한 시스템 ROM'));
        for (const [dev, shas] of m.roms) {
          const ok = romSet && shas.some((s) => romSet.has(s));
          body.append(h('div', { class: 'row' }, dev, h('span', { class: 'sub ' + (ok ? 'ok' : 'bad') }, ok ? '있음' : '없음')));
        }
        if (!st.usable) body.append(hint('없는 ROM은 직접 가진 기기에서 덤프한 파일을 가져와야 합니다. 파일 이름은 상관없고 내용(sha1)으로 찾습니다.'));
      }
    }, (foot) => {
      if (st.usable) foot.append(h('button', { class: 'primary', onclick: () => onPick(m.id) }, '이 기종 사용'));
      else foot.append(h('button', { class: 'primary', onclick: () => openBios() }, '시스템 ROM 가져오기'));
    });
  }

  // ---------- settings screen rows ----------
  function renderSettings() {
    el('defaultMachineName').textContent = machineLabel(state.machine) + ' ›';
    const box = el('recentMachines'); box.textContent = '';
    usableReal().then((ok) => {
      box.textContent = '';
      const ids = recent().slice(0, 4);
      for (const m of representatives(ok, 6)) if (ids.length < 6 && !ids.includes(m.id)) ids.push(m.id);
      for (const id of ids) box.append(h('button', { class: id === state.machine ? 'on' : '', onclick: () => setDefault(id) }, machineLabel(id)));
      const real = machines.filter((m) => m.roms.length);
      el('romStatusLine').textContent = '작동 ' + ok.length + ' / ' + real.length + ' ›';
    });
  }
  function setDefault(id) { state.machine = id; localStorage.setItem('machine', id); noteRecent(id); renderSettings(); }
  el('toDefaultMachine').onclick = () => openPicker('기본 기종', state.machine, (id) => { setDefault(id); });
  el('toRomStatus').onclick = () => {
    push('BIOS·ROM 상태', (body) => body.append(hint('확인하는 중…')));
    loadRoms(true).then(() => ready).then(() => replaceTop('BIOS·ROM 상태', (body) => {
      const real = machines.filter((m) => m.roms.length);
      const ok = real.filter((m) => status(m).usable);
      body.append(h('div', { class: 'bignum' }, ok.length + ' / ' + real.length), hint('실기 기종 중 지금 켤 수 있는 수입니다. share/systemroms 파일 ' + romCount + '개를 확인했습니다. C-BIOS 기종 4개는 항상 켜집니다.'));
      body.append(h('div', { class: 'stack' }, h('button', { class: 'primary', onclick: () => openBios() }, '시스템 ROM 가져오기'),
        h('button', { class: 'ghost wide', onclick: () => openPicker('기종 둘러보기', state.machine, (id) => setDefault(id)) }, '기종별로 보기')));
      if (ok.length) { body.append(label('켤 수 있는 실기 기종')); ok.forEach((m) => body.append(h('div', { class: 'row' }, machineLabel(m.id), h('span', { class: 'sub' }, m.type)))); }
    }));
  };

  // ---------- info & help ----------
  const FAQ = [
    ['검은 화면이거나 "BIOS 없음"이 떠요', '실기 기종은 시스템 ROM이 있어야 켜집니다. 설정 › BIOS·ROM 상태에서 가져오거나, 게임의 기종을 C-BIOS로 바꾸세요.', ['BIOS·ROM 상태', () => el('toRomStatus').onclick()]],
    ['게임이 안 돌거나 화면이 깨져요', '게임마다 맞는 세대가 있습니다(MSX2 게임은 MSX1에서 안 돎). 라이브러리에서 게임 옆 ⋮ 버튼을 눌러 기종을 바꿔 보세요. 디스크 게임은 디스크 드라이브가 있는 기종이 필요합니다. 카트리지 게임이 깨지면 게임 메뉴 › 미디어에서 카트리지를 길게 눌러 매퍼를 바꿔 보세요.', ['기본 기종 바꾸기', () => el('toDefaultMachine').onclick()]],
    ['방금 받은 게임을 하고 싶어요', '라이브러리 맨 위 "파일 열기"를 눌러 Downloads 등에서 파일을 고르면 OmniMSX 폴더로 복사한 뒤 바로 실행합니다. zip도 됩니다. 다른 앱에서 "OmniMSX로 실행"이나 공유를 골라도 됩니다.', ['파일 열기', () => openFile()]],
    ['조이패드와 키보드는 어디 있나요', '게임 화면을 세로로 들면 아래에, 가로면 양옆에 화면 조이패드가 있습니다. 윗줄에 F1~F5·STOP·ESC·RET, "⌨ 키보드"를 누르면 MSX 키보드 전체가 나옵니다. 키보드 맨 위 "▼ 키보드 닫기"나 휴대폰 뒤로 버튼으로 넣습니다. 숨기거나 바꾸려면 ☰ 메뉴 › 입력.', null],
    ['라이브러리로 돌아가려면', '게임 화면 오른쪽 위 "메뉴"를 누른 뒤 위쪽의 "라이브러리" 버튼을 누르세요. 나가기 전에 자동 저장되고, 다음에 "이어하기"로 이어집니다.', null],
    ['길게 누르기', '버튼을 잠깐 누르고 있으면 관련 버튼이 바로 옆에 나옵니다. 손을 떼지 말고 그쪽으로 밀어서 떼면 실행되고, 다른 곳에서 떼면 취소됩니다. 게임 목록에서는 시작·이어하기·다른 기종에서 시작, 게임 화면의 메뉴 버튼은 빠른 저장·불러오기·되감기, F1~F5는 F6~F10, STOP은 CTRL+STOP입니다.', null],
    ['화면을 세로·가로로 바꾸려면', '게임 화면 오른쪽 위 "회전"을 누르면 바로 바뀝니다. 휴대폰을 돌리는 대로 따라가게 하려면 설정 › 게임 화면에서 "자동"을 고르세요.', ['설정 › 게임 화면', () => { el('toSettings').onclick(); requestAnimationFrame(() => el('orientation').scrollIntoView({ block: 'center' })); }]],
    ['디스크 2번을 넣으라고 해요', '게임 메뉴 › 미디어 맨 위 "디스크 세트" 칩을 누르면 바로 바뀝니다. 파일 이름이 game-1.dsk, game-2.dsk처럼 이어져 있어야 묶입니다.', null],
    ['저장은 어떻게 하나요', '게임 메뉴 › 게임 탭의 빠른 저장을 쓰세요. 앱을 벗어나거나 메뉴를 열 때도 자동 저장되고, 라이브러리의 "이어하기"로 이어집니다.', null],
  ];
  // Each row opens its notice (offline copies in dist/licenses/).
  const LICENSES = [
    ['OmniMSX', 'GPL-2.0 · openMSX를 포함하므로 앱 전체가 GPL. 소스: github.com/muhanpong/omnimsx', 'GPL-2.0.txt'],
    ['openMSX', 'GPL-2.0 · openmsx.org · 소스: github.com/openMSX/openMSX', 'GPL-2.0.txt'],
    ['C-BIOS', 'BSD 2조항 · cbios.github.io', 'cbios.txt'],
    ['SDL3', 'zlib', 'SDL3-zlib.txt'],
    ['Dear ImGui', 'MIT', 'imgui-MIT.txt'],
    ['Tauri', 'MIT / Apache-2.0', 'tauri-MIT.txt', 'Apache-2.0.txt'],
    ['zlib', 'zlib', 'zlib.txt'],
    ['libpng', 'libpng 라이선스', 'libpng.txt'],
    ['FreeType', 'FTL', 'freetype-FTL.txt'],
    ['Ogg · Vorbis · Theora', 'BSD 3조항', 'ogg-BSD.txt', 'vorbis-BSD.txt', 'theora-BSD.txt'],
    ['Tcl', 'Tcl 라이선스 (BSD 계열)', 'tcl.txt'],
  ];
  const LINKS = [['openMSX.org', 'https://openmsx.org/'], ['OmniMSX GitHub', 'https://github.com/muhanpong/omnimsx'], ['문제 신고', 'https://github.com/muhanpong/omnimsx/issues']];
  function openLicense(row) {
    const [name, line, ...files] = row;
    push(name + ' 라이선스', (body) => {
      body.append(h('p', { class: 'hint' }, line));
      for (const f of files) {
        const pre = h('pre', { class: 'diag license' }, '읽는 중…');
        body.append(pre);
        fetch('licenses/' + f).then((r) => r.text()).then((t) => { pre.textContent = t; }).catch(() => { pre.textContent = '고지문을 읽지 못했습니다.'; });
      }
    });
  }
  // "0.19.4 (abc1234, 2026-12-12)": version from tauri.conf.json, build stamp from build.rs.
  async function versionText() {
    try {
      const b = await invoke('build_info');
      return b.version + ' (' + b.sha + ', ' + b.date + ')';
    } catch (e) {
      try { return await window.__TAURI__.app.getVersion(); } catch (e2) { return '?'; }
    }
  }
  async function diagnostics() {
    const ver = await versionText();
    await Promise.all([ready, loadRoms()]);
    let d = {};
    if (invoke) { try { d = await invoke('diagnostics'); } catch (e) { d = {}; } }
    const real = machines.filter((m) => m.roms.length);
    const prof = state.last && state.last.entry ? profileFor(state.last.entry) : {};
    return [
      'OmniMSX ' + ver,
      'Android: ' + (d.android || '?') + ' · ' + (d.device || '?') + ' · ' + (d.abi || '?'),
      'GPU: ' + (d.gl || '?'),
      (d.session || 'openMSX: (아직 게임을 실행하지 않음)\n').trim(),
      'Profile extensions: ' + (((prof && prof.ext) || []).join(', ') || '-'),
      'Default machine: ' + state.machine,
      'System ROMs: ' + romCount + ' files, ' + real.filter((m) => status(m).usable).length + '/' + real.length + ' machines usable',
      'System ROM sha1: ' + (romSet ? [...romSet].slice(0, 40).join(' ') : '-'),
      'Last launch error: ' + (localStorage.getItem('lastError') || '-').replace(/(\/[^\s"':]+)+/g, '<경로>'),
      'Last openMSX messages:', d.log || '-',
    ].join('\n');
  }
  // Several MSX files out of one zip ("open with"/share): pick one. Disks of
  // one set become a single row that starts with disk 1; the rest are in the
  // game menu's 미디어 tab as "디스크 2, 3" chips.
  const setStem = (n) => n.replace(/\.[^.]*$/, '').toLowerCase()
    .replace(/[\s_-]*[\[(]?\s*(disk|disc|side|d)?\s*[\s_-]*([0-9]+|[a-d])\s*(of\s*[0-9]+)?[\])]?$/i, '').trim();
  // ⓘ: a row whose explanation opens right under it (no tooltip, no popover).
  function infoRow(title, text) {
    const box = h('div');
    const more = h('p', { class: 'answer' }, text); more.hidden = true;
    const b = h('button', { class: 'info', 'aria-label': title + ' 설명', 'aria-expanded': 'false', onclick: () => { more.hidden = !more.hidden; b.setAttribute('aria-expanded', String(!more.hidden)); } }, 'ⓘ');
    box.append(h('div', { class: 'row' }, h('span', { class: 'sub' }, title), b), more);
    return box;
  }
  // Files from another app, not in the library yet (only a link is kept):
  // keep them in the library (share/software/roms, disks, tapes; the
  // recommended choice) or play them from where they are. Ticking "앞으로
  // 항상 라이브러리에 보관" stops the question (설정 › 다른 앱에서 연 파일).
  function askKeep(list, done, lead) {
    let always = false;
    const decide = async (keep) => {
      let out = list;
      try {
        if (keep && always) await invoke('received_files', { mode: 'keep' });
        if (keep) {
          const r = await invoke('received_files', { keep: list.map((e) => e.path), kinds: list.map((e) => e.kind) });
          out = list.map((e, i) => ({ ...e, path: (r.paths && r.paths[i]) || e.path }));
        }
      } catch (e) { /* play it from where it is */ }
      done(out, keep);
    };
    push('받은 파일', (body) => {
      body.append(hint(lead || '다른 앱에서 연 파일입니다. 라이브러리에 보관하면 원본이 지워져도 계속 할 수 있습니다.'));
      for (const e of list.slice(0, 6)) {
        body.append(h('div', { class: 'row' }, h('div', { class: 'thumb ' + e.kind }, e.kind), h('div', { class: 'grow' }, h('div', { class: 'name' }, e.name))));
      }
      if (list.length > 6) body.append(hint('외 ' + (list.length - 6) + '개'));
      const one = list.length === 1;
      const box = h('input', { type: 'checkbox', id: 'alwaysKeep' });
      box.onchange = () => { always = box.checked; };
      body.append(h('div', { class: 'stack' },
        h('button', { class: 'primary', onclick: () => decide(true) }, one ? '라이브러리에 보관하고 시작 (추천)' : '라이브러리에 보관 (추천)'),
        h('label', { class: 'row check', for: 'alwaysKeep' }, box, h('span', { class: 'grow' }, '앞으로 항상 라이브러리에 보관 (묻지 않기)')),
        h('button', { class: 'ghost wide', onclick: () => decide(false) }, one ? '보관하지 않고 시작' : '보관하지 않고 쓰기')),
        hint('보관하면 OmniMSX/share/software 아래 roms·disks·tapes 폴더에 종류별로 복사됩니다. 보관하지 않으면 복사하지 않고 원래 파일을 가리키는 링크만 남겨 라이브러리에 "바깥 파일"로 보여 줍니다. 원본이 지워지면 다시 고르거나 목록에서 뺄 수 있습니다.'));
    });
  }

  function openReceived(list, kept, replace, note) {
    (replace ? replaceTop : push)('받은 파일 ' + list.length + '개', (body) => {
      if (note) body.append(h('div', { class: 'row' }, h('span', { class: 'sub' }, note)));
      body.append(h('p', { class: 'hint' }, kept === false ? '원래 파일을 그대로 씁니다. 시작할 것을 고르세요.' : note ? '라이브러리에 넣었습니다. 시작할 것을 고르세요.' : 'zip 안의 파일을 라이브러리에 풀어 두었습니다. 시작할 것을 고르세요.'));
      const sets = new Map();
      for (const e of list) {
        const k = e.kind === 'DSK' ? 'DSK:' + setStem(e.name) : e.path;
        if (!sets.has(k)) sets.set(k, []);
        sets.get(k).push(e);
      }
      for (const group of sets.values()) {
        group.sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
        const e = group[0];
        const sub = group.length > 1 ? '디스크 ' + group.length + '장 · 1장째로 시작, 나머지는 게임 메뉴 › 미디어' : e.kind;
        body.append(h('button', { class: 'row rowbtn', onclick: () => launch(e) },
          h('div', { class: 'thumb ' + e.kind }, e.kind), h('div', { class: 'grow' }, h('div', { class: 'name' }, group.length > 1 ? setStem(e.name) || e.name : e.name), h('div', { class: 'sub' }, sub)),
          h('span', { class: 'sub' }, '▶')));
      }
    });
  }

  function openHelp() {
    const open = new Set();
    push('정보·도움말', (body) => {
      body.append(label('자주 막히는 문제'));
      FAQ.forEach(([q, a, act], i) => {
        body.append(h('button', { class: 'row rowbtn', 'aria-expanded': open.has(i) ? 'true' : 'false', onclick: () => { open.has(i) ? open.delete(i) : open.add(i); redraw(); } },
          q, h('span', { class: 'sub' }, open.has(i) ? '−' : '+')));
        if (open.has(i)) {
          body.append(h('p', { class: 'answer' }, a));
          if (act) body.append(h('div', { class: 'seg' }, h('button', { onclick: act[1] }, act[0])));
        }
      });
      const verSub = h('span', { class: 'sub' }, '…');
      body.append(label('버전'), h('div', { class: 'row' }, 'OmniMSX', verSub));
      versionText().then((t) => { verSub.textContent = t; });
      body.append(label('진단 정보'));
      const pre = h('pre', { class: 'diag' }, '읽는 중…');
      const copy = h('button', { class: 'ghost wide', onclick: async () => {
        try { await navigator.clipboard.writeText(pre.textContent); copy.textContent = '복사했습니다'; }
        catch (e) { copy.textContent = '복사하지 못했습니다. 위 글을 길게 눌러 복사하세요'; }
      } }, '진단 정보 복사');
      body.append(infoRow('문제를 알릴 때 붙여 넣을 정보', '파일 경로와 이름은 넣지 않고, 시스템 ROM은 sha1만 넣습니다. 마지막으로 실행한 게임의 openMSX 버전·기종·확장과 마지막 메시지가 들어갑니다.'), pre, h('div', { class: 'stack' }, copy));
      diagnostics().then((t) => { pre.textContent = t; });
      body.append(label('라이선스'));
      for (const row of LICENSES) body.append(h('button', { class: 'row rowbtn', onclick: () => openLicense(row) }, row[0], h('span', { class: 'sub' }, row[1].split(' · ')[0] + ' ›')));
      body.append(label('링크'), h('div', { class: 'seg' }, ...LINKS.map(([t, u]) => h('button', { onclick: () => { if (invoke) invoke('open_url', { url: u }).catch(() => {}); } }, t))));
    });
  }
  el('toHelp').onclick = openHelp;

  // BIOS import: snapshot what was usable before, re-read share/systemroms
  // after, and list the machines that became usable (turbo R first).
  async function beforeImport() { return new Set((await usableReal()).map((m) => m.id)); }
  async function afterImport(before, box) {
    const now = await usableReal(true);
    const fresh = now.filter((m) => !before.has(m.id));
    box.textContent = '';
    if (!fresh.length) { box.append(h('div', { class: 'sub' }, '새로 쓸 수 있게 된 기종은 없습니다. 지금 쓸 수 있는 실기 기종 ' + now.length + '개.')); return; }
    const gen = {}; for (const m of fresh) gen[m.type] = (gen[m.type] || 0) + 1;
    const genText = ['MSXturboR', 'MSX2+', 'MSX2', 'MSX'].filter((t) => gen[t]).map((t) => t.replace('MSXturboR', 'turbo R').replace(/^MSX$/, 'MSX1') + ' ' + gen[t]).join(' · ');
    box.append(h('div', { class: 'title' }, '새로 쓸 수 있게 된 기종 ' + fresh.length + '개'), h('div', { class: 'sub' }, genText),
      h('div', { class: 'sub' }, '눌러서 기본 기종으로 정하기'));
    const seg = h('div', { class: 'seg flush' });
    for (const m of representatives(fresh, 6)) seg.append(h('button', { class: m.id === state.machine ? 'on' : '', onclick: () => { setDefault(m.id); afterImportRedraw(); } }, machineLabel(m.id)));
    box.append(seg, h('button', { class: 'ghost wide', onclick: () => openPicker('기종 고르기', state.machine, (id) => setDefault(id)) }, '전체 기종 보기'));
    function afterImportRedraw() { for (const b of seg.children) b.className = b.textContent === machineLabel(state.machine) ? 'on' : ''; }
  }

  // ---------- an existing openMSX folder (desktop) ----------
  // One page: what was found, a chip row per kind (연결 / 복사 / 안 함),
  // then 적용. Link = used from where it is; nothing is written there.
  const LINK_OPTS = [['link', '연결'], ['copy', '복사'], ['off', '안 함']];
  const SAVE_OPTS = [['copy', '복사'], ['off', '안 함']];
  async function openLink() {
    let st = {};
    try { st = await invoke('openmsx_link', {}); } catch (e) { st = { found: false }; }
    if (!st.found) { push('기존 openMSX 폴더', (body) => body.append(hint('openMSX 폴더(Windows: 문서\\openMSX, Linux: ~/.openMSX)를 찾지 못했습니다.'))); return; }
    const pick = { bios: st.bios, games: st.games, saves: st.saves };
    let result = null;
    const c = st.counts || {};
    const fill = (body) => {
      body.append(h('div', { class: 'row' }, h('span', { class: 'sub' }, st.path)));
      if (st.missing) {
        body.append(hint('이 폴더를 찾을 수 없습니다. 옮겼거나 외장 드라이브를 뺐을 수 있습니다. 다시 꽂으면 그대로 이어서 쓰고, 연결을 끊으면 OmniMSX 폴더의 파일만 씁니다.'));
      } else {
        body.append(hint('시스템 ROM ' + (c.bios || 0) + '개 · 게임 ' + (c.games || 0) + '개 · 저장 상태 ' + (c.saves || 0) + '개'));
        const sect = (title, key, opts) => {
          body.append(label(title));
          body.append(chips(opts, pick[key], (v) => { pick[key] = v; redraw(); }));
        };
        sect('시스템 ROM (BIOS)', 'bios', LINK_OPTS);
        sect('게임 (share/software)', 'games', LINK_OPTS);
        sect('저장 상태', 'saves', SAVE_OPTS);
        body.append(infoRow('연결과 복사는 어떻게 다른가요', '연결: 복사하지 않고 openMSX 폴더의 파일을 그대로 씁니다. 공간을 더 쓰지 않고, openMSX에 새로 넣은 파일도 바로 보입니다. 복사: OmniMSX 폴더로 복사합니다(같은 파일은 건너뜀). 저장 상태는 이어하기·자동 저장과 섞이지 않도록 복사만 합니다. 어느 쪽이든 openMSX 폴더에는 아무것도 쓰지 않고, openMSX 설정(settings.xml)도 가져오지 않습니다.'));
      }
      if (result) body.append(h('p', { class: 'result', role: 'status' }, result));
    };
    const foot = (f) => {
      if (!st.missing) f.append(h('button', { class: 'primary', onclick: apply }, st.chosen ? '바꾼 대로 적용' : '적용'));
      if (st.chosen) f.append(h('button', { class: 'ghost', onclick: unlink }, '연결 끊기'));
    };
    async function apply() {
      result = '적용하는 중… 복사할 파일이 많으면 조금 걸립니다.'; redraw();
      try {
        const r = await invoke('openmsx_link', { action: 'apply', path: st.path, bios: pick.bios, games: pick.games, saves: pick.saves });
        const parts = [];
        const say = (name, how, x) => {
          if (how === 'link') parts.push(name + ' 연결');
          else if (x) parts.push(name + ' ' + x.copied + '개 복사' + (x.skipped ? ' (같은 파일 ' + x.skipped + '개 건너뜀)' : ''));
        };
        say('시스템 ROM', pick.bios, r.bios); say('게임', pick.games, r.games); say('저장 상태', pick.saves, r.saves);
        result = (parts.join(' · ') || '바뀐 것 없음') + '.';
        st.chosen = true;
        romSet = null;
        if (window.refresh) await window.refresh();
      } catch (e) { result = '적용하지 못했습니다: ' + e; }
      redraw();
    }
    async function unlink() {
      try { st = await invoke('openmsx_link', { action: 'unlink' }); } catch (e) { /* keep */ }
      st.chosen = false; result = '연결을 끊었습니다. 복사한 파일은 OmniMSX 폴더에 그대로 있습니다.';
      romSet = null;
      if (window.refresh) await window.refresh();
      redraw();
    }
    push('기존 openMSX 폴더', fill, foot);
  }

  return { openLink, openReceived, askKeep, replaceTop, saveProfile, machineLabel, recentMachines: () => recent(), profileFor, profileCommands, profileExts, openGame, renderSettings, noteRecent, beforeImport, afterImport, usableReal, redraw };
})();
window.Pages = Pages;
