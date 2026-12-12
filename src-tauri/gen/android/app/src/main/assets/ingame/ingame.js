// openMSX in-game menu. Runs in a WebView on top of the game screen and drives
// openMSX through window.MSX (OpenMSXActivity.Bridge -> openMSX control socket).
// This is the mobile re-design of the openMSX ImGui menu bar: only what makes
// sense while playing on a phone is here; machine choice and defaults live in
// the launcher, debugger and developer tools are left out.
// No drop-down menus and no floating windows (Arthur, 2026-12-12): choices are
// chips or full-width lists, and deeper screens open as pages inside the
// docked panel with a back arrow.
'use strict';

const $ = (id) => document.getElementById(id);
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

// ---------- bridge ----------
const bridge = window.MSX || mockBridge();

function tcl(cmd) {
  try {
    const r = JSON.parse(bridge.cmd(cmd));
    return { ok: !!r.ok, result: r.result || '' };
  } catch (e) {
    return { ok: false, result: String(e) };
  }
}
function tclOk(cmd, fallback = '') { const r = tcl(cmd); return r.ok ? r.result : fallback; }
function run(cmd, okMsg) {
  const r = tcl(cmd);
  if (!r.ok) toast('실패: ' + r.result.split('\n')[0]);
  else if (okMsg) toast(okMsg);
  return r;
}

