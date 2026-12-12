// OmniMSX launcher: library + settings. The game screen is native.
const invoke = window.__TAURI__ ? window.__TAURI__.core.invoke : null;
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
  state.last = { name: entry ? entry.name : 'C-BIOS 부팅', entry: entry || null, machine };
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
    b.textContent = label;
    b.onclick = () => { state.filter = kind; renderChips(); renderList(); };
    box.appendChild(b);
  }
}

function renderList() {
  const ul = $('list'); ul.textContent = '';
  const q = state.query.trim().toLowerCase();
  const items = state.roms.filter((r) =>
    (!state.filter || r.kind === state.filter) && (!q || r.name.toLowerCase().includes(q)));
  $('count').textContent = items.length + '개';
  for (const r of items) {
    const li = document.createElement('li');
    const b = document.createElement('button');
    b.className = 'item';
    const th = document.createElement('div'); th.className = 'thumb ' + r.kind; th.textContent = r.kind;
    const g = document.createElement('div'); g.className = 'grow';
    const n = document.createElement('div'); n.className = 'name'; n.textContent = r.name;
    const s = document.createElement('div'); s.className = 'sub';
    const pm = window.Pages ? Pages.profileFor(r).machine : null;
    s.textContent = Math.round(r.size / 1024) + 'KB · ' + machineName(pm || state.machine) + (pm ? '' : ' (기본)');
    g.append(n, s); b.append(th, g);
    b.onclick = () => launch(r);
    const more = document.createElement('button');
    // per-game settings: sliders (the gear is the app settings in the header)
    more.className = 'more'; more.setAttribute('aria-label', r.name + ' 게임 설정');
    more.innerHTML = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M4 6h9M17 6h3M4 12h3M11 12h9M4 18h11M19 18h1"/><circle cx="15" cy="6" r="2"/><circle cx="9" cy="12" r="2"/><circle cx="17" cy="18" r="2"/></svg>';
    more.onclick = () => Pages.openGame(r);
    if (window.holdable) holdable(b, () => gameHoldItems(r));
    li.className = 'itemrow';
    li.append(b, more); ul.appendChild(li);
  }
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
  return l;
}

function renderBoot() { $('bootBtn').textContent = machineName(state.machine) + '로 부팅'; }

function renderResume() {
  const l = state.last; $('resume').hidden = !l;
  if (!l) return;
  $('resumeName').textContent = l.name;
  $('resumeMeta').textContent = machineName(l.machine);
  resumeThumb(l);
}
// The scene the game was left at (its last auto save picture).
async function resumeThumb(l) {
  const th = document.querySelector('#resume .thumb');
  if (!invoke || !th) return;
  let r = {};
  try { r = await invoke('auto_thumb', { name: (l.entry && l.entry.name) || l.machine || '' }); } catch (e) { return; }
  if (!r.url) { th.style.backgroundImage = ''; th.textContent = 'MSX'; return; }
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
      $('hint').textContent = state.roms.length ? '' :
        '아직 소프트웨어가 없습니다. 위의 "파일 열기"로 다운로드한 파일을 고르거나, Documents/OmniMSX/share/software 폴더에 넣고 새로고침하세요.';
    }
  } catch (e) { $('hint').textContent = '목록을 읽지 못했습니다: ' + e; }
  renderList();
  await openPending();
}

// A ROM/disk opened from another app ("open with"/share) starts like a tap
// on it here: default machine, its game settings, a drive if needed.
async function openPending() {
  if (!invoke) return;
  let p = null;
  try { p = await invoke('pending_open'); } catch (e) { return; }
  if (!p || !p.path) return;
  const entryOf = (x) => state.roms.find((r) => r.path === x.path) || { name: x.path.split('/').pop(), path: x.path, kind: x.kind || 'ROM', size: 0 };
  if (p.list && p.list.length > 1 && window.Pages) { Pages.openReceived(p.list.map(entryOf)); return; }
  if (p.kind === 'BIOS') {
    const n = window.Pages ? (await Pages.usableReal(true)).length : 0;
    $('hint').textContent = '시스템 ROM(BIOS)을 가져왔습니다. 지금 쓸 수 있는 실기 기종 ' + n + '개 · 설정 › 기본 기종에서 고르세요.';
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
$('refreshBtn').onclick = refresh;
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
  finally { btn.disabled = false; title.textContent = '파일 열기'; }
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
renderChips(); renderResume(); renderBoot(); refresh();

// Design v1: a switch row is one touch target. A tap anywhere on the row
// (not on another control in it) flips its switch.
document.addEventListener('click', (e) => {
  const row = e.target.closest && e.target.closest('.row');
  if (!row || e.target.closest('button, input, a, select, textarea, .switch')) return;
  const sws = row.querySelectorAll('.switch');
  if (sws.length === 1 && !sws[0].disabled) sws[0].click();
});
