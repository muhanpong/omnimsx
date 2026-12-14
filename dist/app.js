// OmniMSX launcher: library + settings. The game screen is native.
const invoke = window.__TAURI__ ? window.__TAURI__.core.invoke : null;
// Windows / Linux build: files come in by drag and drop, not pickers.
const DESKTOP = !!invoke && !/Android/i.test(navigator.userAgent);
const $ = (id) => document.getElementById(id);

const MACHINES = [
  { id: 'C-BIOS_MSX1', name: 'MSX1', desc: 'C-BIOS · TMS9918' },
  { id: 'C-BIOS_MSX2', name: 'MSX2', desc: 'C-BIOS · V9938' },
  { id: 'C-BIOS_MSX2+', name: 'MSX2+', desc: 'C-BIOS · V9958' },
  { id: 'C-BIOS_MSX2+_JP', name: 'MSX2+ JP', desc: 'C-BIOS · 일본판' },
];
const FILTERS = [['전체', null], ['ROM', 'ROM'], ['디스크', 'DSK'], ['테이프', 'CAS']];

// Same looks as the in-game menu's 화면 tab (assets/ingame/ingame.js).
const VIDEO_PRESETS = [
  ['pixel', '픽셀', { scale_algorithm: 'simple', scanline: 0, blur: 0, glow: 0 }],
  ['crt', 'CRT', { scale_algorithm: 'simple', scanline: 35, blur: 40, glow: 15 }],
  ['tv', 'TV', { scale_algorithm: 'TV', scanline: 20, blur: 0, glow: 0 }],
  ['smooth', '부드럽게', { scale_algorithm: 'hq', scanline: 0, blur: 0, glow: 0 }],
];
const prefs = Object.assign({ video: 'pixel', volume: 75, reverse: false },
  JSON.parse(localStorage.getItem('prefs') || '{}'));
function savePrefs() { localStorage.setItem('prefs', JSON.stringify(prefs)); }

// Start-up Tcl commands for openMSX (-command). Each is wrapped in catch:
// a failing start-up command would otherwise stop openMSX from starting.
function startupCommands() {
  const cmds = [];
  const p = VIDEO_PRESETS.find((v) => v[0] === prefs.video);
  if (p) for (const [k, v] of Object.entries(p[2])) cmds.push(`set ${k} ${v}`);
  cmds.push(`set master_volume ${Number(prefs.volume) | 0}`);
  if (prefs.reverse) cmds.push('reverse start');
  return cmds.map((c) => `catch {${c}}`);
}

const state = {
  roms: [],
  filter: null,
  query: '',
  machine: localStorage.getItem('machine') || 'C-BIOS_MSX2+',
  last: JSON.parse(localStorage.getItem('last') || 'null'),
};

function toast(msg) {
  const t = $('toast'); t.textContent = msg; t.hidden = false;
  clearTimeout(toast.timer); toast.timer = setTimeout(() => { t.hidden = true; }, 3000);
}

function machineName(id) {
  if (window.Pages) return Pages.machineLabel(id);
  return (MACHINES.find((m) => m.id === id) || { name: id }).name;
}

async function launch(entry, resume, machineOnce) {
  // Per-game profile (pages.js): machine and settings override the defaults.
  // machineOnce (press-and-hold "X로 시작") is for this start only.
  const prof = window.Pages ? Pages.profileFor(entry) : null;
  const machine = machineOnce || (prof && prof.machine) || state.machine;
  const commands = startupCommands().concat(window.Pages ? Pages.profileCommands(prof) : []);
  const exts = window.Pages ? await Pages.profileExts(prof, entry, machine) : [];
  const args = { machine, cart: null, disk: null, commands, exts, resume: !!resume };
  if (window.Pages) Pages.noteRecent(machine);
  if (entry && entry.kind === 'ROM') args.cart = entry.path;
  if (entry && entry.kind === 'DSK') args.disk = entry.path;
  if (entry && entry.kind === 'CAS') {
    // C-BIOS has no BASIC, so tapes need a real machine: the first one the
    // system ROMs allow, else the BIOS import page.
    if (/^C-BIOS/i.test(args.machine) && window.Pages) {
      const real = await Pages.usableReal();
      if (!real.length) { openBios(); $('biosLead').textContent = '테이프 게임은 BASIC이 있는 실기 BIOS가 필요합니다. 가진 MSX 시스템 ROM을 가져오면 ' + entry.name + '을(를) 시작할 수 있습니다.'; return; }
      args.machine = real[0].id;
      args.exts = await Pages.profileExts(prof, entry, args.machine);
    }
    args.tape = entry.path;
  }
  notePlayed(entry);
  state.last = { name: entry ? (entry.title || titleOf(entry.name)) : 'C-BIOS 부팅', entry: entry || null, machine };
  localStorage.setItem('last', JSON.stringify(state.last));
  renderResume();
  if (!invoke) { toast('Tauri 밖에서는 실행할 수 없습니다'); return; }
  toast('폴더를 맞추는 중…');
  try { await invoke('launch', { args }); $('toast').hidden = true; }
  catch (e) { localStorage.setItem('lastError', String(e).slice(0, 300)); toast('실행 실패: ' + e); }
}

