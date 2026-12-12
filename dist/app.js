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

function machineName(id) { return (MACHINES.find((m) => m.id === id) || { name: id }).name; }

async function launch(entry) {
  const args = { machine: state.machine, cart: null, disk: null, commands: startupCommands() };
  if (entry && entry.kind === 'ROM') args.cart = entry.path;
  if (entry && entry.kind === 'DSK') args.disk = entry.path;
  state.last = { name: entry ? entry.name : 'C-BIOS 부팅', entry: entry || null, machine: state.machine };
  localStorage.setItem('last', JSON.stringify(state.last));
  renderResume();
  if (!invoke) { toast('Tauri 밖에서는 실행할 수 없습니다'); return; }
  try { await invoke('launch', { args }); }
  catch (e) { toast('실행 실패: ' + e); }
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
    s.textContent = Math.round(r.size / 1024) + 'KB · ' + machineName(state.machine);
    g.append(n, s); b.append(th, g);
    b.onclick = () => launch(r);
    li.appendChild(b); ul.appendChild(li);
  }
}

function renderResume() {
  const l = state.last; $('resume').hidden = !l;
  if (!l) return;
  $('resumeName').textContent = l.name;
  $('resumeMeta').textContent = machineName(l.machine);
}

function renderMachines() {
  const box = $('machines'); box.textContent = '';
  for (const m of MACHINES) {
    const b = document.createElement('button');
    b.className = 'machine' + (m.id === state.machine ? ' on' : '');
    const t = document.createElement('b'); t.textContent = m.name;
    const d = document.createElement('span'); d.className = 'sub'; d.textContent = m.desc;
    b.append(t, d);
    b.onclick = () => { state.machine = m.id; localStorage.setItem('machine', m.id); renderMachines(); renderList(); };
    box.appendChild(b);
  }
}

async function refresh() {
  if (!invoke) { $('hint').textContent = '미리보기 모드: Tauri 밖에서 열렸습니다.'; return; }
  try {
    const st = await invoke('storage_status');
    $('storage').hidden = st.granted;
    $('romFolder').textContent = 'Documents/OmniMSX';
    if (!st.granted) {
      state.roms = [];
      $('hint').textContent = '';
    } else {
      state.roms = await invoke('list_roms');
      $('hint').textContent = state.roms.length ? '' :
        '아직 소프트웨어가 없습니다. 직접 가진 파일을 Documents/OmniMSX의 roms·disks·tapes 폴더에 넣고 새로고침하세요. BIOS는 bios 폴더에 넣으면 됩니다.';
    }
  } catch (e) { $('hint').textContent = '목록을 읽지 못했습니다: ' + e; }
  renderList();
}

function show(id) {
  $('library').hidden = id !== 'library';
  $('settings').hidden = id !== 'settings';
}

function renderPrefs() {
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

$('toSettings').onclick = () => { renderMachines(); renderPrefs(); show('settings'); };
$('back').onclick = () => show('library');
$('bootBtn').onclick = () => launch(null);
$('refreshBtn').onclick = refresh;
$('storageBtn').onclick = async () => {
  try { await invoke('request_storage'); } catch (e) { toast('권한 화면을 열지 못했습니다: ' + e); }
};
$('resumeBtn').onclick = () => launch(state.last && state.last.entry);
$('q').oninput = (e) => { state.query = e.target.value; renderList(); };
document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); });

renderChips(); renderResume(); refresh();