// Tcl word quoting for values we build commands from (file names etc.).
function q(s) {
  s = String(s);
  if (/^[A-Za-z0-9_\-./:+,=@%]+$/.test(s)) return s;
  if (!/[{}\\]/.test(s)) return '{' + s + '}';
  return s.replace(/[\\$\[\]{}"; \t\n]/g, (c) => (c === '\n' ? '\\n' : c === '\t' ? '\\t' : '\\' + c));
}

// Minimal Tcl list parser (braces, quotes, backslashes).
function tclList(s) {
  const out = []; let i = 0; const n = s.length;
  while (i < n) {
    while (i < n && /\s/.test(s[i])) i++;
    if (i >= n) break;
    let w = '';
    if (s[i] === '{') {
      let depth = 1; i++;
      const st = i;
      while (i < n && depth) {
        if (s[i] === '\\') { i += 2; continue; }
        if (s[i] === '{') depth++; else if (s[i] === '}') depth--;
        i++;
      }
      w = s.slice(st, i - 1);
    } else if (s[i] === '"') {
      i++;
      while (i < n && s[i] !== '"') { if (s[i] === '\\' && i + 1 < n) { w += s[i + 1]; i += 2; } else w += s[i++]; }
      i++;
    } else {
      while (i < n && !/\s/.test(s[i])) { if (s[i] === '\\' && i + 1 < n) { w += s[i + 1]; i += 2; } else w += s[i++]; }
    }
    out.push(w);
  }
  return out;
}
const baseName = (p) => (p || '').split('/').pop();

// Helper procs installed once in openMSX, so each screen needs one round trip.
const HELPERS = `namespace eval mobileui {
proc media {} {
  set r {}
  foreach m {carta cartb diska diskb cassetteplayer hda laserdiscplayer} {
    if {[info commands ::$m] eq ""} continue
    set p ""
    catch {set p [lindex [::$m] 1]}
    lappend r [list $m $p]
  }
  return $r
}
proc connectors {} {
  set r {}
  set all [machine_info pluggable]
  foreach c [machine_info connector] {
    set cls [machine_info connectionclass $c]
    set cur [string trim [lindex [split [plug $c] :] 1]]
    set opts {}
    foreach p $all {
      if {[machine_info connectionclass $p] eq $cls} {lappend opts [list $p [machine_info pluggable $p]]}
    }
    lappend r [list $c $cls $cur $opts]
  }
  return $r
}
proc states {} {
  set r {}
  catch {list_savestates}
  catch {savestate::list_savestates_raw} raw
  if {[catch {llength $raw}]} {set raw {}}
  foreach s $raw {lappend r [list [lindex $s 0] [lindex $s 1]]}
  return $r
}
proc settings {names} {
  set r {}
  foreach n $names {
    if {[catch {set v [set ::$n]}]} continue
    lappend r $n $v
  }
  return $r
}
proc chips {} {
  set r {}
  foreach d [machine_info sounddevice] {
    if {[info exists ::\${d}_volume]} {lappend r [list $d [set ::\${d}_volume]]}
  }
  return $r
}
proc trainers {} {
  catch {trainer}
  set t [trainer::load_trainers]
  return [lsort -dictionary [dict keys $t]]
}
proc trainer_items {name} {
  set t [trainer::load_trainers]
  set r {}
  set active [expr {$trainer::active_trainer eq $name}]
  set i 0
  foreach {n impl} [dict get $t $name items] {
    set on 0
    if {$active} {set on [lindex $trainer::items_active $i]}
    lappend r [list $n $on]
    incr i
  }
  return $r
}
}`;

// ---------- state ----------
const launch = JSON.parse(bridge.launchInfo ? bridge.launchInfo() : '{}');
const ui = { tab: 'game', wasPaused: false, title: '', consoleLog: [] };
const pauseOnMenu = () => localStorage.getItem('pauseOnMenu') !== 'off';

function gameBase() {
  const f = baseName(launch.cart || launch.disk || '') || (launch.machine || 'msx');
  return f.replace(/\.[^.]*$/, '').replace(/[^A-Za-z0-9가-힣_-]+/g, '_').slice(0, 40) || 'msx';
}

function toast(msg) {
  const t = $('toast'); t.textContent = msg; t.hidden = false;
  clearTimeout(toast.timer); toast.timer = setTimeout(() => { t.hidden = true; }, 2600);
}

function closeMenu() { ui.page = null; bridge.close(); }

// Called by OpenMSXActivity when the menu opens/closes.
window.onMenuOpen = () => {
  if (!ui.helpers) { ui.helpers = tcl(HELPERS).ok; }
  ui.wasPaused = tclOk('set pause', 'false') === 'true';
  if (pauseOnMenu()) tcl('set pause on');
  ui.title = tclOk('guess_title', '') || baseName(launch.cart || launch.disk || '') || 'openMSX';
  ui.subtitle = tclOk('machine_info config_name', launch.machine || '') +
    (pauseOnMenu() ? ' · 일시정지됨' : '');
  ui.page = null;
  render();
};
window.onMenuClose = () => {
  ui.page = null;
  if (pauseOnMenu() && !ui.wasPaused) tcl('set pause off');
};

// ---------- tabs ----------
const TABS = [
  ['game', '게임', renderGame],
  ['media', '미디어', renderMedia],
  ['video', '화면', renderVideo],
  ['sound', '소리', renderSound],
  ['input', '입력', renderInput],
  ['speed', '속도', renderSpeed],
  ['ext', '확장', renderExt],
  ['cheat', '치트', renderCheat],
  ['console', '콘솔', renderConsole],
];

function render() {
  const nav = $('tabs'); nav.textContent = '';
  if (ui.page) {
    nav.hidden = true;
    $('backBtn').hidden = false;
    $('title').textContent = ui.page.title;
    $('subtitle').textContent = ui.title;
    const body = $('body'); body.textContent = ''; body.scrollTop = 0;
    ui.page.fill(body);
    return;
  }
  nav.hidden = false;
  $('backBtn').hidden = true;
  $('title').textContent = ui.title;
  $('subtitle').textContent = ui.subtitle || '';
  for (const [id, label] of TABS) {
    nav.append(h('button', { class: 'tab' + (ui.tab === id ? ' on' : ''), role: 'tab',
      'aria-selected': ui.tab === id ? 'true' : 'false', onclick: () => { ui.tab = id; render(); } }, label));
  }
  const body = $('body'); body.textContent = ''; body.scrollTop = 0;
  const tab = TABS.find((t) => t[0] === ui.tab);
  tab[2](body);
}

const ICON = {
  play: '<path d="M7 4v16l13-8z" fill="currentColor" stroke="none"/>',
  reset: '<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/>',
  rewind: '<path d="M11 19 2 12l9-7v14zM22 19l-9-7 9-7v14z"/>',
  ff: '<path d="m13 19 9-7-9-7v14zM2 19l9-7-9-7v14z"/>',
  shot: '<rect x="3" y="6" width="18" height="14" rx="2"/><circle cx="12" cy="13" r="4"/><path d="M8 6l2-3h4l2 3"/>',
  power: '<path d="M12 2v10"/><path d="M5.6 6.6a8 8 0 1 0 12.8 0"/>',
  save: '<path d="M5 3h11l3 3v15H5z"/><path d="M8 3v6h8V3M8 21v-7h8v7"/>',
  exit: '<path d="M9 21H5V3h4M16 17l5-5-5-5M21 12H9"/>',
};
const svg = (name) => {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('fill', 'none'); s.setAttribute('stroke', 'currentColor');
  s.setAttribute('stroke-width', '2'); s.setAttribute('stroke-linecap', 'round'); s.setAttribute('aria-hidden', 'true');
  s.innerHTML = ICON[name]; return s;
};
const act = (icon, label, onclick, cls = '') => h('button', { class: 'act ' + cls, onclick }, svg(icon), label);

function settingsMap(names) {
  const l = tclList(tclOk('mobileui::settings {' + names.join(' ') + '}'));
  const m = {}; for (let i = 0; i + 1 < l.length; i += 2) m[l[i]] = l[i + 1]; return m;
}

// ---------- 게임: quick actions + save slots ----------
function renderGame(body) {
  const s = settingsMap(['fastforward']);
  const ff = s.fastforward === 'true' || s.fastforward === 'on';
  body.append(h('div', { class: 'label' }, '빠른 메뉴'),
    h('div', { class: 'actions' },
      act('play', '계속하기', closeMenu),
      act('rewind', '5초 되감기', () => {
        let r = tcl('reverse goback 5');
        if (!r.ok) {
          tcl('reverse start');
          toast('되감기 기록을 켰습니다. 이제부터 되감을 수 있어요');
        } else toast('5초 전으로 돌아갔습니다');
      }),
      act('ff', ff ? '빨리감기 끄기' : '빨리감기', () => {
        run('set fastforward ' + (ff ? 'off' : 'on'));
        if (!ff) closeMenu(); else render();
      }, ff ? 'on' : ''),
      act('reset', '리셋', () => { run('reset', '리셋했습니다'); closeMenu(); }),
      act('shot', '스크린샷', () => {
        const r = run('screenshot -prefix ' + q(gameBase() + '_'));
        if (r.ok) toast('저장: ' + baseName(r.result));
      }),
      act('exit', '게임 종료', () => bridge.quit(), 'warn')));

  body.append(h('div', { class: 'label' }, '상태 저장 · 불러오기 (' + gameBase() + ')'));
  const states = {};
  for (const e of tclList(tclOk('mobileui::states'))) { const [n, t] = tclList(e); states[n] = Number(t); }
  const box = h('div', { class: 'slots' });
  const slotName = (i) => i === 0 ? 'quicksave' : gameBase() + '_' + i;
  for (let i = 0; i <= 3; i++) {
    const name = slotName(i);
    const t = states[name];
    const when = t ? new Date(t * 1000).toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }) : '비어 있음';
    box.append(h('div', { class: 'slot' },
      h('b', null, i === 0 ? '빠른 저장' : '슬롯 ' + i),
      h('div', { class: 'sub' }, when),
      h('div', { class: 'btns' },
        h('button', { class: 'btn', onclick: () => { run('savestate ' + q(name), '저장했습니다'); render(); } }, '저장'),
        h('button', { class: 'btn primary', disabled: !t, onclick: () => {
          if (run('loadstate ' + q(name)).ok) { toast('불러왔습니다'); closeMenu(); }
        } }, '불러오기'))));
  }
  body.append(box,
    h('div', { class: 'row' }, '메뉴를 열면 일시정지',
      toggle(pauseOnMenu(), (on) => localStorage.setItem('pauseOnMenu', on ? 'on' : 'off'))));
}