function renderChips() {
  const box = $('chips'); box.textContent = '';
  for (const [label, kind] of FILTERS) {
    const b = document.createElement('button');
    b.className = 'chip' + (state.filter === kind ? ' on' : '');
    if (MEDIA_ICON[kind]) b.append(omniIcon(MEDIA_ICON[kind], 18));
    b.append(label);
    b.onclick = () => { state.filter = kind; renderChips(); renderList(); };
    box.appendChild(b);
  }
}

// Library rows (design v1 C): titles without extensions, one row per disk
// set, most recently played first, a media icon or the last picture.
const MEDIA_ICON = { ROM: 'cart', DSK: 'floppy', CAS: 'tape' };
const played = () => JSON.parse(localStorage.getItem('played') || '{}');
function notePlayed(entry) {
  if (!entry) return;
  const m = played(); m[entry.path] = Math.floor(Date.now() / 1000);
  localStorage.setItem('played', JSON.stringify(m));
}
const DISK_TAIL = /[\s_-]*[\[(]?\s*(disk|disc|side)\s*[\s_-]*([0-9]+|[a-d])\s*(of\s*[0-9]+)?[\])]?$/i;
const SET_TAIL = /[\s_-]*[\[(]?\s*(disk|disc|side|d)?\s*[\s_-]*([0-9]+|[a-d])\s*(of\s*[0-9]+)?[\])]?$/i;
function titleOf(name) {
  return name.replace(/\.[^.]*$/, '').replace(DISK_TAIL, '').replace(/[_]+/g, ' ').trim() || name;
}
function agoText(t) {
  if (!t) return '';
  const m = Math.max(0, Math.round((Date.now() / 1000 - t) / 60));
  return m < 1 ? '방금' : m < 60 ? m + '분 전' : m < 1440 ? Math.round(m / 60) + '시간 전' : Math.round(m / 1440) + '일 전';
}
// Groups disk sets (same name apart from a disk number) into one row.
function libraryRows(list) {
  const rows = [], sets = new Map();
  for (const r of list) {
    if (r.kind === 'DSK') {
      const stem = r.name.replace(/\.[^.]*$/, '').replace(SET_TAIL, '').toLowerCase();
      if (stem) {
        if (!sets.has(stem)) { const row = { ...r, disks: [] }; sets.set(stem, row); rows.push(row); }
        sets.get(stem).disks.push(r); continue;
      }
    }
    rows.push({ ...r, disks: null });
  }
  for (const row of rows) {
    if (row.disks) {
      row.disks.sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
      Object.assign(row, row.disks[0], { disks: row.disks });
      row.title = row.disks.length > 1 ? titleOf(row.disks[0].name.replace(/\.[^.]*$/, '').replace(SET_TAIL, '')) : titleOf(row.name);
    } else row.title = titleOf(row.name);
    const pm = played();
    row.played = Math.max(...(row.disks || [row]).map((d) => pm[d.path] || 0));
  }
  rows.sort((a, b) => (b.played - a.played) || a.title.localeCompare(b.title));
  return rows;
}
function mediaThumb(kind, cls) {
  const th = document.createElement('div'); th.className = 'thumb ' + kind + (cls ? ' ' + cls : '');
  th.append(omniIcon(MEDIA_ICON[kind] || 'chip'));
  return th;
}
async function rowPicture(th, r) {
  if (!invoke || !r.played) return;
  try {
    const p = await invoke('auto_thumb', { name: r.name });
    if (p && p.url) { th.style.backgroundImage = 'url(' + p.url + ')'; th.classList.add('shot'); }
  } catch (e) { /* no picture: keep the icon */ }
}

