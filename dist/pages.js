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
    { id: 'C-BIOS_MSX1', mf: 'C-BIOS', code: 'MSX1', type: 'MSX', region: 'int', year: '', roms: [] },
    { id: 'C-BIOS_MSX2', mf: 'C-BIOS', code: 'MSX2', type: 'MSX2', region: 'int', year: '', roms: [] },
    { id: 'C-BIOS_MSX2+', mf: 'C-BIOS', code: 'MSX2+', type: 'MSX2+', region: 'int', year: '', roms: [] },
    { id: 'C-BIOS_MSX2+_JP', mf: 'C-BIOS', code: 'MSX2+ 일본판', type: 'MSX2+', region: 'jp', year: '', roms: [] },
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
    if (p.machine) noteRecent(p.machine);
    return c.map((x) => `catch {${x}}`);
  }

  // ---------- page stack ----------
  const stack = [];
  let returnTo = 'library';
  function push(title, fill, foot) {
    if (!stack.length) returnTo = currentScreen();
    stack.push({ title, fill, foot });
    draw();
  }
  function replaceTop(title, fill, foot) { stack[stack.length - 1] = { title, fill, foot }; draw(); }
  function pop() {
    stack.pop();
    if (stack.length) draw();
    else { show(returnTo); if (returnTo === 'settings') renderSettings(); if (returnTo === 'library') renderList(); }
  }
  function redraw() { if (stack.length) draw(); }
  function currentScreen() { return ['library', 'settings', 'bios', 'page'].find((s) => !el(s).hidden) || 'library'; }
  function draw() {
    const top = stack[stack.length - 1];
    el('pageTitle').textContent = top.title;
    const body = el('pageBody'); body.textContent = ''; top.fill(body);
    const foot = el('pageFoot'); foot.textContent = '';
    foot.hidden = !top.foot; if (top.foot) top.foot(foot);
    show('page'); window.scrollTo(0, 0);
  }
  el('pageBack').onclick = pop;

  const label = (t) => h('h2', { class: 'label' }, t);
  const hint = (t) => h('p', { class: 'hint' }, t);
  function chips(options, current, onpick) {
    const seg = h('div', { class: 'seg' });
    for (const [v, l] of options) seg.append(h('button', { class: String(v) === String(current) ? 'on' : '', onclick: () => onpick(v) }, l));
    return seg;
  }
  const navRow = (text, sub, onclick) => h('button', { class: 'row rowbtn', onclick }, text, h('span', { class: 'sub' }, (sub ? sub + ' ' : '') + '›'));

  // ---------- game page ----------
  function openGame(entry) {
    push(entry.name, (body) => {
      const p = profileFor(entry);
      const def = state.machine;
      body.append(h('div', { class: 'gamehead' }, h('div', { class: 'thumb big ' + entry.kind }, entry.kind),
        h('div', { class: 'grow' }, h('div', { class: 'title' }, entry.name), h('div', { class: 'sub' }, machineLabel(p.machine || def) + (p.machine ? '' : ' (기본 기종)')))));

      body.append(label('기종'));
      const opts = [['', '기본 (' + machineLabel(def) + ')']];
      for (const id of recent()) if (id !== def && opts.length < 4) opts.push([id, machineLabel(id)]);
      if (p.machine && !opts.some(([v]) => v === p.machine)) opts.push([p.machine, machineLabel(p.machine)]);
      body.append(chips(opts, p.machine || '', (v) => { p.machine = v || null; saveProfile(entry, p); redraw(); }),
        navRow('다른 기종 고르기', '', () => openPicker('이 게임의 기종', p.machine || def, (id) => {
          p.machine = id === def ? null : id; saveProfile(entry, p); noteRecent(id); pop();
        })));

      body.append(label('화면 스타일'),
        chips([['', '기본값'], ['pixel', '픽셀'], ['crt', 'CRT'], ['tv', 'TV'], ['smooth', '부드럽게']], p.video || '', (v) => { p.video = v; saveProfile(entry, p); redraw(); }));
      body.append(label('되감기 기록'),
        chips([['', '기본값'], ['on', '켬'], ['off', '끔']], p.reverse || '', (v) => { p.reverse = v; saveProfile(entry, p); redraw(); }));
      body.append(label('CPU 클럭'),
        chips(CLOCK, p.clock || '', (v) => { p.clock = v; saveProfile(entry, p); redraw(); }),
        hint('기본 3.58MHz보다 빠르게 하면 느린 게임이 부드러워지지만, 음악 속도나 타이밍이 틀어지는 게임도 있습니다.'));
      if (Object.keys(p).length) {
        body.append(h('div', { class: 'stack' }, h('button', { class: 'ghost wide', onclick: () => { saveProfile(entry, {}); redraw(); } }, '이 게임 설정 지우기')));
      }
    }, (foot) => {
      foot.append(h('button', { class: 'primary', onclick: () => { stack.length = 0; launch(entry); show('library'); } }, '▶ 시작'));
    });
  }

  // ---------- machine picker ----------
  const pick = { q: '', gen: 'all', region: 'all', showNeed: false };
  function openPicker(title, current, onPick) {
    pick.q = ''; pick.showNeed = false;
    push(title, (body) => { body.append(h('p', { class: 'hint' }, '불러오는 중…')); });
    Promise.all([ready, loadRoms()]).then(() => replaceTop(title, (body) => fillPicker(body, current, onPick)));
  }
  function machineRow(m, current, onPick) {
    const st = status(m);
    const sub = [m.type.replace('MSXturboR', 'turbo R'), REGION_NAME[regionOf(m.region)], m.year].filter(Boolean).join(' · ')
      + (st.usable ? '' : ' · ROM ' + st.missing.length + '개 필요');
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
      chips(GEN, pick.gen, (v) => { pick.gen = v; redraw(); }),
      chips(REGION, pick.region, (v) => { pick.region = v; redraw(); }),
      list);
    drawList();
  }
  function openMachine(m, onPick) {
    const st = status(m);
    push(machineLabel(m.id), (body) => {
      body.append(h('div', { class: 'row' }, '세대', h('span', { class: 'sub' }, m.type.replace('MSXturboR', 'MSX turbo R'))),
        h('div', { class: 'row' }, '지역', h('span', { class: 'sub' }, REGION_NAME[regionOf(m.region)] + (m.region ? ' (' + m.region + ')' : ''))),
        m.year ? h('div', { class: 'row' }, '출시', h('span', { class: 'sub' }, m.year)) : null,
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
      if (st.usable) foot.append(h('button', { class: 'primary', onclick: () => { pop(); onPick(m.id); } }, '이 기종 사용'));
      else foot.append(h('button', { class: 'primary', onclick: () => { stack.length = 0; openBios(); } }, '시스템 ROM 가져오기'));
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
      body.append(h('div', { class: 'stack' }, h('button', { class: 'primary', onclick: () => { stack.length = 0; openBios(); } }, '시스템 ROM 가져오기'),
        h('button', { class: 'ghost wide', onclick: () => openPicker('기종 둘러보기', state.machine, (id) => setDefault(id)) }, '기종별로 보기')));
      if (ok.length) { body.append(label('켤 수 있는 실기 기종')); ok.forEach((m) => body.append(h('div', { class: 'row' }, machineLabel(m.id), h('span', { class: 'sub' }, m.type)))); }
    }));
  };

  // ---------- info & help ----------
  const FAQ = [
    ['검은 화면이거나 "BIOS 없음"이 떠요', '실기 기종은 시스템 ROM이 있어야 켜집니다. 설정 › BIOS·ROM 상태에서 가져오거나, 게임의 기종을 C-BIOS로 바꾸세요.', ['BIOS·ROM 상태', () => el('toRomStatus').onclick()]],
    ['게임이 안 돌거나 화면이 깨져요', '게임마다 맞는 세대가 있습니다(MSX2 게임은 MSX1에서 안 돎). 라이브러리에서 게임 옆 ⋯를 눌러 기종을 바꿔 보세요. 디스크 게임은 디스크 드라이브가 있는 기종이 필요합니다.', null],
    ['F1~F5, STOP, GRAPH는 어디 있나요', '게임 중 화면 키보드 윗줄에 있습니다. 게임 메뉴(☰) › 입력 › 조작 안내도 참고하세요.', null],
    ['디스크 2번을 넣으라고 해요', '게임 중 ☰ › 미디어 맨 위 "디스크 세트" 칩을 누르면 바로 바뀝니다. 파일 이름이 game-1.dsk, game-2.dsk처럼 이어져 있어야 묶입니다.', null],
    ['저장은 어떻게 하나요', '게임 메뉴 › 게임 탭의 빠른 저장을 쓰세요. 앱을 벗어나거나 메뉴를 열 때도 자동 저장되고, 라이브러리의 "이어하기"로 이어집니다.', null],
  ];
  const LICENSES = [
    ['OmniMSX', 'GPL-2.0 (openMSX를 포함하므로 앱 전체가 GPL-2.0)'],
    ['openMSX', 'GPL-2.0 · openmsx.org'],
    ['C-BIOS', 'BSD 계열 · cbios.sourceforge.net'],
    ['SDL3', 'zlib'],
    ['Dear ImGui', 'MIT'],
    ['Tauri', 'MIT / Apache-2.0'],
    ['zlib, libpng, FreeType, Ogg/Vorbis/Theora, Tcl', '각 프로젝트 라이선스 (zlib, BSD 계열, FTL)'],
  ];
  async function diagnostics() {
    let ver = '';
    try { ver = await window.__TAURI__.app.getVersion(); } catch (e) { ver = '?'; }
    await Promise.all([ready, loadRoms()]);
    const real = machines.filter((m) => m.roms.length);
    return [
      'OmniMSX ' + ver,
      'openMSX core: fork + GLES 3.0',
      'Device: ' + navigator.userAgent.replace(/\s*\(KHTML.*$/, ''),
      'Default machine: ' + state.machine,
      'Last game machine: ' + ((state.last && state.last.machine) || '-'),
      'System ROMs: ' + romCount + ' files, ' + real.filter((m) => status(m).usable).length + '/' + real.length + ' machines usable',
      'System ROM sha1: ' + (romSet ? [...romSet].slice(0, 40).join(' ') : '-'),
      'Last error: ' + (localStorage.getItem('lastError') || '-'),
    ].join('\n');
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
      body.append(label('버전'));
      const pre = h('pre', { class: 'diag' }, '읽는 중…');
      const copy = h('button', { class: 'ghost wide', onclick: async () => {
        try { await navigator.clipboard.writeText(pre.textContent); copy.textContent = '복사했습니다'; }
        catch (e) { copy.textContent = '복사하지 못했습니다. 위 글을 길게 눌러 복사하세요'; }
      } }, '진단 정보 복사');
      body.append(hint('문제를 알릴 때 붙여 넣을 정보입니다. 파일 경로와 이름은 넣지 않고, 시스템 ROM은 sha1만 넣습니다.'), pre, h('div', { class: 'stack' }, copy));
      diagnostics().then((t) => { pre.textContent = t; });
      body.append(label('라이선스'));
      for (const [n, l] of LICENSES) body.append(h('div', { class: 'row' }, n, h('span', { class: 'sub' }, l)));
      body.append(hint('openMSX 소스: github.com/openMSX/openMSX'));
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

  return { machineLabel, profileFor, profileCommands, openGame, renderSettings, noteRecent, beforeImport, afterImport, usableReal };
})();
window.Pages = Pages;