// ---------- 미디어 ----------
const MEDIA_LABEL = { carta: ['카트리지 A', 'ROM'], cartb: ['카트리지 B', 'ROM'], diska: ['디스크 A', 'DSK'],
  diskb: ['디스크 B', 'DSK'], cassetteplayer: ['테이프', 'CAS'], hda: ['하드디스크', 'DSK'], laserdiscplayer: ['레이저디스크', 'CAS'] };

function renderMedia(body) {
  const slots = tclList(tclOk('mobileui::media')).map(tclList);
  if (!slots.length) body.append(h('p', { class: 'note' }, '이 기종에는 교체할 수 있는 미디어 슬롯이 없습니다.'));
  body.append(h('div', { class: 'label' }, '삽입된 미디어'));
  for (const [slot, path] of slots) {
    const [label, kind] = MEDIA_LABEL[slot] || [slot, 'ROM'];
    const btns = h('div', { class: 'btns' });
    if (slot !== 'hda') btns.append(h('button', { class: 'btn primary', onclick: () => pickMedia(slot, kind, label) }, path ? '교체' : '넣기'));
    if (path && slot !== 'hda') btns.append(h('button', { class: 'btn', onclick: () => {
      run(slot + ' eject', label + ' 꺼냄'); render();
    } }, '꺼내기'));
    if (slot === 'cassetteplayer' && path) btns.append(h('button', { class: 'btn', onclick: () => run('cassetteplayer rewind', '테이프를 처음으로') }, '처음'));
    body.append(h('div', { class: 'card' },
      h('div', { class: 'badge ' + kind }, kind === 'ROM' ? 'CART' : kind),
      h('div', { class: 'grow' }, h('div', { class: 'sub' }, label), h('div', { class: 'name' }, path ? baseName(path) : '비어 있음')),
      btns));
  }
  body.append(h('p', { class: 'note' }, '카트리지를 바꾸면 MSX를 리셋합니다. 디스크·테이프는 바로 바뀝니다. 목록은 라이브러리의 ROM 폴더에서 가져옵니다.'));
}