function renderList() {
  const ul = $('list'); ul.textContent = '';
  const q = state.query.trim().toLowerCase();
  const items = libraryRows(state.roms.filter((r) =>
    (!state.filter || r.kind === state.filter) && (!q || r.name.toLowerCase().includes(q))));
  $('count').textContent = items.length + '개';
  renderEmpty(!state.roms.length);
  for (const r of items) {
    const li = document.createElement('li');
    const b = document.createElement('button');
    b.className = 'item';
    const th = mediaThumb(r.kind);
    rowPicture(th, r);
    const g = document.createElement('div'); g.className = 'grow';
    const n = document.createElement('div'); n.className = 'name'; n.textContent = r.title;
    const s = document.createElement('div'); s.className = 'sub';
    const pm = window.Pages ? Pages.profileFor(r).machine : null;
    s.textContent = [machineName(pm || state.machine), r.disks && r.disks.length > 1 ? '디스크 ' + r.disks.length + '장' : '', agoText(r.played)]
      .filter(Boolean).join(' · ');
    if (r.outside) s.textContent = r.missing ? (DESKTOP ? '원본을 찾을 수 없음 · 길게 눌러 목록에서 빼기' : '원본을 찾을 수 없음 · 눌러서 다시 고르기') : '바깥 파일 · ' + s.textContent;
    if (r.linked) s.textContent = 'openMSX 폴더 · ' + s.textContent;
    if (r.missing) s.classList.add('bad');
    g.append(n, s); b.append(th, g);
    b.onclick = () => (r.missing ? repickOutside(r) : launch(r));
    const more = document.createElement('button');
    more.className = 'more'; more.setAttribute('aria-label', r.title + ' 게임 설정');
    more.append(omniIcon('more'));
    more.onclick = () => Pages.openGame(r);
    if (window.holdable) holdable(b, () => gameHoldItems(r));
    li.className = 'itemrow';
    li.append(b, more); ul.appendChild(li);
  }
}

// An outside file (link only) whose original is gone: pick it again.
async function repickOutside(r) {
  if (DESKTOP) { toast('원본 파일을 찾을 수 없습니다. 같은 파일을 다시 끌어다 놓거나, 길게 눌러 목록에서 빼세요.'); return; }
  try { const res = await invoke('outside_file', { path: r.path, action: 'repick' }); if (res && res.done) await refresh(); }
  catch (e) { toast('다시 고르지 못했습니다: ' + e); }
}

// First run / empty library: what this is and the two ways to start.
function renderEmpty(empty) {
  let box = $('empty');
  const granted = !!(state.storage && state.storage.granted);
  if (!empty || !granted) { if (box) box.remove(); $('library').classList.remove('isempty'); return; }
  $('library').classList.add('isempty');
  if (!box) { box = document.createElement('section'); box.id = 'empty'; box.className = 'empty'; $('list').before(box); }
  box.textContent = '';
  const icons = document.createElement('div'); icons.className = 'emptyicons';
  for (const k of ['ROM', 'DSK', 'CAS']) icons.append(mediaThumb(k));
  const t = document.createElement('div'); t.className = 'emptytitle'; t.textContent = '아직 소프트웨어가 없어요';
  const s = document.createElement('div'); s.className = 'sub'; s.textContent = DESKTOP ? 'ROM·디스크·테이프·zip이나 폴더를 이 창에 끌어다 놓으면 종류별로 정리되어 여기에 쌓입니다.' : '다운로드한 ROM·디스크·테이프·zip을 열면 여기에 쌓입니다.';
  const open = document.createElement('button'); open.className = 'primary'; open.textContent = '파일 열기'; open.onclick = openFile;
  const boot = document.createElement('button'); boot.className = 'ghost wide'; boot.textContent = 'C-BIOS로 켜 보기'; boot.onclick = () => launch(null);
  const steps = document.createElement('div'); steps.className = 'steps';
  const step = (done, text, onclick) => {
    const r = document.createElement(onclick ? 'button' : 'div'); r.className = 'step' + (done ? ' done' : '');
    r.append(omniIcon(done ? 'check' : 'chev'), Object.assign(document.createElement('span'), { textContent: text }));
    if (onclick) r.onclick = onclick; return r;
  };
  steps.append(step(true, 'OmniMSX 폴더 연결됨'),
    step(!(state.storage && state.storage.needsBios), (state.storage && state.storage.needsBios) ? '시스템 ROM 가져오기 (실기 기종용, 선택)' : '시스템 ROM 있음', state.storage && state.storage.needsBios ? openBios : null));
  const om = state.openmsx;
  if (om && om.found && !om.chosen && !om.missing) steps.append(step(false, 'openMSX 폴더의 BIOS·게임 쓰기', () => Pages.openLink()));
  box.append(icons, t, s, DESKTOP ? boot : open, DESKTOP ? '' : boot, steps);
}

// Hold a game: start it, pick up where it was left, try it on another recent
// machine (this time only), or open its settings. Slide onto one and lift.
function gameHoldItems(r) {
  const pm = (window.Pages ? Pages.profileFor(r).machine : null) || state.machine;
  const l = [{ label: '▶ 시작 · ' + machineName(pm), run: () => launch(r) }];
  if (state.last && state.last.entry && state.last.entry.path === r.path) l.push({ label: '이어하기', run: () => launch(r, true) });
  const recent = window.Pages ? Pages.recentMachines().filter((m) => m !== pm).slice(0, 2) : [];
  for (const m of recent) l.push({ label: machineName(m) + '에서 시작', run: () => launch(r, false, m) });
  if (window.Pages) l.push({ label: '게임 설정', run: () => Pages.openGame(r) });
  if (r.linked) l.push({ label: 'OmniMSX 폴더로 복사', run: async () => { try { await invoke('received_files', { keep: [r.path], kinds: [r.kind] }); await refresh(); } catch (e) { toast('복사하지 못했습니다: ' + e); } } });
  if (r.outside) {
    l.push({ label: '라이브러리에 보관', run: async () => { try { await invoke('received_files', { keep: [r.path], kinds: [r.kind] }); await refresh(); } catch (e) { toast('보관하지 못했습니다: ' + e); } } });
    l.push({ label: '목록에서 빼기', run: async () => { try { await invoke('outside_file', { path: r.path, action: 'forget' }); await refresh(); } catch (e) { /* ignore */ } } });
  }
  return l;
}