function pickMedia(slot, kind, label) {
  const files = JSON.parse(bridge.listMedia ? bridge.listMedia() : '[]').filter((f) => f.kind === kind);
  openPage(label + ' 넣기', (box) => {
    if (!files.length) { box.append(h('p', { class: 'note' }, 'ROM 폴더에 ' + kind + ' 파일이 없습니다.')); return; }
    for (const f of files) {
      box.append(h('button', { class: 'pick', onclick: () => {
        const r = run(slot + ' ' + q(f.path));
        if (r.ok) {
          if (kind === 'ROM') tcl('reset');
          toast(label + ': ' + f.name);
          closePage();
        }
      } }, h('div', { class: 'badge ' + kind }, kind === 'ROM' ? 'CART' : kind), h('div', { class: 'name' }, f.name)));
    }
  });
}

// ---------- 화면 ----------
const VIDEO_PRESETS = [
  ['픽셀', { scale_algorithm: 'simple', scanline: 0, blur: 0, glow: 0 }],
  ['CRT', { scale_algorithm: 'simple', scanline: 35, blur: 40, glow: 15 }],
  ['TV', { scale_algorithm: 'TV', scanline: 20, blur: 0, glow: 0 }],
  ['부드럽게', { scale_algorithm: 'hq', scanline: 0, blur: 0, glow: 0 }],
];
function renderVideo(body) {
  const names = ['scale_algorithm', 'scale_factor', 'scanline', 'blur', 'glow', 'noise', 'brightness', 'contrast', 'gamma', 'deinterlace', 'deflicker', 'horizontal_stretch'];
  const s = settingsMap(names);
  const seg = h('div', { class: 'seg' });
  for (const [label, p] of VIDEO_PRESETS) {
    const on = Object.entries(p).every(([k, v]) => String(s[k]) === String(v) || Number(s[k]) === v);
    seg.append(h('button', { class: 'btn' + (on ? ' on' : ''), onclick: () => {
      for (const [k, v] of Object.entries(p)) tcl('set ' + k + ' ' + v);
      render();
    } }, label));
  }
  body.append(h('div', { class: 'label' }, '스타일'), seg,
    h('div', { class: 'label' }, '세부 조정'),
    chipsRow('스케일러', 'scale_algorithm', s.scale_algorithm, [['simple', '기본'], ['ScaleNx', 'ScaleNx'], ['hq', 'hq'], ['RGBtriplet', 'RGB'], ['TV', 'TV']]),
    slider('스캔라인', 'scanline', s.scanline, 0, 100, 1, '%'),
    slider('번짐', 'blur', s.blur, 0, 100, 1, '%'),
    slider('잔광', 'glow', s.glow, 0, 100, 1, '%'),
    slider('노이즈', 'noise', s.noise, 0, 100, 1, '%'),
    slider('밝기', 'brightness', s.brightness, -100, 100, 1, ''),
    slider('대비', 'contrast', s.contrast, -100, 100, 1, ''),
    slider('감마', 'gamma', s.gamma, 0.1, 5, 0.05, ''),
    slider('가로 폭', 'horizontal_stretch', s.horizontal_stretch, 250, 320, 1, ''),
    switchRow('인터레이스 제거', 'deinterlace', s.deinterlace),
    switchRow('깜박임 줄이기', 'deflicker', s.deflicker));
}