function renderBoot() { $('bootBtn').textContent = machineName(state.machine) + '로 켜기'; }

function renderResume() {
  const l = state.last; $('resume').hidden = !l;
  if (!l) return;
  $('resumeName').textContent = l.name;
  $('resumeMeta').textContent = machineName(l.machine);
  const th = $('resumeShot');
  if (!th.classList.contains('shot')) { th.textContent = ''; th.className = 'thumb big ' + ((l.entry && l.entry.kind) || ''); th.append(omniIcon(MEDIA_ICON[(l.entry && l.entry.kind) || ''] || 'chip')); }
  resumeThumb(l);
}
// The scene the game was left at (its last auto save picture).
async function resumeThumb(l) {
  const th = document.querySelector('#resume .thumb');
  if (!invoke || !th) return;
  let r = {};
  try { r = await invoke('auto_thumb', { name: (l.entry && l.entry.name) || l.machine || '' }); } catch (e) { return; }
  if (!r.url) { th.style.backgroundImage = ''; th.classList.remove('shot'); th.textContent = ''; th.append(omniIcon(MEDIA_ICON[(l.entry && l.entry.kind) || ''] || 'chip')); return; }
  th.style.backgroundImage = 'url(' + r.url + ')'; th.classList.add('shot'); th.textContent = '';
  const mins = Math.max(0, Math.round((Date.now() / 1000 - r.time) / 60));
  $('resumeMeta').textContent = machineName(l.machine) + ' · ' + (mins < 1 ? '방금' : mins < 60 ? mins + '분 전' : Math.round(mins / 60) + '시간 전');
}

async function refresh() {
  if (!invoke) { $('hint').textContent = '미리보기 모드: Tauri 밖에서 열렸습니다.'; return; }
  try {
    const st = await invoke('storage_status');
    applyStatus(st);
    if (!st.granted) {
      state.roms = [];
      $('hint').textContent = '';
    } else {
      state.roms = await invoke('list_roms');
      $('hint').textContent = '';
    }
  } catch (e) { $('hint').textContent = '목록을 읽지 못했습니다: ' + e; }
  if (DESKTOP) await openmsxStatus();
  renderList();
  await openPending();
}

// Desktop: an existing openMSX folder. Found and not decided yet: one quiet
// row above the library (나중에 puts it away); 설정 and the BIOS page keep
// their own rows.
async function openmsxStatus() {
  let st = { found: false };
  try { st = await invoke('openmsx_link', {}); } catch (e) { /* none */ }
  state.openmsx = st;
  const c = st.counts || {};
  const sub = 'BIOS ' + (c.bios || 0) + ' · 게임 ' + (c.games || 0) + ' · 저장 ' + (c.saves || 0);
  $('omsxHint').hidden = !(st.found && !st.chosen && !st.dismissed && !st.missing);
  $('omsxHintSub').textContent = sub + ' ›';
  $('toOpenMSX').hidden = !st.found;
  $('openmsxState').textContent = !st.found ? '›' : st.missing ? '찾을 수 없음 ›' : st.chosen ? '연결됨 ›' : sub + ' ›';
  $('biosOpenMSX').hidden = !(st.found && !st.missing && (c.bios || 0) > 0 && !(st.chosen && st.bios !== 'off'));
}

// A ROM/disk opened from another app ("open with"/share) starts like a tap
// on it here: default machine, its game settings, a drive if needed.
async function openPending() {
  if (!invoke) return;
  let p = null;
  try { p = await invoke('pending_open'); } catch (e) { return; }
  if (!p || !p.path) return;
  // pages.js loads after this file: wait for it before asking or listing.
  if (!window.Pages && document.readyState !== 'complete') await new Promise((r) => window.addEventListener('load', r, { once: true }));
  const entryOf = (x) => state.roms.find((r) => r.path === x.path) || { name: x.path.split('/').pop(), path: x.path, kind: x.kind || 'ROM', size: 0 };
  if (p.ask && p.kind !== 'BIOS' && window.Pages) {
    const list = (p.list && p.list.length ? p.list : [p]).map(entryOf).filter((e) => e.kind !== 'BIOS');
    Pages.askKeep(list, async (out, kept) => {
      if (kept) await refresh();
      if (out.length > 1) Pages.openReceived(out, kept, true);
      else if (out[0].kind === 'TXT') { Nav.back(); $('hint').textContent = out[0].name + ': 텍스트 파일은 게임 중에 받으면 바로 입력할 수 있습니다.'; }
      else launch(out[0]);
    });
    return;
  }
  if (p.list && p.list.length > 1 && window.Pages) { Pages.openReceived(p.list.map(entryOf)); return; }
  if (p.kind === 'BIOS') {
    const n = window.Pages ? (await Pages.usableReal(true)).length : 0;
    $('hint').textContent = '시스템 ROM(BIOS)을 가져왔습니다. 지금 쓸 수 있는 실기 기종 ' + n + '개 · 설정 › 기본 기종에서 고르세요.';
    return;
  }
  if (p.machine && window.Pages && p.kind !== 'BIOS') {
    // A cartridge swapped in a game: this ROM becomes a game of its own on
    // that machine (its profile keeps the machine; the default stays as is).
    const e = entryOf(p);
    const prof = Pages.profileFor(e);
    prof.machine = p.machine === state.machine ? null : p.machine;
    Pages.saveProfile(e, prof);
    launch(e);
    return;
  }
  if (p.kind === 'TXT') { $('hint').textContent = p.path.split('/').pop() + ': 텍스트 파일은 게임 중에 받으면 바로 입력할 수 있습니다. 라이브러리 폴더에 넣어 두었습니다.'; return; }
  launch(entryOf(p));
}

let current = 'library';
function show(id) {
  current = id;
  for (const s of ['library', 'settings', 'bios', 'page']) $(s).hidden = id !== s;
}

// Screen history. Each step forward (settings, BIOS import, a launcher page)
// is a browser history entry, so the Android back button (the WebView goes
// back while it can) and the on-screen ← buttons do the same thing: return
// to the previous screen, redrawn with what changed, at its scroll position.
const Nav = (() => {
  const steps = [];
  history.replaceState({ d: 0 }, '');
  window.addEventListener('popstate', (ev) => {
    const d = (ev.state && ev.state.d) || 0;
    let last = null;
    while (steps.length > d) { last = steps.pop(); if (last.undo) last.undo(); }
    if (last) { restore(last.screen); window.scrollTo(0, last.y); }
  });
  return {
    enter(undo) { steps.push({ undo, screen: current, y: window.scrollY }); history.pushState({ d: steps.length }, ''); },
    back(n = 1) { n = Math.min(n, steps.length); if (n > 0) history.go(-n); },
    home() { if (steps.length) history.go(-steps.length); },
    depth: () => steps.length,
  };
})();
function go(id) { if (current !== id) Nav.enter(null); show(id); }
function restore(id) {
  show(id);
  if (id === 'library') { renderBoot(); renderList(); }
  if (id === 'settings') { renderPrefs(); if (window.Pages) Pages.renderSettings(); }
  if (id === 'page' && window.Pages) Pages.redraw();
}

// Folder status from storage_status / request_storage. When the system ROM
// folder is empty, the BIOS page opens once (until skipped or filled).
function applyStatus(st) {
  state.storage = st;
  $('storage').hidden = st.granted;
  const d = st.duplicates || [];
  $('dupes').hidden = !d.length;
  $('dupesText').textContent = d.length ? '예전 버전이 만든 중복 폴더에 파일이 있어 지우지 않았습니다: ' + d.join(', ') +
    '. 필요한 파일을 원래 폴더로 옮긴 뒤 이 폴더를 지워 주세요. 빈 중복 폴더는 앱이 자동으로 정리했습니다.' : '';
  $('romFolder').textContent = st.granted ? (st.root || 'Documents/OmniMSX') : '연결 안 됨';
  $('biosState').textContent = st.needsBios ? '비어 있음 ›' : '›';
  if (st.granted && st.needsBios && !localStorage.getItem('biosSkipped') && current === 'library' && !state.biosShown) {
    state.biosShown = true; openBios();
  }
}

function openBios() {
  $('biosResult').hidden = true;
  const st = state.storage || {};
  $('biosLead').textContent = st.needsBios
    ? 'share/systemroms 폴더가 비어 있습니다. 직접 가진 MSX 시스템 ROM(BIOS)을 가져올까요?'
    : '시스템 ROM을 더 가져올 수 있습니다. 같은 이름의 파일은 새 파일로 바뀝니다.';
  $('biosNew').hidden = true;
  go('bios'); window.scrollTo(0, 0);
}