// ---------- 소리 ----------
function renderSound(body) {
  const s = settingsMap(['master_volume', 'mute']);
  body.append(h('div', { class: 'label' }, '전체'),
    slider('음량', 'master_volume', s.master_volume, 0, 100, 1, ''),
    switchRow('음소거', 'mute', s.mute));
  const chips = tclList(tclOk('mobileui::chips')).map(tclList);
  if (chips.length) {
    body.append(h('div', { class: 'label' }, '음원 칩별 음량'));
    for (const [d, v] of chips) body.append(slider(d, d + '_volume', v, 0, 100, 1, ''));
  }
}

// ---------- 입력 · 연결 ----------
const CONNECTOR_LABEL = { joyporta: '조이스틱 포트 A', joyportb: '조이스틱 포트 B', printerport: '프린터 포트',
  'msx-midi-in': 'MIDI 입력', 'msx-midi-out': 'MIDI 출력', cassetteport: '카세트 포트', 'audio-knight': '오디오' };
function renderInput(body) {
  body.append(h('div', { class: 'label' }, '텍스트 입력 (BASIC 명령 등)'));
  const inp = h('input', { class: 'search', placeholder: '예: RUN"GAME.BAS"', autocapitalize: 'characters', spellcheck: 'false' });
  const form = h('form', { class: 'seg', onsubmit: (e) => {
    e.preventDefault();
    if (!inp.value) return;
    if (run('type ' + q(inp.value + '\r')).ok) { toast('입력했습니다'); inp.value = ''; closeMenu(); }
  } }, inp, h('button', { class: 'btn primary', type: 'submit' }, '입력 후 Enter'));
  body.append(form);

  body.append(h('div', { class: 'label' }, '포트에 꽂힌 장치'));
  for (const [c, , cur, opts] of tclList(tclOk('mobileui::connectors')).map(tclList)) {
    const options = [['', '(비어 있음)']].concat(tclList(opts).map(tclList).map(([p, desc]) => [p, p + (desc ? ' · ' + desc.split('\n')[0].slice(0, 40) : '')]));
    const seg = h('div', { class: 'seg' });
    for (const [v, l] of options) {
      seg.append(h('button', { class: 'btn' + (v === cur ? ' on' : ''), title: l, onclick: () => {
        if (run(v ? 'plug ' + c + ' ' + q(v) : 'unplug ' + c).ok) {
          toast((CONNECTOR_LABEL[c] || c) + ': ' + (v || '비움')); render();
        }
      } }, v || '비움'));
    }
    body.append(h('div', { class: 'block' }, h('div', { class: 'blocklabel' }, CONNECTOR_LABEL[c] || c), seg));
  }
  body.append(h('p', { class: 'note' }, '화면 조이패드·키보드는 joystick1 / keyjoystick1 로 들어갑니다. 게임이 조이스틱을 못 읽으면 포트 A에 다른 장치를 꽂아 보세요.'));
}

// ---------- 속도 ----------
function renderSpeed(body) {
  const s = settingsMap(['speed', 'fastforward_speed', 'minframeskip', 'maxframeskip', 'fastforward']);
  body.append(h('div', { class: 'label' }, '에뮬레이션 속도'),
    slider('기본 속도', 'speed', s.speed, 10, 300, 5, '%'),
    slider('빨리감기 속도', 'fastforward_speed', s.fastforward_speed, 100, 1000, 25, '%'),
    switchRow('빨리감기', 'fastforward', s.fastforward),
    h('div', { class: 'label' }, '느린 기기용'),
    slider('최소 프레임 건너뛰기', 'minframeskip', s.minframeskip, 0, 10, 1, ''),
    slider('최대 프레임 건너뛰기', 'maxframeskip', s.maxframeskip, 0, 30, 1, ''),
    h('p', { class: 'note' }, '속도를 바꿔도 MSX 소프트웨어는 차이를 알 수 없습니다. 프레임 건너뛰기는 화면이 끊길 때만 올리세요.'));
}

// ---------- 확장 ----------
function renderExt(body) {
  const exts = tclList(tclOk('list_extensions'));
  body.append(h('div', { class: 'label' }, '꽂힌 확장 기기'));
  if (!exts.length) body.append(h('p', { class: 'note' }, '없음'));
  for (const e of exts) {
    body.append(h('div', { class: 'card' }, h('div', { class: 'badge EXT' }, 'EXT'),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, e)),
      h('div', { class: 'btns' }, h('button', { class: 'btn', onclick: () => { run('remove_extension ' + q(e), e + ' 제거'); render(); } }, '빼기'))));
  }
  body.append(h('button', { class: 'btn primary', style: 'width:100%;margin-top:8px', onclick: pickExtension }, '확장 기기 추가'),
    h('p', { class: 'note' }, '실행 중에 꽂으면 리셋해야 인식하는 기기가 많습니다. 자주 쓰는 구성은 라이브러리의 머신 프로필에 저장하세요.'));
}
function pickExtension() {
  const all = tclList(tclOk('openmsx_info extensions'));
  openPage('확장 기기 추가', (box) => {
    const search = h('input', { class: 'search', type: 'search', placeholder: '이름 검색 (예: fmpac, scc, ide)' });
    const list = h('div');
    const draw = () => {
      list.textContent = '';
      const f = search.value.trim().toLowerCase();
      for (const e of all.filter((x) => !f || x.toLowerCase().includes(f)).slice(0, 80)) {
        list.append(h('button', { class: 'pick', onclick: () => {
          const r = run('ext ' + q(e));
          if (r.ok) { toast(e + ' 추가 · 필요하면 리셋하세요'); closePage(); }
        } }, h('div', { class: 'badge EXT' }, 'EXT'), h('div', { class: 'name' }, e)));
      }
    };
    search.oninput = draw;
    box.append(search, list); draw();
  });
}