async function importBios(cmd) {
  const r = $('biosResult');
  r.hidden = false; r.textContent = '가져오는 중…';
  $('biosNew').hidden = true;
  const before = window.Pages ? await Pages.beforeImport() : new Set();
  try {
    const res = await invoke(cmd);
    if (res.cancelled) { r.hidden = true; return; }
    r.textContent = res.count
      ? `${res.count}개 파일을 share/systemroms에 넣었습니다.`
      : '가져올 파일을 찾지 못했습니다. ROM 파일이나 zip을 골라 주세요 (16MB 이하).';
    if (res.count) { localStorage.removeItem('biosSkipped'); $('biosLead').textContent = '시스템 ROM을 더 가져올 수 있습니다. 같은 이름의 파일은 새 파일로 바뀝니다.'; }
    const st = await invoke('storage_status'); state.storage = st;
    $('biosState').textContent = st.needsBios ? '비어 있음 ›' : '›';
    if (res.count && window.Pages) {
      $('biosNew').hidden = false; $('biosNew').textContent = '쓸 수 있는 기종을 확인하는 중…';
      await Pages.afterImport(before, $('biosNew'));
    }
  } catch (e) { r.textContent = '가져오지 못했습니다: ' + e; }
}

function renderPrefs() {
  renderOrientation();
  renderOpenWith();
  renderBars();
  const box = $('videoPreset'); box.textContent = '';
  for (const [id, label] of VIDEO_PRESETS) {
    const b = document.createElement('button');
    b.textContent = label; b.className = prefs.video === id ? 'on' : '';
    b.onclick = () => { prefs.video = id; savePrefs(); renderPrefs(); };
    box.appendChild(b);
  }
  $('volume').value = prefs.volume; $('volumeVal').textContent = prefs.volume;
  $('reverse').classList.toggle('on', !!prefs.reverse);
  $('reverse').setAttribute('aria-checked', prefs.reverse ? 'true' : 'false');
}
$('volume').oninput = (e) => { prefs.volume = Number(e.target.value); $('volumeVal').textContent = prefs.volume; savePrefs(); };
$('reverse').onclick = () => { prefs.reverse = !prefs.reverse; savePrefs(); renderPrefs(); };

$('toSettings').onclick = () => { renderPrefs(); if (window.Pages) Pages.renderSettings(); go('settings'); window.scrollTo(0, 0); };
$('back').onclick = () => Nav.back();
$('bootBtn').onclick = () => launch(null);
// Pull down at the top of the library to read the folder again (it is also
// read whenever the app comes back to the front).
(() => {
  let y0 = null, pulled = false;
  const lib = $('library'), hint = $('pullHint');
  lib.addEventListener('touchstart', (e) => { y0 = window.scrollY <= 0 ? e.touches[0].clientY : null; pulled = false; }, { passive: true });
  lib.addEventListener('touchmove', (e) => {
    if (y0 === null) return;
    pulled = e.touches[0].clientY - y0 > 90; hint.hidden = !pulled;
  }, { passive: true });
  lib.addEventListener('touchend', () => { if (pulled) { hint.textContent = '새로 고치는 중…'; refresh().finally(() => { hint.hidden = true; hint.textContent = '놓으면 새로 고칩니다'; }); } y0 = null; pulled = false; });
})();
async function connectFolder() {
  try {
    const st = await invoke('request_storage');
    if (!st.granted) { toast('폴더가 연결되지 않았습니다. Documents 안의 OmniMSX 폴더를 골라 주세요.'); return; }
    Nav.home();
    await refresh();
  } catch (e) { toast('폴더 선택 화면을 열지 못했습니다: ' + e); }
}
$('storageBtn').onclick = connectFolder;
$('relink').onclick = connectFolder;
$('toBios').onclick = openBios;

// 파일 열기: any file on the phone (Downloads, a drive...) is copied into
// share/software (zip unpacked) and the new game starts right away.
async function openFile() {
  if (!invoke) { toast('Tauri 밖에서는 열 수 없습니다'); return; }
  if (DESKTOP) { toast('ROM·디스크·테이프·zip이나 폴더를 이 창에 끌어다 놓으세요. 종류별로 정리해 넣습니다.'); return; }
  if (!(state.storage && state.storage.granted)) { toast('먼저 위의 "OmniMSX 폴더 연결"을 해 주세요'); return; }
  const btn = $('openFileBtn'), title = $('openFileTitle');
  const before = new Set(state.roms.map((r) => r.path));
  btn.disabled = true; title.textContent = '가져오는 중…';
  try {
    const res = await invoke('open_file');
    if (res.cancelled) return;
    if (!res.count) { toast('열 수 있는 MSX 파일이 아닙니다 (ROM·DSK·CAS·zip, 16MB 이하)'); return; }
    await refresh();
    const fresh = state.roms.filter((r) => !before.has(r.path)).sort((a, b) => a.name.localeCompare(b.name));
    if (fresh.length) launch(fresh[0]);
    else toast('가져왔습니다. 같은 이름의 파일이 있어 바꿨습니다. 목록에서 고르세요.');
  } catch (e) { toast('파일을 열지 못했습니다: ' + e); }
  finally { btn.disabled = false; title.textContent = DESKTOP ? '파일 넣기' : '파일 열기'; }
}
$('openFileBtn').onclick = openFile;