// ---------- 치트 (openMSX trainer) ----------
function renderCheat(body) {
  const names = tclList(tclOk('mobileui::trainers'));
  if (!names.length) { body.append(h('p', { class: 'note' }, '트레이너 목록을 읽지 못했습니다.')); return; }
  const guess = (ui.title || '').toLowerCase();
  const match = names.find((n) => guess && (n.toLowerCase() === guess || guess.includes(n.toLowerCase())));
  if (match) {
    body.append(h('div', { class: 'label' }, '지금 게임'),
      h('button', { class: 'pick', onclick: () => openTrainer(match) }, h('div', { class: 'badge' }, 'CHEAT'), h('div', { class: 'name' }, match)));
  }
  body.append(h('button', { class: 'btn', style: 'width:100%;margin-top:8px', onclick: () => { run('trainer deactivate', '치트 끔'); } }, '치트 모두 끄기'),
    h('div', { class: 'label' }, '모든 게임 (' + names.length + '개)'));
  const search = h('input', { class: 'search', type: 'search', placeholder: '게임 이름 검색' });
  const list = h('div');
  const draw = () => {
    list.textContent = '';
    const f = search.value.trim().toLowerCase();
    for (const n of names.filter((x) => !f || x.toLowerCase().includes(f)).slice(0, 60)) {
      list.append(h('button', { class: 'pick', onclick: () => openTrainer(n) }, h('div', { class: 'name' }, n)));
    }
  };
  search.oninput = draw;
  body.append(search, list); draw();
}
function openTrainer(name) {
  openPage('치트 · ' + name, (body) => {
    const items = tclList(tclOk('mobileui::trainer_items ' + q(name))).map(tclList);
    if (!items.length) body.append(h('p', { class: 'note' }, '항목이 없습니다.'));
    items.forEach(([n, on], i) => {
      body.append(h('div', { class: 'row' }, n, toggle(on === '1' || on === 'true', () => {
        run('trainer ' + q(name) + ' ' + (i + 1));
      })));
    });
    body.append(h('p', { class: 'note' }, 'openMSX 내장 트레이너입니다. 켜면 바로 적용됩니다.'));
  });
}

// ---------- 콘솔 ----------
function renderConsole(body) {
  const pre = h('pre', null, ui.consoleLog.join('\n') || 'openMSX Tcl 콘솔. 예: help, machine_info config_name');
  const inp = h('input', { placeholder: '명령', autocapitalize: 'off', autocorrect: 'off', spellcheck: 'false' });
  const form = h('form', { onsubmit: (e) => {
    e.preventDefault();
    const c = inp.value.trim(); if (!c) return;
    const r = tcl(c);
    ui.consoleLog.push('> ' + c, (r.ok ? '' : '오류: ') + r.result);
    if (ui.consoleLog.length > 400) ui.consoleLog.splice(0, ui.consoleLog.length - 400);
    pre.textContent = ui.consoleLog.join('\n'); pre.scrollTop = pre.scrollHeight; inp.value = '';
  } }, inp, h('button', { class: 'btn primary', type: 'submit', style: 'flex:none;padding:0 16px' }, '실행'));
  body.append(h('div', { class: 'console' }, pre, form),
    h('p', { class: 'note' }, '고급 사용자용입니다. 디버거·VDP 뷰어 같은 개발 도구는 모바일 메뉴에서 뺐고, 필요한 명령은 여기서 직접 실행할 수 있습니다.'),
    h('div', { class: 'label' }, '정보'),
    h('div', { class: 'row' }, '기종', h('span', { class: 'val' }, tclOk('machine_info config_name'))),
    h('div', { class: 'row' }, 'openMSX', h('span', { class: 'val' }, tclOk('openmsx_info version'))));
  setTimeout(() => { pre.scrollTop = pre.scrollHeight; }, 0);
}

// ---------- widgets ----------
function toggle(on, onchange) {
  const b = h('button', { class: 'switch' + (on ? ' on' : ''), role: 'switch', 'aria-checked': on ? 'true' : 'false' });
  b.onclick = () => { on = !on; b.classList.toggle('on', on); b.setAttribute('aria-checked', on ? 'true' : 'false'); onchange(on); };
  return b;
}
function switchRow(label, setting, value) {
  const on = value === 'true' || value === 'on';
  return h('div', { class: 'row' }, label, toggle(on, (v) => run('set ' + setting + ' ' + (v ? 'on' : 'off'))));
}
function slider(label, setting, value, min, max, step, unit) {
  if (value === undefined) return null;
  const v = Number(value);
  const out = h('span', { class: 'val' }, fmt(v, step) + unit);
  const r = h('input', { type: 'range', min, max, step, value: v, 'aria-label': label });
  r.oninput = () => { out.textContent = fmt(Number(r.value), step) + unit; };
  r.onchange = () => run('set ' + q(setting) + ' ' + r.value);
  return h('div', { class: 'row' }, h('span', null, label), r, out);
}
function fmt(v, step) { return step < 1 ? v.toFixed(2) : String(Math.round(v)); }
function chipsRow(label, setting, value, options) {
  if (value === undefined) return null;
  const seg = h('div', { class: 'seg' });
  for (const [v, l] of options) {
    seg.append(h('button', { class: 'btn' + (v === value ? ' on' : ''), onclick: () => { run('set ' + setting + ' ' + q(v)); render(); } }, l));
  }
  return h('div', { class: 'block' }, h('div', { class: 'blocklabel' }, label), seg);
}

// A deeper screen replaces the panel's content (back arrow returns), instead
// of opening another window on top.
function openPage(title, fill) { ui.page = { title, fill }; render(); }
function closePage() { ui.page = null; render(); }

$('closeBtn').onclick = closeMenu;
$('scrim').onclick = closeMenu;
$('backBtn').onclick = closePage;

// ---------- browser preview (no openMSX) ----------
function mockBridge() {
  const settings = { pause: 'false', fastforward: 'false', scale_algorithm: 'simple', scale_factor: 3, scanline: 0, blur: 0, glow: 0,
    noise: 0, brightness: 0, contrast: 0, gamma: 1.1, deinterlace: 'true', deflicker: 'false', horizontal_stretch: 272,
    master_volume: 75, mute: 'false', speed: 100, fastforward_speed: 400, minframeskip: 0, maxframeskip: 3 };
  const replies = {
    'guess_title': 'Nemesis 2', 'machine_info config_name': 'Panasonic_FS-A1GT', 'openmsx_info version': 'openMSX 21.0-dev',
    'mobileui::media': '{carta /sdcard/roms/nemesis2.rom} {cartb {}} {diska {}} {cassetteplayer {}}',
    'mobileui::states': '{quicksave 1765500000} {nemesis2_1 1765400000}',
    'mobileui::chips': '{PSG 21} {SCC 21} {MSX-MUSIC 21}',
    'mobileui::connectors': '{joyporta {Joystick Port} keyjoystick1 {{joystick1 {MSX joystick}} {keyjoystick1 {Key-joystick}} {mouse {MSX mouse}}}} {joyportb {Joystick Port} {} {{joystick2 {MSX joystick}} {mouse {MSX mouse}}}} {printerport {Printer Port} {} {{msx-printer {MSX printer}}}}',
    'list_extensions': 'fmpac',
    'openmsx_info extensions': 'fmpac scc scc+ ide gfx9000 moonsound Panasonic_FS-A1GT_Floppy msxdos2 megaflashromscc',
    'mobileui::trainers': '{Nemesis 2} {Nemesis 3} Aleste',
    'mobileui::trainer_items {Nemesis 2}': '{{lives} 1} {{power up} 0} {{invincible} 0}',
  };
  return {
    cmd(c) {
      let m = /^set (\S+) (.+)$/.exec(c);
      if (m) { settings[m[1]] = m[2]; return JSON.stringify({ ok: true, result: m[2] }); }
      m = /^set (\S+)$/.exec(c);
      if (m) return JSON.stringify({ ok: true, result: String(settings[m[1]]) });
      if (c.startsWith('mobileui::settings')) {
        const names = c.slice(c.indexOf('{') + 1, -1).split(' ');
        return JSON.stringify({ ok: true, result: names.map((n) => n + ' ' + settings[n]).join(' ') });
      }
      if (c in replies) return JSON.stringify({ ok: true, result: replies[c] });
      return JSON.stringify({ ok: true, result: '' });
    },
    close() { toast('(미리보기) 메뉴 닫기'); },
    quit() { toast('(미리보기) 종료'); },
    launchInfo() { return JSON.stringify({ machine: 'Panasonic_FS-A1GT', cart: '/sdcard/roms/nemesis2.rom' }); },
    listMedia() { return JSON.stringify([{ name: 'nemesis2.rom', path: '/r/nemesis2.rom', kind: 'ROM' }, { name: 'aleste.dsk', path: '/r/aleste.dsk', kind: 'DSK' }]); },
  };
}
if (!window.MSX) { document.body.style.background = '#2b3a55'; window.onMenuOpen(); }