// 화면 방향 (game screen): 자동 / 가로 / 세로, shared with the in-game menu.
const ORIENT = [['auto', '자동'], ['landscape', '가로'], ['portrait', '세로']];
// Android bars (OpenMSXPlugin.systemBars, shared with the game screen).
const BAR_SWITCHES = [['barsHide', 'hide', true], ['barsCutout', 'cutout', false], ['barsLauncher', 'launcher', false]];
async function renderBars(change) {
  let cur = { hide: true, cutout: false, launcher: false };
  if (invoke) { try { cur = await invoke('system_bars', Object.assign({ hide: null, cutout: null, launcher: null }, change || {})); } catch (e) { /* keep defaults */ } }
  else { // preview outside the app
    Object.assign(cur, JSON.parse(localStorage.getItem('mockBars') || '{}'), change || {});
    localStorage.setItem('mockBars', JSON.stringify(cur));
  }
  for (const [id, key] of BAR_SWITCHES) {
    $(id).classList.toggle('on', !!cur[key]);
    $(id).setAttribute('aria-checked', cur[key] ? 'true' : 'false');
    $(id).onclick = () => renderBars({ [key]: !cur[key] });
  }
}

const OPEN_WITH = [['ask', '매번 묻기'], ['keep', '라이브러리에 보관'], ['once', '바깥에 두기 (링크만)']];
async function renderOpenWith() {
  const box = $('openWith'); box.textContent = '';
  let cur = 'ask';
  if (invoke) { try { cur = (await invoke('received_files', {})).mode || 'ask'; } catch (e) { /* keep ask */ } }
  for (const [v, l] of OPEN_WITH) {
    const b = document.createElement('button');
    b.textContent = l; b.className = v === cur ? 'on' : '';
    b.onclick = async () => { if (invoke) { try { await invoke('received_files', { mode: v }); } catch (e) { /* ignore */ } } renderOpenWith(); };
    box.appendChild(b);
  }
}

async function renderOrientation() {
  const box = $('orientation'); box.textContent = '';
  let cur = 'auto';
  if (invoke) { try { cur = (await invoke('orientation', { mode: null })).mode || 'auto'; } catch (e) { /* keep auto */ } }
  for (const [v, l] of ORIENT) {
    const b = document.createElement('button');
    b.textContent = l; b.className = v === cur ? 'on' : '';
    b.onclick = async () => { if (invoke) { try { await invoke('orientation', { mode: v }); } catch (e) { /* ignore */ } } renderOrientation(); };
    box.appendChild(b);
  }
}
$('biosBack').onclick = () => Nav.back();
$('biosFolder').onclick = () => importBios('import_bios_folder');
$('biosOpenMSX').onclick = () => Pages.openLink();
$('omsxHintBtn').onclick = () => Pages.openLink();
$('omsxHintLater').onclick = async () => { $('omsxHint').hidden = true; try { await invoke('openmsx_link', { action: 'dismiss' }); } catch (e) { /* ignore */ } };
$('toOpenMSX').onclick = () => Pages.openLink();
if (DESKTOP) {
  // No file pickers here: files and folders are dropped on the window.
  $('biosFolder').hidden = true; $('biosFiles').hidden = true;
  document.querySelector('#bios .hint').textContent = 'BIOS 파일·zip·폴더를 이 창에 끌어다 놓으면 sha1로 알아보고 Documents/OmniMSX/share/systemroms에 넣습니다. 이미 있는 파일은 건너뜁니다. 실제 기종(예: Panasonic FS-A1GT)은 이 ROM이 있어야 켜지고, 없어도 C-BIOS 기종으로는 바로 쓸 수 있습니다.';
  $('openWithLabel').firstChild.textContent = '받은 파일 ';
  $('openFileTitle').textContent = '파일 넣기';
  $('openWithLabel').querySelector('.sub').textContent = '· 창에 끌어다 놓은 ROM·디스크·테이프, 게임 중에 넣은 파일';
}
$('biosFiles').onclick = () => importBios('import_bios_files');
$('biosSkip').onclick = () => { localStorage.setItem('biosSkipped', '1'); Nav.back(); };
// 이어하기: same game, then its auto save (<game>_auto) once openMSX is up.
$('resumeBtn').onclick = () => {
  const l = state.last;
  if (l && l.machine) state.machine = l.machine;
  launch(l && l.entry, true);
};
$('q').oninput = (e) => { state.query = e.target.value; renderList(); };
document.addEventListener('visibilitychange', () => { if (!document.hidden) { refresh(); renderResume(); } });

// ⓘ: long explanations stay folded under their row; ⓘ opens them in place.
for (const p of document.querySelectorAll('p.hint[data-info]')) {
  let row = p.previousElementSibling;
  while (row && !row.classList.contains('row') && !row.classList.contains('seg')) row = row.previousElementSibling;
  if (!row) continue;
  p.hidden = true; p.classList.add('answer');
  const b = document.createElement('button');
  b.className = 'info'; b.textContent = 'ⓘ'; b.setAttribute('aria-label', '설명'); b.setAttribute('aria-expanded', 'false');
  b.onclick = (e) => { e.stopPropagation(); p.hidden = !p.hidden; b.setAttribute('aria-expanded', String(!p.hidden)); };
  const host = row.classList.contains('seg') ? row.previousElementSibling || row : row;
  const sw = host.querySelector('.switch');
  if (sw) { host.insertBefore(b, sw); sw.style.marginLeft = '8px'; } else host.append(b);
}
$('resumeBtn').append(omniIcon('play'));
$('logo').append(omniIcon('omni', 22));
renderChips(); renderResume(); renderBoot(); refresh();

// Design v1: a switch row is one touch target. A tap anywhere on the row
// (not on another control in it) flips its switch.
document.addEventListener('click', (e) => {
  const row = e.target.closest && e.target.closest('.row');
  if (!row || e.target.closest('button, input, a, select, textarea, .switch')) return;
  const sws = row.querySelectorAll('.switch');
  if (sws.length === 1 && !sws[0].disabled) sws[0].click();
});

// Desktop (Windows/Linux): openMSX runs as its own program and the launcher
// window hides meanwhile; when it closes, a failed start shows its reason.
if (window.__TAURI__ && window.__TAURI__.event) {
  window.__TAURI__.event.listen('openmsx-exit', async (ev) => {
    const r = ev.payload || {};
    await refresh(); renderResume();
    // A game picked in the game menu (받은 파일, cartridge swap): start it.
    if (r.next) { await openPending(); return; }
    if (r.received) showReceived(r.received, '게임 중에 넣은 파일입니다.');
    if (r.ok) return;
    const why = String(r.log || '').split('\n').pop() || ('종료 코드 ' + r.code);
    localStorage.setItem('lastError', why.slice(0, 300));
    toast('게임이 멈췄습니다: ' + why);
  });
}

// Desktop drag and drop: anywhere on the launcher window. While a file is
// over it only the window's edge lights up (style.css body.dropping).
function receivedSummary(r) {
  return [r.added && '게임·디스크·테이프 ' + r.added, r.bios && 'BIOS ' + r.bios, r.saves && '저장 ' + r.saves,
    r.known && '이미 있음 ' + r.known, r.unknown && 'MSX 파일 아님 ' + r.unknown].filter(Boolean).join(' · ');
}
// What a drop (or a game) brought in: ask keep / play from there the first
// time (as files from other apps), else the list to start one from.
async function showReceived(r, lead) {
  const sum = receivedSummary(r);
  const items = (r.items || []).map((x) => state.roms.find((e) => e.path === x.path) || { name: x.name, path: x.path, kind: x.kind, size: 0, outside: x.outside });
  if (r.bios && window.Pages) { try { await Pages.usableReal(true); } catch (e) { /* ignore */ } }
  if (!items.length) {
    toast(sum ? sum + (r.bios ? ' · 설정 › 기본 기종에서 새 기종을 고를 수 있습니다' : '') : '넣을 MSX 파일이 없었습니다');
    return;
  }
  if (!window.Pages) { toast(sum); return; }
  if (r.ask) {
    Pages.askKeep(items, async (out, kept) => {
      if (kept) await refresh();
      Pages.openReceived(out, kept, true, sum);
    }, lead + ' 라이브러리에 보관하면 원본을 옮기거나 지워도 계속 할 수 있습니다.');
    return;
  }
  Pages.openReceived(items, !items.every((e) => e.outside), false, sum);
}
async function takeDropped(paths) {
  if (!paths || !paths.length) return;
  toast('정리하는 중…');
  let r;
  try { r = await invoke('drop_files', { paths }); } catch (e) { toast('파일을 넣지 못했습니다: ' + e); return; }
  await refresh();
  showReceived(r, '끌어다 놓은 파일입니다.');
}
if (DESKTOP && window.__TAURI__.webview && window.__TAURI__.webview.getCurrentWebview) {
  window.__TAURI__.webview.getCurrentWebview().onDragDropEvent((ev) => {
    const p = ev.payload || {};
    if (p.type === 'enter' || p.type === 'over') document.body.classList.add('dropping');
    else if (p.type === 'leave') document.body.classList.remove('dropping');
    else if (p.type === 'drop') { document.body.classList.remove('dropping'); takeDropped(p.paths); }
  });
}
