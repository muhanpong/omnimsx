// OmniMSX in-game menu. Runs in a WebView on top of the game screen and drives
// openMSX through window.MSX (OpenMSXActivity.Bridge -> openMSX control socket).
//
// The openMSX ImGui menu bar re-designed for touch, following the nine menu
// panel proposals (2026-12-12). Rules from Arthur: no drop-down menus and no
// floating windows. Choices are chips or full-width lists; deeper screens open
// as pages inside the docked panel with a back arrow; confirmations happen in
// place (press again) instead of dialogs; messages show in a status line under
// the header instead of a floating toast.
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
  if (!r.ok) status('실패: ' + r.result.split('\n')[0], true);
  else if (okMsg) status(okMsg);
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
function tclDict(s) { const l = tclList(s); const m = {}; for (let i = 0; i + 1 < l.length; i += 2) m[l[i]] = l[i + 1]; return m; }
const baseName = (p) => (p || '').split('/').pop();
const isOn = (v) => v === 'true' || v === 'on' || v === '1';

// Helper procs installed once in openMSX, so each screen needs one round trip.
// mobileui::autosave is also meant for the activity's onPause.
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
proc mapper {slot} {
  if {[catch {dict get [machine_info media $slot] mappertype} m]} {return ""}
  return $m
}
proc romtypes {} {
  set r {}
  foreach t [openmsx_info romtype] {
    set d ""; catch {set d [dict get [openmsx_info romtype $t] description]}
    lappend r [list $t $d]
  }
  return $r
}
proc vsources {} {
  set v ""; catch {set v $::videosource}
  set all {}; catch {set all [lindex [openmsx_info setting videosource] 2]}
  list $v $all
}
proc states {} {
  catch {list_savestates}
  set r {}
  if {[catch {savestate::list_savestates_raw} raw]} {set raw {}}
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
    set v ""; set b ""
    catch {set v [set ::\${d}_volume]}
    catch {set b [set ::\${d}_balance]}
    if {$v ne ""} {lappend r [list $d $v $b]}
  }
  return $r
}
proc trainers {} {
  catch {trainer}
  return [lsort -dictionary [dict keys [trainer::load_trainers]]]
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
proc tape {} {
  if {[info commands ::cassetteplayer] eq ""} {return {}}
  set pos 0; set len 0
  catch {set pos [cassetteplayer getpos]}
  catch {set len [cassetteplayer getlength]}
  return [list $pos $len]
}
proc freq {} {
  if {[catch {set f [expr {([vdpreg 9] & 2) ? 50 : 60}]}]} {return ""}
  return $f
}
proc autosave {base} {
  set d [file normalize $::env(OPENMSX_USER_DATA)/../savestates]
  foreach e {oms png} {if {[file exists $d/\${base}_auto.$e]} {catch {file rename -force $d/\${base}_auto.$e $d/\${base}_auto_prev.$e}}}
  if {[catch {savestate \${base}_auto}]} {return ""}
  return ok
}
proc analysis {} {
  set r ""
  catch {append r [cpuregs] "\\n"}
  catch {append r [disasm [reg pc] 10]}
  return $r
}
}`;

// ---------- state ----------
const launch = JSON.parse(bridge.launchInfo ? bridge.launchInfo() : '{}');
const ui = { tab: 'game', stack: [], scrolls: {}, view: '', wasPaused: false, title: '', subtitle: '', consoleLog: [],
  armed: null, undo: false, saveScope: 'game', advSeg: 'console' };
const pref = (k, d) => { const v = localStorage.getItem(k); return v === null ? d : v; };
const setPref = (k, v) => localStorage.setItem(k, v);
const pauseOnMenu = () => pref('pauseOnMenu', 'on') !== 'off';
const showAdvanced = () => pref('advanced', 'off') === 'on';

function gameBase() {
  if (bridge.gameBase) { try { const g = bridge.gameBase(); if (g) return g; } catch (e) { /* fall back */ } }
  const f = baseName(launch.cart || launch.disk || '') || (launch.machine || 'msx');
  return f.replace(/\.[^.]*$/, '').replace(/[^A-Za-z0-9가-힣_-]+/g, '_').slice(0, 40) || 'msx';
}

// Status line under the header (in place of a floating toast). With
// actions ([label, fn] chips: "지금 리셋", "음원 칩 ›") it stays until the next
// status or a chip is used, so the next step is one tap away.
function status(msg, bad, actions) {
  const s = $('status'); s.textContent = ''; s.hidden = !msg;
  s.classList.toggle('bad', !!bad && bad !== 'warn'); s.classList.toggle('warn', bad === 'warn');
  clearTimeout(status.timer);
  if (!msg) return;
  s.append(h('span', { class: 'msg' }, msg));
  if (actions && actions.length) {
    const box = h('span', { class: 'acts' });
    for (const [l, fn] of actions) box.append(h('button', { class: 'btn small', onclick: () => { s.hidden = true; fn(); } }, l));
    s.append(box);
  } else status.timer = setTimeout(() => { s.hidden = true; }, 6000);
}

function closeMenu() { ui.stack = []; bridge.close(); }
// Back to the library; onPause saves <game>_auto first, so 이어하기 continues.
function goHome() { if (bridge.home) bridge.home(); else bridge.quit(); }

// ---------- 게임별 기억: settings changed in the menu stick to this game ----------
// The menu notes the screen, sound and extension settings when it opens and,
// when it closes, stores what changed in the game's memory (OpenMSXActivity
// applies it on the next start, after the library's commands). Arthur's
// choice: remember automatically; 게임 탭 › 이 게임에 기억한 설정 forgets.
const MEM_KEYS = ['scale_algorithm', 'scanline', 'blur', 'glow', 'gamma', 'brightness', 'contrast', 'noise',
  'horizontal_stretch', 'deinterlace', 'deflicker', 'limitsprites', 'videosource', 'master_volume', 'mute', 'resampler'];
function memSnapshot() {
  const keys = MEM_KEYS.slice();
  for (const c of tclList(tclOk('mobileui::chips'))) { const d = tclList(c)[0]; if (d) keys.push(d + '_volume', d + '_balance'); }
  const settings = settingsMap(keys);
  const exts = tclList(tclOk('list_extensions')).map((e) => e.split(' ')[0]).sort();
  return { settings, exts };
}
function readMemory() { try { return JSON.parse(bridge.gameMemory ? bridge.gameMemory() : '{}') || {}; } catch (e) { return {}; } }
function memoryCount(m) { return Object.keys(m.settings || {}).length + (m.exts ? 1 : 0); }
function rememberChanges() {
  if (!bridge.setGameMemory || !ui.memBase) return;
  const now = memSnapshot(), base = ui.memBase;
  const mem = readMemory(); mem.settings = mem.settings || {};
  let changed = false;
  for (const [k, v] of Object.entries(now.settings)) {
    if (base.settings[k] !== undefined && base.settings[k] !== v) { mem.settings[k] = v; changed = true; }
  }
  if (now.exts.join(' ') !== base.exts.join(' ')) { mem.exts = now.exts; changed = true; }
  if (changed) bridge.setGameMemory(JSON.stringify(mem));
  ui.memBase = now;
}

// Called by OpenMSXActivity when the menu opens/closes.
window.onMenuOpen = () => {
  if (!ui.helpers) ui.helpers = tcl(HELPERS).ok;
  // The app pauses before calling this (OpenMSXActivity.pauseForMenu); the
  // preview has no app, so it pauses here.
  if (!bridge.setPauseOnMenu) { ui.wasPaused = isOn(tclOk('set pause', 'false')); if (pauseOnMenu()) tcl('set pause on'); }
  const paused = isOn(tclOk('set pause', 'false'));
  if (pref('autosave', 'on') === 'on') tcl('mobileui::autosave ' + q(gameBase()));
  if (pref('reverseAlways', 'off') === 'on' || pref('reverse:' + gameBase(), 'off') === 'on') {
    const st = tclDict(tclOk('reverse status'));
    if (st.status === 'disabled') tcl('reverse start');
  }
  try { ui.memBase = memSnapshot(); } catch (e) { ui.memBase = null; }
  ui.title = tclOk('guess_title', '') || baseName(launch.cart || launch.disk || '') || 'OmniMSX';
  ui.subtitle = tclOk('machine_info config_name', launch.machine || '') + (paused ? ' · 일시정지됨' : ' · 게임 진행 중');
  // Reopen: keep the last tab, start from its first screen.
  ui.stack = []; ui.scrolls = {}; ui.armed = null;
  readContext();
  render();
  perfNotice();
};
window.onMenuClose = () => {
  try { rememberChanges(); } catch (e) { /* keep closing */ }
  ui.stack = []; ui.armed = null;
  if (!bridge.setPauseOnMenu && pauseOnMenu() && !ui.wasPaused) tcl('set pause off');
};

// ---------- tabs ----------
function tabs() {
  const t = [
    ['game', '게임', renderGame],
    ['media', '미디어', renderMedia],
    ['video', '화면', renderVideo],
    ['sound', '소리', renderSound],
    ['input', '입력', renderInput],
    ['speed', '속도', renderSpeed],
    ['ext', '확장', renderExt],
    ['cheat', '치트' + (ui.cheatCount ? ' ' + ui.cheatCount : ''), renderCheat],
  ];
  if (showAdvanced()) t.push(['adv', '고급', renderAdvanced]);
  return t;
}

// The view key names what is on screen (a tab root or a page at a depth);
// its scroll position is kept, so a redraw stays put and ← comes back to
// where the page was left.
const topPage = () => ui.stack[ui.stack.length - 1] || null;
function viewKey() { const t = topPage(); return t ? ui.stack.length + ':' + t.key : 'tab:' + ui.tab; }
function render() {
  const nav = $('tabs'); nav.textContent = '';
  const body = $('body');
  if (ui.view) ui.scrolls[ui.view] = body.scrollTop;
  body.textContent = '';
  ui.view = viewKey();
  const y = ui.scrolls[ui.view] || 0;
  const restore = () => { body.scrollTop = y; requestAnimationFrame(() => { body.scrollTop = y; }); };
  const page = topPage();
  // Portrait 화면 tab: the panel takes the bottom 60% so the picture stays visible.
  $('panel').classList.toggle('half', !page && ui.tab === 'video');
  renderTabs(nav);
  renderThumbs();
  if (page) {
    $('backBtn').hidden = false;
    $('title').textContent = page.title;
    // path: 화면 › 호환성 · 성능 (the tab, then the pages under this one)
    const tabName = (tabs().find((t) => t[0] === ui.tab) || ['', ''])[1];
    $('subtitle').textContent = [tabName].concat(ui.stack.slice(0, -1).map((x) => x.title)).join(' › ');
    page.fill(body);
    relatedBlock(body, page.id);
    restore(); fade();
    return;
  }
  $('backBtn').hidden = true;
  $('title').textContent = ui.title; $('subtitle').textContent = ui.subtitle;
  if (ui.undo) body.append(undoBanner());
  tabs().find((t) => t[0] === ui.tab)[2](body);
  restore(); fade();
}

const TAB_ICON = { game: 'game', media: 'media', video: 'monitor', sound: 'sound', input: 'gamepad',
  speed: 'speed', ext: 'ext', cheat: 'cheat', adv: 'tools' };
// All tabs visible at once on the edge. Tapping the open tab again goes to
// its first screen, or to the top when already there.
function renderTabs(nav) {
  const list = tabs();
  if (!list.find((t) => t[0] === ui.tab)) ui.tab = 'game';
  nav.style.setProperty('--ntabs', list.length);
  for (const [id, text] of list) {
    const tb = h('button', { class: 'tab' + (ui.tab === id ? ' on' : ''), role: 'tab',
      'aria-selected': ui.tab === id ? 'true' : 'false', onclick: () => {
        if (ui.tab === id && !ui.stack.length) { const b = $('body'); b.scrollTop = 0; ui.scrolls[ui.view] = 0; fade(); return; }
        if (ui.tab === id) ui.scrolls['tab:' + id] = 0;
        ui.tab = id; ui.stack = []; ui.armed = null; render();
      } }, omniIcon(TAB_ICON[id] || 'more'), h('span', null, text));
    if (window.holdable) holdable(tb, () => tabHold(id));
    nav.append(tb);
  }
}

// Edge fade on the body while there is more below.
function fade() {
  const b = $('body');
  requestAnimationFrame(() => b.classList.toggle('fade', b.scrollTop + b.clientHeight < b.scrollHeight - 4));
}

// Thumb row: fixed above the tabs. 계속하기 (the one filled amber button)
// first, then the tab's most used actions.
function renderThumbs() {
  const box = $('thumbs'); box.textContent = '';
  const tb = (icon, text, onclick, cls, disabled) =>
    h('button', { class: 'tbtn' + (cls ? ' ' + cls : ''), onclick, disabled: !!disabled }, omniIcon(icon), h('span', null, text));
  box.append(tb('play', '계속하기', closeMenu, 'go'));
  if (topPage()) return;
  if (ui.tab === 'game') {
    const st = readStates(), quick = gameBase() + '_quick';
    box.append(
      holdable(tb('save', '빠른 저장', () => { run('savestate ' + q(quick), '빠른 저장 완료'); render(); }), saveItems),
      holdable(tb('load', '빠른 불러오기', () => { loadState(quick, '빠른 저장'); closeMenu(); }, 'load', !st[quick]), loadItems),
      tb('camera', '스크린샷', takeShot));
  } else if (ui.tab === 'media') {
    const slots = tclList(tclOk('mobileui::media')).map(tclList);
    if (slots.find(([s]) => s === 'diska')) box.append(tb('floppy', '디스크 바꾸기', () => openDevice('diska', 'DSK', '디스크 드라이브 A')));
    if (slots.find(([s]) => s === 'cassetteplayer')) box.append(tb('tape', '테이프', () => openDevice('cassetteplayer', 'CAS', '테이프')));
  } else if (ui.tab === 'video') {
    box.append(tb('monitor', '세부 조정', openVideoDetail));
  } else if (ui.tab === 'speed') {
    const ff = isOn(tclOk('set fastforward', 'false'));
    box.append(tb('ff', ff ? '빨리감기 끄기' : '빨리감기', () => { run('set fastforward ' + (ff ? 'off' : 'on')); if (!ff) closeMenu(); else render(); }, ff ? 'on' : ''));
  } else if (ui.tab === 'sound') {
    const m = isOn(tclOk('set mute', 'false'));
    box.append(tb(m ? 'sound' : 'mute', m ? '소리 켜기' : '음소거', () => { run('set mute ' + (m ? 'off' : 'on')); render(); }, m ? 'on' : ''));
  }
}

function takeShot() {
  const r = run('screenshot -prefix ' + q(gameBase() + '_'));
  if (r.ok) status('스크린샷 저장: ' + baseName(r.result), false,
    bridge.share ? [['공유', () => { if (!bridge.share(r.result.trim(), 'image/png')) status('공유할 수 없습니다', true); }]] : []);
}

// ---------- press and hold (hold.js) ----------
// Holding a tab offers that tab's most-used actions and pages; slide onto one
// and lift. Pages open inside the tab, so ← lands on the tab's first screen.
function inTab(tab, fn) { return () => { ui.tab = tab; ui.stack = []; ui.armed = null; render(); fn(); }; }
const item = (label, run, danger) => ({ label, run, danger });
function quickItems() {
  const st = readStates(), quick = gameBase() + '_quick';
  return [
    item('빠른 저장', () => { run('savestate ' + q(quick), '빠른 저장 완료'); render(); }),
    st[quick] ? item('빠른 불러오기 · ' + ago(st[quick]), () => { loadState(quick, '빠른 저장'); closeMenu(); }) : null,
  ];
}
function saveItems() {
  const st = readStates(), g = gameBase();
  const l = [item('빠른 저장', () => { run('savestate ' + q(g + '_quick'), '빠른 저장 완료'); render(); })];
  const nums = Object.keys(st).filter((n) => /^\d+$/.test(n.slice(g.length + 1)) && n.startsWith(g + '_')).sort();
  for (const n of nums.slice(0, 3)) l.push(item(stateLabel(n) + '에 덮어쓰기', () => { run('savestate ' + q(n), stateLabel(n) + '에 저장했습니다'); render(); }));
  let k = 1; while (st[g + '_' + k]) k++;
  l.push(item('+ 새로 저장 (' + k + ')', () => { run('savestate ' + q(g + '_' + k), '저장 ' + k + ' 만들었습니다'); render(); }));
  return l;
}
function loadItems() {
  const st = readStates(), g = gameBase();
  return Object.keys(st).filter((n) => n.startsWith(g + '_') && n !== g + '_undo').sort((a, b) => st[b] - st[a]).slice(0, 5)
    .map((n) => item(stateLabel(n) + ' · ' + ago(st[n]), () => { loadState(n, stateLabel(n)); closeMenu(); }));
}
function diskSetItems() {
  const slots = tclList(tclOk('mobileui::media')).map(tclList);
  const disk = slots.find(([sl, p]) => sl === 'diska' && p);
  if (!disk) return [];
  const stem = setStem(baseName(disk[1]));
  const set = mediaFiles('DSK').filter((f) => setStem(f.name) === stem);
  return set.length > 1 ? set.map((f, i) => f.path === disk[1] ? null
    : item('디스크 ' + (i + 1) + ' 넣기', () => { insertMedia('diska', 'DSK', f); render(); })) : [];
}
function tabHold(id) {
  switch (id) {
    case 'game': return [...quickItems(), item('5초 되감기', () => { if (run('reverse goback 5').ok) { status('5초 되감았습니다'); closeMenu(); } }),
      item('라이브러리로 나가기', goHome)];
    case 'media': {
      const slots = tclList(tclOk('mobileui::media')).map(tclList).filter(([sl]) => sl !== 'hda' && MEDIA_LABEL[sl]);
      return [...diskSetItems(), ...slots.slice(0, 4).map(([sl, path]) => {
        const [lab, kind] = MEDIA_LABEL[sl];
        return item(lab + (path ? ' 바꾸기' : ' 넣기'), inTab('media', () => openDevice(sl, kind, lab)));
      }), bridge.pickFiles ? item('새 파일 열기', () => pickPhone('')) : null];
    }
    case 'video': return [...(() => { const vs = vsources(); return vs.all.length > 1 ? vs.all.filter((v) => v !== vs.cur).map((v) => item('출력: ' + (VSRC_LABEL[v] || v), () => setVsource(v))) : []; })(),
      item('세부 설정', inTab('video', openVideoDetail)), item('호환성 · 성능', inTab('video', openCompat)),
      bridge.setOrientation ? item('가로로 고정', () => { bridge.setOrientation('landscape'); status('가로로 고정했습니다'); }) : null,
      bridge.setOrientation ? item('세로로 고정', () => { bridge.setOrientation('portrait'); status('세로로 고정했습니다'); }) : null];
    case 'sound': {
      const m = isOn(tclOk('set mute', 'off'));
      return [item(m ? '소리 켜기' : '음소거', () => { run('set mute ' + (m ? 'off' : 'on'), m ? '소리를 켰습니다' : '음소거했습니다'); render(); }),
        item('음원 칩', inTab('sound', openChips))];
    }
    case 'input': return [
      bridge.setControls ? item('화면 조이패드', () => { bridge.setControls('pad'); closeMenu(); }) : null,
      bridge.setControls ? item('MSX 키보드', () => { bridge.setControls('keys'); closeMenu(); }) : null,
      item('1P 장치', inTab('input', () => openPort('joyporta'))), item('조작 안내', inTab('input', openHelp))];
    case 'speed': {
      const ff = isOn(tclOk('set fastforward', 'off'));
      return [item(ff ? '빨리감기 끄기' : '빨리감기 켜기', () => { run('set fastforward ' + (ff ? 'off' : 'on')); if (!ff) closeMenu(); else render(); }),
        item('느린 기기용', inTab('speed', openSlow))];
    }
    case 'ext': return [item('확장 기기 더 꽂기', inTab('ext', () => pickExtension())), item('음원 확장 꽂기', inTab('ext', () => pickExtension('sound')))];
    default: return [];
  }
}

// ---------- page stack ----------
// Every drill-in pushes onto ui.stack; ← and Android back pop it (back to
// the page the link was on, at its scroll position and chip choices). A link
// to a page already on the stack goes back to it instead of stacking again.
function openPage(title, fill, id, args) {
  const key = (id || title) + (args ? ':' + JSON.stringify(args) : '');
  const at = ui.stack.findIndex((x) => x.key === key);
  if (at >= 0) ui.stack.length = at + 1;
  else { ui.stack.push({ id: id || '', key, title, fill, args }); delete ui.scrolls[ui.stack.length + ':' + key]; }
  ui.armed = null; render();
}
function closePage() { if (ui.stack.length) ui.stack.pop(); ui.armed = null; render(); }
// Android back (OpenMSXActivity): true when a page was closed, false at a
// tab's first screen so the activity closes the menu.
window.onBack = () => { if (!ui.stack.length) return false; closePage(); return true; };

// Linkable pages by id (related links, status chips).
const PAGES = {
  'game.rewind': () => openPage('되감기', renderRewind, 'game.rewind'),
  'video.detail': () => openVideoDetail(),
  'video.compat': () => openCompat(),
  'speed.slow': () => openSlow(),
  'sound.chips': () => openChips(),
  'ext.list': () => openExtList(),
  'video.gfx': () => { ui.stack = []; ui.tab = 'video'; render(); },
  'ext.add': (a) => pickExtension(a && a.filter),
  'input.port': (a) => openPort(a.port),
  'input.help': () => openHelp(),
};
function go(id, args) { if (PAGES[id]) PAGES[id](args || {}); }

// What the related links depend on, read once per menu open (and after
// actions that change it) so pages don't each ask the socket.
function readContext() {
  const exts = tclList(tclOk('list_extensions'));
  const sm = settingsMap(['accuracy', 'resampler', 'fullspeedwhenloading', 'limitsprites']);
  ui.ctx = { exts, power: powerMode(sm), loadFast: isOn(sm.fullspeedwhenloading), sprites: sm.limitsprites,
    drive: tclList(tclOk('mobileui::media')).map(tclList).some(([sl]) => sl === 'diska') };
  ui.perf = null;
  if (bridge.perfReport) { try { ui.perf = JSON.parse(bridge.perfReport() || 'null'); } catch (e) { ui.perf = null; } }
}
// Extensions: categories and display names shared with the launcher
// (extensions.js, generated by scripts/ext_cat.py from dist/extensions.json).
const EXT_META = new Map((window.OMNI_EXTENSIONS || []).map((e) => [e.id, e]));
// An inserted extension's name may carry a number ("fmpac2") when used twice.
const extMeta = (id) => EXT_META.get(id) || EXT_META.get(String(id).replace(/\d+$/, '')) || null;
const extName = (id) => (extMeta(id) || {}).name || id;
const extCat = (id) => (extMeta(id) || {}).cat || 'etc';
const isSoundExt = (id) => extCat(id) === 'sound';
const EXT_CATS = [['rec', '추천'], ['sound', '소리'], ['fdd', '디스크 드라이브'], ['hdd', '하드디스크·SD'], ['flash', '멀티롬·저장 카트리지'],
  ['mem', '메모리'], ['gfx', '그래픽'], ['comm', 'MIDI·통신'], ['jp', '일본어'], ['etc', '기타·개발용'], ['all', '전체']];
const EXT_CHIP_CATS = { flash: ['flash', 'sram'] };
const EXT_CAT_NAME = (c) => (EXT_CATS.find(([k]) => (EXT_CHIP_CATS[k] || [k]).includes(c)) || ['', '기타'])[1];
const EXT_FDD_ORDER = ['Panasonic_FS-FD1A', 'Sony_HBD-F1', 'Philips_VY_0010', 'Sony_HBD-50', 'Yamaha_FD-05', 'Toshiba_HX-F101PE'];
const EXT_REC = ['fmpac', 'scc', 'moonsound', '*fdd', 'ram4mb', 'gfx9000', 'MegaFlashROM_SCC+_SD'];
// ROMs found in the user's system ROM folder (sha1, as the launcher indexed them).
function romShas() {
  if (!bridge.systemRomSha1s) return null;
  try { return new Set(JSON.parse(bridge.systemRomSha1s())); } catch (e) { return null; }
}
function extUsable(id, shas) {
  const m = extMeta(id);
  if (!m || !m.roms || !m.roms.length || !shas) return true;
  return m.roms.every(([, list]) => list.some((x) => shas.has(x)));
}
const POWER_TEXT = { on: '절전 모드 켜짐', custom: '사용자 설정', off: '절전 모드 꺼짐' };
// Related links shown at the bottom of a drilled-in page (max 3, only when
// they apply). sub shows the target's current value.
const RELATED = {
  'video.compat': [
    { to: 'speed.slow', label: '느린 기기용', sub: (c) => POWER_TEXT[c.power] + ' · 프레임 건너뛰기' }],
  'video.detail': [
    { to: 'video.compat', label: '호환성 · 성능', sub: () => '스프라이트 깜박임' },
    { to: 'speed.slow', label: '느린 기기용', sub: (c) => POWER_TEXT[c.power] }],
  'speed.slow': [
    { to: 'video.compat', label: '스프라이트 깜박임 없애기', sub: (c) => (c.sprites !== undefined && !isOn(c.sprites) ? '켜짐' : '꺼짐') + ' · 화면 › 호환성' }],
  'sound.chips': [
    { to: 'ext.list', label: '확장 기기', sub: (c) => c.exts.length ? '꽂힘: ' + c.exts.join(', ') : '꽂힌 확장 없음' },
    { to: 'ext.add', args: { filter: 'sound' }, label: '음원 확장 더 꽂기', sub: () => 'FM-PAC, SCC, MoonSound…' }],
  'ext.list': [
    { to: 'video.gfx', when: (c) => c.exts.some((e) => /V9968|gfx9000/i.test(e)), label: '화면 출력', sub: () => '그래픽 칩마다 화면이 따로 · 화면 탭' },
    { to: 'sound.chips', when: (c) => c.exts.some(isSoundExt), label: '음원 칩', sub: () => '칩별 음량과 좌우 위치' }],
  'ext.add': [
    { to: 'sound.chips', when: (c) => c.exts.some(isSoundExt), label: '음원 칩', sub: () => '칩별 음량과 좌우 위치' }],
  'media.device': [
    { toggle: 'fullspeedwhenloading', when: (c, a) => a && a.kind !== 'ROM', label: '로딩 최고속', sub: () => '디스크·테이프를 읽는 동안 자동으로 최고속' }],
  'input.port': [
    { to: 'input.help', label: '조작 안내', sub: () => '화면 조이패드, F1~F5, STOP, GRAPH' }],
};
function relatedBlock(body, id) {
  const c = ui.ctx; const page = topPage();
  if (!c || !RELATED[id]) return;
  const prev = ui.stack.length > 1 ? ui.stack[ui.stack.length - 2].id : '';
  const rows = RELATED[id].filter((r) => r.to !== prev && (!r.when || r.when(c, page && page.args))).slice(0, 3);
  if (!rows.length) return;
  const box = h('div', { class: 'related' }, label('관련'));
  for (const r of rows) {
    if (r.toggle) {
      const on = r.toggle === 'fullspeedwhenloading' ? c.loadFast : false;
      box.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, h('span', null, r.label), h('div', { class: 'sub' }, r.sub(c))),
        toggle(on, (v) => { run('set ' + r.toggle + ' ' + (v ? 'on' : 'off')); c.loadFast = v; })));
    } else box.append(navRow(r.label, r.sub(c), () => go(r.to, r.args)));
  }
  body.append(box);
}

// ---------- widgets ----------
const ICON = {
  play: '<path d="M7 4v16l13-8z" fill="currentColor" stroke="none"/>',
  power: '<path d="M12 2v10"/><path d="M5.6 6.6a8 8 0 1 0 12.8 0"/>',
  save: '<path d="M5 3h11l3 3v15H5z"/><path d="M8 3v6h8V3M8 21v-7h8v7"/>',
  load: '<path d="M12 3v12M7 10l5 5 5-5"/><path d="M4 21h16"/>',
  undo: '<path d="M9 14 4 9l5-5"/><path d="M4 9h11a5 5 0 0 1 0 10h-3"/>',
};
// Media / kind badges with the design icon set (design v1 B).
const BADGE_ICON = { ROM: 'cart', DSK: 'floppy', CAS: 'tape', SAV: 'save', EXT: 'ext', JOY: 'gamepad' };
function badge(kind, icon) { return h('div', { class: 'badge ' + kind }, omniIcon(icon || BADGE_ICON[kind] || 'chip')); }
function svg(name) {
  if (window.OMNI_ICONS && OMNI_ICONS[name]) return omniIcon(name);
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('fill', 'none'); s.setAttribute('stroke', 'currentColor');
  s.setAttribute('stroke-width', '2'); s.setAttribute('stroke-linecap', 'round'); s.setAttribute('aria-hidden', 'true');
  s.innerHTML = ICON[name]; return s;
}
const label = (t) => h('div', { class: 'label' }, t);
const note = (t) => h('p', { class: 'note' }, t);

// Two-step button: the first press arms it (its label changes in place), the
// second press within 4 s does the action. Replaces confirmation dialogs.
function confirmBtn(key, text, armedText, action, cls = 'btn') {
  const armed = ui.armed === key;
  return h('button', { class: cls + (armed ? ' armed' : ''), onclick: () => {
    if (ui.armed === key) { ui.armed = null; action(); return; }
    ui.armed = key; render();
    clearTimeout(confirmBtn.timer);
    confirmBtn.timer = setTimeout(() => { if (ui.armed === key) { ui.armed = null; render(); } }, 4000);
  } }, armed ? armedText : text);
}
function chips(options, current, onpick, cls = '') {
  const seg = h('div', { class: 'seg ' + cls });
  for (const [v, l] of options) {
    seg.append(h('button', { class: 'btn' + (String(v) === String(current) ? ' on' : ''), onclick: () => onpick(v) }, l));
  }
  return seg;
}
function block(title, ...kids) { return h('div', { class: 'block' }, h('div', { class: 'blocklabel' }, title), ...kids); }
function navRow(text, sub, onclick) {
  return h('button', { class: 'navrow', onclick }, h('div', { class: 'grow' }, h('div', { class: 'name' }, text), sub ? h('div', { class: 'sub' }, sub) : null), h('span', { class: 'chev' }, '›'));
}
function toggle(on, onchange) {
  const b = h('button', { class: 'switch' + (on ? ' on' : ''), role: 'switch', 'aria-checked': on ? 'true' : 'false' });
  b.onclick = () => { on = !on; b.classList.toggle('on', on); b.setAttribute('aria-checked', on ? 'true' : 'false'); onchange(on); };
  return b;
}
// Missing setting: '' (nothing), not null; DOM append() would print "null".
function switchRow(text, setting, value, sub) {
  if (value === undefined) return '';
  return h('div', { class: 'row' }, h('div', { class: 'grow' }, h('span', null, text), sub ? h('div', { class: 'sub' }, sub) : null),
    toggle(isOn(value), (v) => run('set ' + setting + ' ' + (v ? 'on' : 'off'))));
}
// Slider with −/+ steppers (fine steps are hard to hit with a thumb).
function slider(text, setting, value, min, max, step, unit, onset) {
  if (value === undefined) return '';
  let v = Number(value);
  const out = h('span', { class: 'val' }, fmt(v, step) + unit);
  const r = h('input', { type: 'range', min, max, step, value: v, 'aria-label': text });
  const apply = (nv) => { v = Math.min(max, Math.max(min, nv)); r.value = v; out.textContent = fmt(v, step) + unit; run('set ' + q(setting) + ' ' + v); if (onset) onset(v); };
  r.oninput = () => { out.textContent = fmt(Number(r.value), step) + unit; };
  r.onchange = () => apply(Number(r.value));
  return h('div', { class: 'row slider' }, h('span', null, text),
    h('button', { class: 'step', 'aria-label': text + ' 줄이기', onclick: () => apply(v - step) }, '−'), r,
    h('button', { class: 'step', 'aria-label': text + ' 늘리기', onclick: () => apply(v + step) }, '+'), out);
}
function fmt(v, step) { return step < 1 ? v.toFixed(2) : String(Math.round(v)); }
function settingsMap(names) { return tclDict(tclOk('mobileui::settings {' + names.join(' ') + '}')); }

function ago(t) {
  if (!t) return '';
  const s = Math.max(0, Date.now() / 1000 - t);
  if (s < 60) return '방금';
  if (s < 3600) return Math.floor(s / 60) + '분 전';
  if (s < 86400) return Math.floor(s / 3600) + '시간 전';
  return new Date(t * 1000).toLocaleDateString('ko-KR', { month: 'numeric', day: 'numeric' });
}

// ---------- 게임: machine + save state + rewind ----------
function readStates() {
  const m = {};
  for (const e of tclList(tclOk('mobileui::states'))) { const [n, t] = tclList(e); m[n] = Number(t); }
  return m;
}
// loadstate replaces the machine (the rewind history goes with it), so the
// current state is saved as <game>_undo first; the banner loads it back.
function backupThen(action) {
  tcl('savestate ' + q(gameBase() + '_undo'));
  action();
  ui.undo = true;
}
function loadState(name, text) {
  backupThen(() => {
    if (run('loadstate ' + q(name)).ok) status((text || name) + ' 불러옴. 위의 띠로 되돌릴 수 있습니다');
  });
  render();
}
function undoBanner() {
  return h('div', { class: 'banner' }, svg('undo'), h('div', { class: 'grow' }, '불러오기·재시작 전으로 돌아갈 수 있습니다'),
    h('button', { class: 'btn primary', onclick: () => {
      if (run('loadstate ' + q(gameBase() + '_undo')).ok) status('되돌렸습니다');
      ui.undo = false; render();
    } }, '되돌리기'),
    h('button', { class: 'icon small', 'aria-label': '띠 닫기', onclick: () => { ui.undo = false; render(); } }, '✕'));
}

function renderGame(body) {
  // Machine (from the Machine panel: no separate tab, no pause button).
  const s = settingsMap(['firmwareswitch']);
  // Saves first (the thumb row has 계속하기, quick save/load, screenshot).
  renderSaves(body);
  body.append(navRow('되감기', rewindSub(), () => go('game.rewind')));

  body.append(label('기계'), chips([['power', '전원 껐다 켜기'], ['reset', '리셋']], '', (v) => {
    if (v === 'reset') { backupThen(() => run('reset')); status('리셋했습니다'); closeMenu(); }
    else { backupThen(() => { tcl('set power off'); tcl('set power on'); }); status('전원을 껐다 켰습니다'); closeMenu(); }
  }, 'wide'));
  if (s.firmwareswitch !== undefined) {
    body.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, '펌웨어 스위치', h('div', { class: 'sub' }, '전원을 껐다 켜면 적용')),
      toggle(isOn(s.firmwareswitch), (v) => run('set firmwareswitch ' + (v ? 'on' : 'off')))));
  }

  if (bridge.gameMemory) {
    const n = memoryCount(readMemory());
    body.append(label('이 게임에 기억'),
      h('div', { class: 'row' }, h('div', { class: 'grow' }, n ? '기억한 설정 ' + n + '개' : '기억한 설정 없음',
        h('div', { class: 'sub' }, '화면·소리·확장을 메뉴에서 바꾸면 이 게임에 저장돼 다음에도 그대로 시작합니다')),
        n ? confirmBtn('mem:clear', '지우기', '한 번 더', () => { bridge.setGameMemory('{}'); ui.memBase = memSnapshot(); status('다음 시작부터 기본 설정을 씁니다'); render(); }, 'btn small') : ''));
  }
  body.append(label('메뉴'),
    h('div', { class: 'row' }, '메뉴를 열면 일시정지', toggle(pauseOnMenu(), (on) => { setPref('pauseOnMenu', on ? 'on' : 'off'); if (bridge.setPauseOnMenu) bridge.setPauseOnMenu(on); })),
    h('div', { class: 'row' }, h('div', { class: 'grow' }, '자동 저장', h('div', { class: 'sub' }, '메뉴를 열 때와 앱을 벗어날 때 저장합니다')),
      toggle(pref('autosave', 'on') === 'on', (on) => { setPref('autosave', on ? 'on' : 'off'); if (bridge.setAutoSave) bridge.setAutoSave(on); })),
    h('div', { class: 'row' }, h('div', { class: 'grow' }, '고급 기능 보기', h('div', { class: 'sub' }, '콘솔과 분석 탭')),
      toggle(showAdvanced(), (on) => { setPref('advanced', on ? 'on' : 'off'); render(); })));
}

const STATE_LABEL = { quick: '빠른 저장', auto: '자동 저장', auto_prev: '자동 저장 (이전)', undo: '불러오기 전 상태' };
function stateLabel(name) {
  const g = gameBase() + '_';
  if (!name.startsWith(g)) return name;
  const k = name.slice(g.length);
  return STATE_LABEL[k] || ('저장 ' + k);
}

function renderSaves(body) {
  const st = readStates();
  const g = gameBase();
  const quick = g + '_quick', auto = g + '_auto';
  if (st[auto]) body.append(h('div', { class: 'sub autoline' }, '마지막 자동 저장 · ' + ago(st[auto])));
  if (st[quick]) body.append(h('div', { class: 'sub autoline' }, '빠른 저장 · ' + ago(st[quick])));
  body.append(chips([['game', '이 게임'], ['all', '모든 게임']], ui.saveScope, (v) => { ui.saveScope = v; render(); }));
  const names = Object.keys(st).filter((n) => ui.saveScope === 'all' || n.startsWith(g + '_')).sort((a, b) => st[b] - st[a]);
  if (!names.length) body.append(note('저장된 상태가 없습니다.'));
  for (const n of names) {
    body.append(h('button', { class: 'navrow', onclick: () => openState(n) },
      badge('SAV'),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, ui.saveScope === 'all' ? n : stateLabel(n)), h('div', { class: 'sub' }, ago(st[n]))),
      h('span', { class: 'chev' }, '›')));
  }
  // One row at the end of the list (design v1 follow-up c).
  body.append(h('button', { class: 'navrow addrow', onclick: () => {
    let n = 1; while (st[g + '_' + n]) n++;
    run('savestate ' + q(g + '_' + n), '저장 ' + n + ' 만들었습니다'); render();
  } }, svg('plus'), h('div', { class: 'grow' }, h('div', { class: 'name' }, '새로 저장'))));
}
function rewindSub() {
  const st = tclDict(tclOk('reverse status'));
  if (!st.status || st.status === 'disabled') return '기록 꺼짐';
  return '최근 ' + Math.round(Number(st.end) - Number(st.begin)) + '초 기록';
}

function openState(name) {
  openPage(stateLabel(name), (body) => {
    const t = readStates()[name];
    body.append(h('div', { class: 'card' }, badge('SAV'),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, name), h('div', { class: 'sub' }, t ? ago(t) : '없음'))));
    body.append(h('div', { class: 'stack' },
      confirmBtn('load:' + name, '불러오기', '한 번 더 누르면 불러옵니다', () => { ui.stack = []; loadState(name, stateLabel(name)); closeMenu(); }, 'btn primary wide'),
      confirmBtn('over:' + name, '지금 상태로 덮어쓰기', '한 번 더 누르면 덮어씁니다', () => { run('savestate ' + q(name), '덮어썼습니다'); render(); }, 'btn wide'),
      confirmBtn('del:' + name, '삭제', '한 번 더 누르면 삭제합니다', () => { run('delete_savestate ' + q(name), '삭제했습니다'); closePage(); }, 'btn wide danger')));
    if (bridge.share) body.append(h('button', { class: 'btn wide', onclick: () => { if (!bridge.share('savestates/' + name + '.oms', 'application/octet-stream')) status('공유할 수 없습니다', true); } }, '공유'),
      note('받는 쪽에 같은 게임 파일이 있으면 그대로 이어서 할 수 있습니다.'));
    body.append(note('불러오기 전에 지금 상태를 "불러오기 전 상태"로 자동 백업합니다.'));
  });
}

function renderRewind(body) {
  const st = tclDict(tclOk('reverse status'));
  if (!st.status || st.status === 'disabled') {
    const g = gameBase();
    body.append(h('div', { class: 'card col' },
      h('div', { class: 'name' }, '되감기 기록이 꺼져 있습니다'),
      h('div', { class: 'sub' }, '켜면 지난 플레이로 돌아갈 수 있습니다. 메모리와 배터리를 조금 더 씁니다.'),
      chips([['game', '이 게임만 켜기'], ['always', '항상 켜기']], '', (v) => {
        if (v === 'always') setPref('reverseAlways', 'on'); else setPref('reverse:' + g, 'on');
        run('reverse start', '되감기 기록을 켰습니다'); render();
      })));
    return;
  }
  const begin = Number(st.begin), end = Number(st.end), cur = Number(st.current);
  const pos = h('span', { class: 'val' }, '-' + Math.round(end - cur) + '초');
  const r = h('input', { type: 'range', class: 'scrub', min: begin, max: end, step: 0.1, value: cur, 'aria-label': '되감기 위치' });
  r.oninput = () => { pos.textContent = '-' + Math.round(end - Number(r.value)) + '초'; };
  r.onchange = () => { run('reverse goto ' + r.value); status('되감았습니다'); };
  body.append(h('div', { class: 'scrubbox' },
    h('div', { class: 'scrubhead' }, h('span', { class: 'sub' }, '처음 (' + Math.round(end - begin) + '초 전)'), pos, h('span', { class: 'sub' }, '지금')), r));
  body.append(chips([[5, '−5초'], [15, '−15초'], [30, '−30초']], '', (v) => {
    if (run('reverse goback ' + v).ok) { status(v + '초 되감았습니다'); render(); }
  }, 'wide'));
  body.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, '되감기 기록', h('div', { class: 'sub' }, '끄면 쌓인 기록이 지워집니다')),
    toggle(true, () => { setPref('reverse:' + gameBase(), 'off'); setPref('reverseAlways', 'off'); run('reverse stop', '되감기 기록을 껐습니다'); render(); })));
}

// ---------- 미디어: device rack ----------
const MEDIA_LABEL = { carta: ['카트리지 A', 'ROM'], cartb: ['카트리지 B', 'ROM'], diska: ['디스크 A', 'DSK'],
  diskb: ['디스크 B', 'DSK'], cassetteplayer: ['테이프', 'CAS'], hda: ['하드디스크', 'DSK'], laserdiscplayer: ['레이저디스크', 'CAS'] };

function mediaFiles(kind) { return JSON.parse(bridge.listMedia ? bridge.listMedia() : '[]').filter((f) => !kind || f.kind === kind); }
// "Game (Disk 2).dsk", "game-2.dsk", "game_side_b.dsk" -> "game"
function setStem(name) {
  return name.replace(/\.[^.]*$/, '').toLowerCase()
    .replace(/[\s_-]*[\[(]?\s*(disk|disc|side|d)?\s*[\s_-]*([0-9]+|[a-d])\s*(of\s*[0-9]+)?[\])]?$/i, '').trim();
}
function insertMedia(slot, kind, f) {
  const r = run(slot + ' ' + q(f.path));
  if (r.ok) {
    if (kind === 'ROM') tcl('reset');
    status((MEDIA_LABEL[slot] || [slot])[0] + ': ' + f.name + (kind === 'ROM' ? ' · 리셋함' : ''));
  }
  return r.ok;
}

function renderMedia(body) {
  const slots = tclList(tclOk('mobileui::media')).map(tclList);
  if (!slots.length) {
    body.append(note('이 기종에는 교체할 수 있는 미디어 슬롯이 없습니다.'));
    if (bridge.pickFiles) body.append(navRow('새 파일 열기', '휴대폰에서 상태 저장·리플레이·BASIC 텍스트 고르기', () => pickPhone('')));
    return;
  }
  const used = slots.filter(([, p]) => p), empty = slots.filter(([s, p]) => !p && s !== 'hda');

  // Disk set chips: the other disks of the inserted disk's set, one tap to swap.
  const disk = slots.find(([s, p]) => s === 'diska' && p);
  if (disk) {
    const stem = setStem(baseName(disk[1]));
    const set = mediaFiles('DSK').filter((f) => setStem(f.name) === stem);
    if (set.length > 1) {
      body.append(block('디스크 세트 (드라이브 A)', chips(set.map((f, i) => [f.path, '디스크 ' + (i + 1)]), disk[1], (p) => {
        const f = set.find((x) => x.path === p);
        if (isOn(tclOk('set led_FDD', 'off')) && ui.armed !== 'swap:' + p) {
          ui.armed = 'swap:' + p; status('드라이브가 읽는 중입니다. 같은 칩을 한 번 더 누르면 지금 바꿉니다');
          return;
        }
        ui.armed = null; insertMedia('diska', 'DSK', f); render();
      })));
    }
  }

  // Tape progress.
  const tape = slots.find(([s, p]) => s === 'cassetteplayer' && p);
  if (tape) {
    const [pos, len] = tclList(tclOk('mobileui::tape')).map(Number);
    const pct = len ? Math.min(100, Math.round(pos / len * 100)) : 0;
    const fast = isOn(tclOk('set fullspeedwhenloading', 'off'));
    body.append(block('테이프 · ' + baseName(tape[1]),
      h('div', { class: 'bar' }, h('div', { style: 'width:' + pct + '%' })),
      h('div', { class: 'sub' }, Math.round(pos || 0) + ' / ' + Math.round(len || 0) + '초' + (fast ? ' · 로딩 가속 켜짐' : '')),
      chips([['rewind', '처음으로']], '', () => { run('cassetteplayer rewind', '테이프를 처음으로 감았습니다'); render(); })));
  }

  // Devices in use: big rows.
  for (const [slot, path] of used) {
    const [lab, kind] = MEDIA_LABEL[slot] || [slot, 'ROM'];
    const btns = h('div', { class: 'btns' });
    if (bridge.share && (kind === 'DSK' || kind === 'CAS') && slot !== 'hda') {
      btns.append(h('button', { class: 'btn', 'aria-label': lab + ' 이미지 공유', onclick: () => { if (!bridge.share(path, 'application/octet-stream')) status('공유할 수 없습니다', true); } }, '공유'));
    }
    if (slot !== 'hda') {
      btns.append(slot.startsWith('cart')
        ? confirmBtn('eject:' + slot, '⏏', '리셋됨 · 한 번 더', () => { run(slot + ' eject'); tcl('reset'); status(lab + ' 꺼냄 · 리셋'); render(); })
        : h('button', { class: 'btn', 'aria-label': lab + ' 꺼내기', onclick: () => { run(slot + ' eject', lab + ' 꺼냄'); render(); } }, '⏏'));
    }
    body.append(h('div', { class: 'card' },
      badge(kind),
      holdable(h('button', { class: 'grow plain', onclick: () => { if (slot !== 'hda') openDevice(slot, kind, lab); } },
        h('div', { class: 'sub' }, lab + ' · 눌러서 바꾸기' + (slot === 'diska' ? ' · 길게 눌러 디스크 세트' : slot.startsWith('cart') ? ' · 길게 눌러 매퍼' : '')), h('div', { class: 'name' }, baseName(path))),
        () => [...(slot === 'diska' ? diskSetItems() : slot.startsWith('cart') ? mapperItems(slot, path) : []),
          slot !== 'hda' && bridge.pickFiles ? item('휴대폰에서 고르기', () => pickPhone(slot)) : null]),
      btns));
    if (slot.startsWith('cart')) {
      const m = tclOk('mobileui::mapper ' + slot);
      if (m) body.append(navRow('매퍼 · ' + m, savedMapper(slot) ? '직접 고름' : 'openMSX 추정 · 안 맞으면 바꾸기', () => openMapper(slot, path)));
    }
  }
  // Empty devices: one chip row.
  if (empty.length) {
    body.append(block('비어 있음', chips(empty.map(([s]) => [s, (MEDIA_LABEL[s] || [s])[0] + ' 넣기']), '', (s) => {
      const [lab, kind] = MEDIA_LABEL[s] || [s, 'ROM'];
      openDevice(s, kind, lab);
    })));
  }
  // Not in the library yet: the phone's own file picker. What it brings
  // goes the way a file sent from another app does (받은 파일).
  if (bridge.pickFiles) body.append(navRow('새 파일 열기', '휴대폰에서 디스크·롬·테이프·상태 저장 고르기', () => pickPhone('')));
  body.append(note('카트리지를 바꾸거나 빼면 MSX를 리셋합니다. 디스크·테이프는 바로 바뀝니다.'));
}

// Another ROM for cartridge A: a new game (recommended) or into this one.
function openSwap(it) {
  openPage(it.name, (body) => {
    const machine = tclOk('machine_info config_name', '');
    const home = bridge.homePath ? bridge.homePath('') : '';
    const rel = it.rel || (home && it.path.startsWith(home) ? it.path.slice(home.length).replace(/^\/+/, '') : it.path);
    body.append(h('div', { class: 'card' }, badge('ROM'), h('div', { class: 'grow' }, h('div', { class: 'name' }, it.name))),
      h('button', { class: 'btn wide primary', onclick: () => { status('저장하고 새 게임으로 시작합니다…'); bridge.switchToOn(rel, 'ROM', machine); } },
        '새 게임으로 시작', h('span', { class: 'sub' }, ' · ' + machine)),
      note('지금 게임은 자동 저장됩니다. 이 ROM은 라이브러리에서 따로 저장·이어하기되고, 이 기종을 그 게임의 기종으로 기억합니다.'),
      confirmBtn('swap:' + it.path, '지금 게임에 꽂기', '리셋됩니다, 한 번 더', () => { if (insertMedia('carta', 'ROM', it)) { closePage(); closePage(); } }, 'btn wide'),
      note('저장과 이어하기는 지금 게임 이름으로 남습니다.'));
  }, 'media.swap', { path: it.path });
}

function openDevice(slot, kind, lab) {
  ui.devScope = null;
  openPage(lab, (body) => {
    const me = topPage();
    const cur = tclList(tclOk('mobileui::media')).map(tclList).find(([s]) => s === slot);
    if (cur && cur[1]) body.append(h('div', { class: 'card' }, badge(kind),
      h('div', { class: 'grow' }, h('div', { class: 'sub' }, '지금 꽂힘'), h('div', { class: 'name' }, baseName(cur[1])))));
    const files = mediaFiles(kind);
    const stem = setStem(baseName((cur && cur[1]) || launch.cart || launch.disk || ''));
    const mine = files.filter((f) => stem && setStem(f.name) === stem);
    ui.devScope = ui.devScope || (mine.length ? 'game' : 'all');
    body.append(chips([['game', '이 게임 (' + mine.length + ')'], ['all', '전체 (' + files.length + ')']], ui.devScope, (v) => { ui.devScope = v; render(); }));
    const search = h('input', { class: 'search', type: 'search', placeholder: '파일 이름 검색', value: me.q || '' });
    const list = h('div');
    const draw = () => {
      list.textContent = '';
      const f = search.value.trim().toLowerCase();
      const src = ui.devScope === 'game' ? mine : files;
      const items = src.filter((x) => !f || x.name.toLowerCase().includes(f)).slice(0, 100);
      if (!items.length) list.append(note(bridge.pickFiles ? '라이브러리에 맞는 파일이 없습니다. 아래에서 휴대폰의 파일을 고르세요.' : '파일이 없습니다. 라이브러리에서 가져오세요.'));
      if (kind === 'DSK' && !ui.ctx.drive) list.prepend(h('div', { class: 'reason' }, '이 기종엔 디스크 드라이브가 없습니다',
        h('button', { class: 'btn small', onclick: () => go('ext.add', { filter: 'fdd' }) }, '디스크 드라이브 확장 ›')));
      for (const it of items) {
        const pick = () => { if (insertMedia(slot, kind, it)) closePage(); };
        // Cartridge A is the game itself: another ROM there starts as a game
        // of its own (its own saves, this machine remembered for it).
        if (slot === 'carta' && kind === 'ROM' && bridge.switchToOn) {
          list.append(h('button', { class: 'pick', onclick: () => openSwap(it) }, badge(kind), h('div', { class: 'name' }, it.name)));
          continue;
        }
        list.append(kind === 'ROM' && cur && cur[1]
          ? confirmBtn('ins:' + it.path, it.name, it.name + ' · 리셋됩니다, 한 번 더', pick, 'pick')
          : h('button', { class: 'pick', onclick: pick }, badge(kind), h('div', { class: 'name' }, it.name)));
      }
    };
    search.oninput = () => { me.q = search.value; draw(); };
    if (ui.devScope === 'all') body.append(search);
    body.append(list); draw();
    if (bridge.pickFiles) body.append(navRow('휴대폰에서 다른 파일 고르기', '고르면 바로 ' + lab + '에 넣습니다', () => pickPhone(slot)));
  }, 'media.device', { slot, kind });
}

// ---------- 받은 파일 (another app sent a file while this game runs) ----------
// OpenMSXActivity pauses, opens the menu and calls onIncoming(json list).
// A disk of the same set as the one in drive A is put in by default;
// anything else starts as a new game (this one is auto-saved first).
window.onIncoming = (json, pickFor) => {
  let list = [];
  try { list = JSON.parse(json); } catch (e) { return; }
  if (!list.length) return;
  readContext();
  openPage('받은 파일', (body) => {
    const slots = tclList(tclOk('mobileui::media')).map(tclList);
    const slot = (n) => slots.find(([sl]) => sl === n);
    const disk = slot('diska');
    // Not in the library yet (only a link to the original): keep them?
    // Keeping is the recommended choice; the box makes it the rule.
    const asking = list.filter((f) => f.ask);
    if (asking.length && bridge.keepReceived) {
      const decide = (mode) => {
        let paths = [];
        try { paths = JSON.parse(bridge.keepReceived(JSON.stringify(asking.map((f) => f.rel)), JSON.stringify(asking.map((f) => f.kind)), mode, mode === 'keep' && !!ui.keepAlways)); } catch (e) { paths = []; }
        asking.forEach((f, i) => {
          const nr = paths[i];
          if (nr && nr !== f.rel) { f.path = bridge.homePath ? bridge.homePath(nr) : f.path; f.rel = nr; }
          f.ask = false;
        });
        status(mode === 'keep' ? '라이브러리에 보관했습니다' : '원래 파일을 그대로 씁니다');
        render();
      };
      body.append(h('div', { class: 'card' }, h('div', { class: 'grow' }, h('div', { class: 'name' }, '라이브러리에 보관할까요?'),
        h('div', { class: 'sub' }, '보관하면 OmniMSX/share/software 아래 roms·disks·tapes에 복사됩니다. 보관하지 않으면 원래 파일을 가리키는 링크만 남깁니다.'))));
      const box = h('input', { type: 'checkbox' });
      box.checked = !!ui.keepAlways;
      box.onchange = () => { ui.keepAlways = box.checked; };
      body.append(h('button', { class: 'btn wide primary', onclick: () => decide('keep') }, '라이브러리에 보관 (추천)'),
        h('label', { class: 'row check' }, box, h('span', { class: 'grow' }, '앞으로 항상 라이브러리에 보관 (묻지 않기)')),
        h('button', { class: 'btn wide', onclick: () => decide('once') }, '보관하지 않고 쓰기'));
    }
    for (const f of list) {
      const card = h('div', { class: 'card' }, badge(f.kind === 'ROM' || f.kind === 'DSK' || f.kind === 'CAS' ? f.kind : 'EXT'),
        h('div', { class: 'grow' }, h('div', { class: 'name' }, f.name)));
      body.append(card);
      // Picked from a device page (휴대폰에서 고르기): that device first.
      const want = pickFor && MEDIA_LABEL[pickFor] && MEDIA_LABEL[pickFor][1] === f.kind && slot(pickFor) && pickFor !== 'carta' ? pickFor : '';
      if (want && want !== 'diska' && want !== 'cassetteplayer') {
        body.append(h('button', { class: 'btn wide primary', onclick: () => { if (insertMedia(want, f.kind, f)) { closePage(); closeMenu(); } } },
          MEDIA_LABEL[want][0] + '에 넣기', f.kind === 'ROM' ? h('span', { class: 'sub' }, ' · 리셋') : null));
      }
      const sw = (primary) => h('button', { class: 'btn wide' + (primary && !want ? ' primary' : ''), onclick: () => { status('저장하고 전환합니다…'); bridge.switchTo(f.rel, f.kind); } },
        '새 게임으로 전환', h('span', { class: 'sub' }, ' · 지금 게임은 자동 저장'));
      if (f.kind === 'DSK') {
        const same = disk && disk[1] && setStem(baseName(disk[1])) === setStem(f.name);
        if (disk && want !== 'diskb') {
          body.append(h('button', { class: 'btn wide' + (same || want === 'diska' ? ' primary' : ''), onclick: () => { if (insertMedia('diska', 'DSK', f)) { closePage(); closeMenu(); } } },
            '디스크 A에 넣기', same ? h('span', { class: 'sub' }, ' · 같은 게임의 다른 디스크') : null));
        }
        body.append(sw(!same));
      } else if (f.kind === 'ROM') {
        const b = slot('cartb');
        body.append(sw(true));
        if (b && !b[1] && want !== 'cartb') body.append(h('button', { class: 'btn wide', onclick: () => { if (insertMedia('cartb', 'ROM', f)) { closePage(); closeMenu(); } } }, '카트리지 B에 꽂고 리셋'));
      } else if (f.kind === 'CAS') {
        if (slot('cassetteplayer')) body.append(h('button', { class: 'btn wide primary', onclick: () => { if (insertMedia('cassetteplayer', 'CAS', f)) { closePage(); closeMenu(); } } }, '테이프에 넣기'));
        body.append(sw(!slot('cassetteplayer')));
      } else if (f.kind === 'OMS') {
        const stem = f.name.replace(/\.oms$/i, '');
        body.append(h('button', { class: 'btn wide primary', onclick: () => { loadState(stem, f.name); closePage(); closeMenu(); } }, '이 상태 불러오기'),
          note('저장된 기종과 게임으로 바뀝니다. 지금 상태는 되돌리기 띠로 돌아갈 수 있습니다.'));
      } else if (f.kind === 'OMR') {
        const stem = f.name.replace(/\.omr$/i, '');
        body.append(h('button', { class: 'btn wide primary', onclick: () => {
          backupThen(() => run('reverse loadreplay ' + q(stem), '리플레이를 재생합니다')); closePage(); closeMenu();
        } }, '리플레이 재생'));
      } else if (f.kind === 'BIOS') {
        body.append(note('시스템 ROM(BIOS)으로 가져왔습니다. 다음에 게임을 시작할 때부터 이 ROM이 필요한 기종을 쓸 수 있습니다.'));
      } else if (f.kind === 'TXT') {
        const text = bridge.readText ? bridge.readText(f.path) : '';
        body.append(h('pre', { class: 'preview' }, text.split('\n').slice(0, 12).join('\n') || '(미리보기 없음)'),
          h('button', { class: 'btn wide primary', onclick: () => { if (run('type_from_file ' + q(f.path)).ok) { closePage(); closeMenu(); } } }, '지금 게임에 입력'),
          note('BASIC 화면에서 키보드로 치듯 입력합니다. 멈추려면 리셋하세요.'));
      }
    }
  }, 'file.incoming');
};

// ---------- 휴대폰에서 고르기 (the phone's file picker, in a game) ----------
// slot '' = 새 파일 열기 on the media tab: any files, several at once; they
// go the 받은 파일 way. A device page's slot: one file, put straight in when
// it fits that device and needs no question. Same keep/link rule as files
// sent from another app (Intake): the saved choice, else the 받은 파일 page asks.
function pickPhone(slot) {
  if (!bridge.pickFiles) return;
  bridge.pickFiles(slot || '', !slot);
}
window.onPicking = (n) => status(n > 1 ? '파일 ' + n + '개를 가져오는 중…' : '파일을 가져오는 중…');
window.onPicked = (json, slot) => {
  let r = {};
  try { r = JSON.parse(json); } catch (e) { return; }
  if (r.error) { status('파일 선택기를 열 수 없습니다', true); return; }
  const files = r.files || [];
  readContext();
  if (!files.length) {
    if (r.bios) status('시스템 ROM(BIOS) ' + r.bios + '개를 가져왔습니다 · 다음 게임부터 그 기종을 쓸 수 있습니다');
    else status(r.failed ? '파일을 읽지 못했습니다' : 'MSX 파일이 아닙니다 (롬·디스크·테이프·상태 저장·리플레이·텍스트)', true);
    return;
  }
  const lab = slot && MEDIA_LABEL[slot];
  const f = files[0];
  if (lab && files.length === 1 && !f.ask && f.kind === lab[1]) {
    // Cartridge A is the game itself: new game (recommended) or into this one.
    if (slot === 'carta' && bridge.switchToOn) { openSwap(f); return; }
    if (insertMedia(slot, f.kind, f)) { const top = topPage(); if (top && top.id === 'media.device') closePage(); else render(); }
    return;
  }
  window.onIncoming(JSON.stringify(files), slot || '');
  status(files.length > 1 ? '고른 파일 ' + files.length + '개 · 어떻게 쓸지 고르세요' : '고른 파일 · 어떻게 쓸지 고르세요');
};

// ---------- 카트리지 매퍼 ----------
// openMSX guesses the mapper (softwaredb by sha1, else a heuristic). When it
// guesses wrong the game hangs or shows garbage; re-inserting the same file
// with -romtype fixes it. The choice is kept per game (MSX.setRomType ->
// filesDir/ui/romtype/<game>, passed as -romtype on the next start).
const COMMON_MAPPERS = [['KonamiSCC', '코나미 SCC'], ['Konami', '코나미'], ['ASCII8', 'ASCII 8K'], ['ASCII16', 'ASCII 16K'], ['ASCII16X', 'ASCII 16K X'], ['Mirrored', '일반 (작은 ROM)']];
function savedMapper(slot) { return slot === 'carta' && bridge.romType ? bridge.romType() : ''; }
function setMapper(slot, path, type) {
  let ok = false;
  backupThen(() => {
    ok = run(slot + ' insert ' + q(path) + (type ? ' -romtype ' + type : '')).ok;
    if (ok) tcl('reset');
  });
  if (!ok) return;
  if (slot === 'carta' && bridge.setRomType) bridge.setRomType(type || '');
  status((type ? '매퍼 ' + type + ' 적용' : '매퍼 자동 추정') + ' · 카트리지를 다시 꽂고 리셋했습니다' + (slot === 'carta' ? '. 다음 실행에도 적용됩니다' : ''), false,
    [['계속하기', closeMenu]]);
  render();
}
function mapperItems(slot, path) {
  const cur = tclOk('mobileui::mapper ' + slot);
  const l = COMMON_MAPPERS.filter(([t]) => t !== cur).slice(0, 4).map(([t, lab]) => item(lab + ' (' + t + ')', () => setMapper(slot, path, t)));
  if (savedMapper(slot)) l.push(item('자동 추정으로', () => setMapper(slot, path, '')));
  l.push(item('매퍼 전체 목록 ›', () => openMapper(slot, path)));
  return l;
}
function openMapper(slot, path) {
  const all = tclList(tclOk('mobileui::romtypes')).map(tclList);
  openPage('매퍼 · ' + (MEDIA_LABEL[slot] || [slot])[0], (body) => {
    const me = topPage();
    const cur = tclOk('mobileui::mapper ' + slot), saved = savedMapper(slot);
    body.append(block('지금', h('div', { class: 'name' }, cur || '알 수 없음'),
      note(saved ? '이 게임에 직접 고른 매퍼입니다.' : 'openMSX가 추정한 매퍼입니다. 게임이 멈추거나 화면이 깨지면 다른 매퍼를 골라 보세요.')));
    body.append(block('자주 쓰는 매퍼', chips(COMMON_MAPPERS.map(([t, lab]) => [t, lab]), cur, (t) => setMapper(slot, path, t)),
      saved ? chips([['', '자동 추정으로 되돌리기']], 'x', () => setMapper(slot, path, '')) : null,
      note('바꾸면 카트리지를 다시 꽂고 리셋합니다. 바꾸기 전 상태는 되돌리기 띠로 돌아갈 수 있습니다.')));
    const search = h('input', { class: 'search', type: 'search', placeholder: '매퍼 검색 (예: konami, ascii, msx-dos2)', value: me.q || '' });
    const list = h('div');
    const draw = () => {
      list.textContent = '';
      const f = search.value.trim().toLowerCase();
      for (const [t, d] of all.filter(([t, d]) => !f || (t + ' ' + d).toLowerCase().includes(f)).slice(0, 120)) {
        list.append(h('button', { class: 'pick' + (t === cur ? ' on' : ''), onclick: () => setMapper(slot, path, t) },
          badge('ROM', 'chip'), h('div', { class: 'grow' }, h('div', { class: 'name' }, t), h('div', { class: 'sub' }, d))));
      }
    };
    search.oninput = () => { me.q = search.value; draw(); };
    body.append(label('전체 매퍼 (' + all.length + ')'), search, list); draw();
  }, 'media.mapper', { slot });
}

// ---------- 그래픽 확장: V9968 (HRA! 카트리지) / V9990 (GFX9000) ----------
// Both are extensions (V9968 also exists as FS-A1GT/A1ST_V9968 machines that
// replace the main VDP). Each extra chip is its own openMSX video source; the
// screen shows one at a time (setting videosource).
const GFX_EXT = [['HRA_V9968', 'V9968', 'HRA! V9968 카트리지 · 포트 0x88'], ['gfx9000', 'V9990 (GFX9000)', 'Sunrise GFX9000 · 포트 0x60']];
const VSRC_LABEL = { MSX: 'MSX 본체', V9968: 'V9968', GFX9000: 'V9990', Video9000: 'Video9000', Laserdisc: '레이저디스크' };
function vsources() { const [cur, all] = tclList(tclOk('mobileui::vsources')); return { cur: cur || '', all: tclList(all || '') }; }
function setVsource(v) { if (run('set videosource ' + q(v)).ok) status('화면 출력: ' + (VSRC_LABEL[v] || v)); render(); }
function gfxPlug(id, on) {
  const name = (GFX_EXT.find((g) => g[0] === id) || [id, id])[1];
  if (on) {
    if (!run('ext ' + q(id)).ok) return;
    readContext();
    status(name + ' 꽂음 · 리셋해야 소프트웨어가 인식합니다', false,
      [['지금 리셋', () => { backupThen(() => run('reset')); status('리셋했습니다'); render(); }]]);
  } else {
    const inst = tclList(tclOk('list_extensions')).find((e) => e === id || e.startsWith(id + ' '));
    if (inst && run('remove_extension ' + q(inst)).ok) status(name + ' 뺐습니다');
    readContext();
  }
  render();
}
function graphicsBlock() {
  const exts = tclList(tclOk('list_extensions'));
  const machine = tclOk('machine_info config_name', '');
  const box = h('div');
  if (/V9968/i.test(machine)) box.append(note('이 기종은 본체 VDP가 V9968입니다.'));
  for (const [id, name, sub] of GFX_EXT) {
    const on = exts.some((e) => e === id || e.startsWith(id + ' '));
    box.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, name, h('div', { class: 'sub' }, sub)), toggle(on, (v) => gfxPlug(id, v))));
  }
  const vs = vsources();
  if (vs.all.length > 1) {
    box.append(label('화면 출력'), chips(vs.all.map((v) => [v, VSRC_LABEL[v] || v]), vs.cur, setVsource),
      note('그래픽 칩마다 화면이 따로 나옵니다. 게임이 검은 화면이면 출력을 바꿔 보세요.'));
  }
  return block('그래픽 칩', box);
}

// ---------- 화면 ----------
const VIDEO_PRESETS = [
  ['선명', { scale_algorithm: 'simple', scanline: 0, blur: 0, glow: 0 }],
  ['CRT', { scale_algorithm: 'simple', scanline: 35, blur: 40, glow: 15 }],
  ['TV', { scale_algorithm: 'TV', scanline: 20, blur: 0, glow: 0 }],
  ['부드럽게', { scale_algorithm: 'hq', scanline: 0, blur: 0, glow: 0 }],
];
const MONITORS = [['normal', '컬러'], ['monochrome_white', '흑백'], ['monochrome_green', '녹색'], ['monochrome_amber', '호박']];

const ORIENT = [['auto', '자동'], ['landscape', '가로'], ['portrait', '세로']];
function renderVideo(body) {
  const s = settingsMap(['scale_algorithm', 'scanline', 'blur', 'glow', 'brightness']);
  const preset = VIDEO_PRESETS.find(([, p]) => Object.entries(p).every(([k, v]) => Number(s[k]) === v || String(s[k]) === String(v)));
  body.append(block('스타일', chips(VIDEO_PRESETS.map(([l]) => [l, l]), preset ? preset[0] : '', (l) => {
    for (const [k, v] of Object.entries(VIDEO_PRESETS.find((p) => p[0] === l)[1])) tcl('set ' + k + ' ' + v);
    render();
  })));
  const mon = tclOk('monitor_type', 'normal').trim();
  body.append(block('색', chips(MONITORS, mon, (v) => { run('monitor_type ' + v); render(); })));
  const f = tclOk('mobileui::freq');
  if (f) body.append(block('주사율', chips([['50', '50Hz'], ['60', '60Hz']], f, (v) => { if (v !== f) { run('toggle_freq'); render(); } })));
  body.append(graphicsBlock());
  body.append(slider('밝기', 'brightness', s.brightness, -100, 100, 5, ''),
    navRow('세부 조정', '주사선, 번짐, 잔광, 노이즈, 대비, 감마', openVideoDetail),
    navRow('호환성 · 성능', '스프라이트 깜박임', openCompat));
  // Set once and rarely touched: below the picture settings.
  screenBlocks(body);
}
function screenBlocks(body) {
  // Desktop: the game window has no title bar and no menu bar, so its size
  // and full screen are set here; Alt + drag moves it.
  if (bridge.platform === 'desktop') {
    const full = isOn(tclOk('set fullscreen', 'false').trim());
    const sf = tclOk('set scale_factor', '2').trim();
    body.append(block('게임 창',
      chips([['1', '1배'], ['2', '2배'], ['3', '3배'], ['4', '4배']], full ? '' : sf, (v) => {
        if (full) run('set fullscreen off');
        run('set scale_factor ' + v); render();
      }),
      h('div', { class: 'row' }, h('div', { class: 'grow' }, '전체 화면', h('div', { class: 'sub' }, '게임 중 Alt+Enter로도 바꿉니다')),
        toggle(full, (v) => { run('set fullscreen ' + (v ? 'on' : 'off')); render(); })),
      note('창을 옮기려면 Alt를 누른 채 게임 화면을 끕니다. 메뉴는 F10 또는 오른쪽 아래 ☰ 버튼(마우스를 움직이면 나타남)으로 엽니다.')));
  }
  if (bridge.orientation) {
    const o = bridge.orientation();
    body.append(block('화면 방향', chips(ORIENT, o, (v) => { bridge.setOrientation(v); status(v === 'auto' ? '휴대폰 방향을 따라 돌아갑니다' : (v === 'portrait' ? '세로' : '가로') + '로 고정했습니다'); render(); }),
      note('게임 화면 오른쪽 위 회전 버튼으로도 바꿉니다. 세로에서는 아래에 조이패드와 키보드가 나옵니다.')));
  }
  if (bridge.systemBars) {
    const sb = JSON.parse(bridge.systemBars());
    body.append(block('상태 표시줄 · 내비게이션 바',
      h('div', { class: 'row' }, h('div', { class: 'grow' }, '숨기기', h('div', { class: 'sub' }, '가장자리에서 쓸어 넘기면 잠깐 나타납니다')),
        toggle(sb.hide, (v) => { bridge.setSystemBars(v, sb.cutout); status(v ? '바를 숨겼습니다' : '바를 보입니다'); render(); })),
      h('div', { class: 'row' }, h('div', { class: 'grow' }, '노치 영역까지 쓰기', h('div', { class: 'sub' }, '끄면 게임 화면과 버튼이 노치를 피합니다')),
        toggle(sb.cutout, (v) => { bridge.setSystemBars(sb.hide, v); render(); }))));
  }
}
function openVideoDetail() {
  openPage('화면 세부 조정', (body) => {
    const s = settingsMap(['scale_algorithm', 'scanline', 'blur', 'glow', 'noise', 'contrast', 'gamma', 'horizontal_stretch', 'deinterlace', 'deflicker']);
    body.append(block('스케일러', chips([['simple', '기본'], ['ScaleNx', 'ScaleNx'], ['hq', 'hq'], ['RGBtriplet', 'RGB'], ['TV', 'TV']], s.scale_algorithm,
      (v) => { run('set scale_algorithm ' + v); render(); })));
    const simple = s.scale_algorithm === 'simple';
    body.append(
      slider('주사선', 'scanline', s.scanline, 0, 100, 5, '%'),
      simple ? slider('번짐', 'blur', s.blur, 0, 100, 5, '%') : '',
      slider('잔광', 'glow', s.glow, 0, 100, 5, '%'),
      slider('노이즈', 'noise', s.noise, 0, 100, 5, '%'),
      slider('대비', 'contrast', s.contrast, -100, 100, 5, ''),
      slider('감마', 'gamma', s.gamma, 0.1, 5, 0.05, ''),
      slider('가로 폭', 'horizontal_stretch', s.horizontal_stretch, 250, 320, 2, ''),
      switchRow('인터레이스 제거', 'deinterlace', s.deinterlace),
      switchRow('깜박임 줄이기', 'deflicker', s.deflicker));
  }, 'video.detail');
}
function openCompat() {
  openPage('호환성 · 성능', (body) => {
    const s = settingsMap(['limitsprites']);
    body.append(
      h('div', { class: 'row' }, h('div', { class: 'grow' }, '스프라이트 깜박임 없애기', h('div', { class: 'sub' }, '한 줄 스프라이트 제한을 풉니다. 일부 게임은 화면이 달라질 수 있습니다')),
        toggle(s.limitsprites !== undefined && !isOn(s.limitsprites), (on) => { run('set limitsprites ' + (on ? 'off' : 'on')); if (ui.ctx) ui.ctx.sprites = on ? 'off' : 'on'; })),
      note('절전 모드와 프레임 건너뛰기는 속도 › 느린 기기용에 있습니다.'));
  }, 'video.compat');
}

// ---------- 성능: 절전 모드 + 프레임 건너뛰기 (속도 › 느린 기기용) ----------
// 절전 모드 = accuracy line + resampler fast + maxframeskip 6. Moving the
// frameskip sliders by hand makes it "사용자 설정": turning 절전 off then
// leaves the user's frameskip alone. Turning it on saves the old values,
// turning it off puts them back.
function powerMode(sm) {
  const saving = sm.accuracy === 'line' && sm.resampler === 'fast';
  if (pref('frameskipCustom', '') === '1') return saving ? 'custom' : 'off';
  return saving ? 'on' : 'off';
}
function setPower(on) {
  const t = settingsMap(['minframeskip', 'maxframeskip']);
  const custom = pref('frameskipCustom', '') === '1';
  if (on) {
    tcl('set accuracy line'); tcl('set resampler fast');
    if (!custom) { setPref('frameskipSaved', t.minframeskip + ' ' + t.maxframeskip); tcl('set maxframeskip 6'); }
    status('절전 모드 켬');
  } else {
    tcl('set accuracy pixel'); tcl('set resampler blip');
    if (!custom) {
      const [mn, mx] = (pref('frameskipSaved', '0 3') || '0 3').split(' ');
      tcl('set minframeskip ' + Number(mn)); tcl('set maxframeskip ' + Number(mx));
    }
    status('절전 모드 끔');
  }
}
function perfLine() {
  const p = ui.perf;
  if (!p || !(p.slow || p.slowNow)) return null;
  let r = Number(p.ratio); if (r > 0 && r <= 1.5) r *= 100;
  return '이 기기에서 느려짐 감지' + (r ? ' · 평균 ' + Math.round(r) + '%' : '') + (p.fps ? ' · ' + Math.round(p.fps) + 'fps' : '');
}
// Menu open after slowdown: a quiet status line with the way to fix it.
function perfNotice() {
  const line = perfLine();
  if (!line || ui.perf.dismissed) return;
  status(line, 'warn', [['느린 기기용 ›', () => go('speed.slow')],
    ['다음에', () => { if (bridge.perfDismiss) bridge.perfDismiss(); if (ui.perf) ui.perf.dismissed = true; }]]);
}
function openSlow() {
  openPage('느린 기기용', (b) => {
    const sm = settingsMap(['accuracy', 'resampler', 'minframeskip', 'maxframeskip']);
    const mode = powerMode(sm);
    const line = perfLine();
    if (line) b.append(h('div', { class: 'reason' }, line));
    b.append(h('div', { class: 'row' }, h('div', { class: 'grow' }, '절전 모드',
      h('div', { class: 'sub' }, mode === 'custom' ? '사용자 설정 · 프레임 건너뛰기는 직접 정한 값을 씁니다' : '그리기 정확도·소리 품질을 낮추고 프레임을 건너뜁니다')),
      toggle(mode !== 'off', (on) => { setPower(on); if (ui.ctx) ui.ctx.power = on ? (pref('frameskipCustom', '') === '1' ? 'custom' : 'on') : 'off'; render(); })));
    const manual = () => { setPref('frameskipCustom', '1'); if (ui.ctx && ui.ctx.power === 'on') ui.ctx.power = 'custom'; };
    b.append(label('프레임 건너뛰기'),
      slider('최소 건너뛰기', 'minframeskip', sm.minframeskip, 0, 10, 1, '', manual),
      slider('최대 건너뛰기', 'maxframeskip', sm.maxframeskip, 0, 30, 1, '', manual),
      note('화면이 끊길 때만 올리세요.'));
    if (pref('frameskipCustom', '') === '1') {
      b.append(h('button', { class: 'btn wide', onclick: () => { setPref('frameskipCustom', ''); tcl('set minframeskip 0'); tcl('set maxframeskip ' + (mode === 'off' ? 3 : 6)); status('프레임 건너뛰기를 기본값으로 돌렸습니다'); render(); } }, '건너뛰기 기본값으로'));
    }
  }, 'speed.slow');
}

// ---------- 소리 ----------
function renderSound(body) {
  const s = settingsMap(['master_volume', 'mute']);
  body.append(slider('음량', 'master_volume', s.master_volume, 0, 100, 5, ''),
    switchRow('음소거', 'mute', s.mute),
    navRow('음원 칩', '칩별 음량과 좌우 위치', openChips));
}
function openChips() {
  openPage('음원 칩', (body) => {
    const list = tclList(tclOk('mobileui::chips')).map(tclList);
    if (!list.length) body.append(note('음원 칩 정보를 읽지 못했습니다.'));
    for (const [d, v, b] of list) {
      body.append(block(d, slider('음량', d + '_volume', v, 0, 100, 5, ''),
        b !== '' && b !== undefined ? chips([[-100, '왼쪽'], [0, '가운데'], [100, '오른쪽']], Number(b), (nv) => { run('set ' + q(d + '_balance') + ' ' + nv); render(); }) : null));
    }
  }, 'sound.chips');
}

// ---------- 입력 ----------
const PORT_LABEL = { joyporta: ['1P', '포트 A'], joyportb: ['2P', '포트 B'] };
const QUICK_DEVICES = [['msxjoystick', '가상 패드'], ['mouse', '마우스'], ['touchpad', '터치패드'], ['gunstick', '광선총'], ['', '비움']];
const DEVICE_NOTE = { mouse: '화면을 문지르면 커서가 움직입니다', touchpad: '화면을 누른 위치가 그대로 입력됩니다',
  gunstick: '화면을 눌러 조준하고 쏩니다', msxjoystick1: '화면 조이패드', msxjoystick2: '화면 조이패드 (2P)' };

function readConnectors() {
  return tclList(tclOk('mobileui::connectors')).map(tclList).map(([c, cls, cur, opts]) => ({ c, cls, cur, opts: tclList(opts || '').map(tclList) }));
}

const CONTROLS = [['pad', '조이패드'], ['keys', 'MSX 키보드'], ['hidden', '숨김']];
function renderInput(body) {
  if (bridge.controls) {
    const m = bridge.controls();
    body.append(block('화면 조작', chips(CONTROLS, m, (v) => { bridge.setControls(v); render(); }),
      note(m === 'hidden' ? '화면 조작을 숨겼습니다. 블루투스 패드·키보드를 쓸 때 좋습니다.'
        : '세로는 게임 화면 아래, 가로는 양옆(키보드는 아래)에 붙습니다. 조이패드의 ⌨, 키보드의 🎮로도 바꿉니다.')));
    if (bridge.padStyle && m !== 'hidden') {
      const [style, diag] = bridge.padStyle().split(' ');
      const kids = [chips([['dpad', 'D-pad'], ['stick', '스틱']], style, (v) => { bridge.setPadStyle(v, Number(diag)); render(); }),
        note(style === 'stick' ? '엄지가 닿은 곳이 중심이 됩니다. 떼지 않고 밀면 방향이 바뀌고, 가운데 근처는 멈춤입니다.'
          : '고정된 십자 키입니다. 대각선은 두 방향 사이를 누릅니다.')];
      if (style === 'stick') kids.push(label('대각선 범위'), chips([[30, '좁게'], [45, '보통'], [60, '넓게']], Number(diag),
        (v) => { bridge.setPadStyle('stick', v); render(); }),
        note('넓게: 대각선이 잘 들어갑니다(퍼즐·슈팅). 좁게: 상하좌우가 정확합니다(액션·RPG).'));
      body.append(block('방향 입력', ...kids));
    }
  }
  const conns = readConnectors();
  const ports = conns.filter((x) => PORT_LABEL[x.c]);
  const cards = h('div', { class: 'portcards' });
  for (const p of ports) {
    const [who, where] = PORT_LABEL[p.c];
    cards.append(h('button', { class: 'portcard', onclick: () => openPort(p.c) },
      h('div', { class: 'who' }, who), h('div', { class: 'name' }, p.cur || '비움'),
      h('div', { class: 'sub' }, where + ' · ' + (DEVICE_NOTE[p.cur] || '눌러서 바꾸기'))));
  }
  if (ports.length) body.append(cards);

  const s = settingsMap(['renshaturbo']);
  if (s.renshaturbo !== undefined) {
    const lv = [[0, '끔'], [30, '약'], [60, '중'], [100, '강']];
    const cur = lv.reduce((a, b) => (Math.abs(b[0] - s.renshaturbo) < Math.abs(a[0] - s.renshaturbo) ? b : a))[0];
    body.append(block('연사', chips(lv, cur, (v) => { run('set renshaturbo ' + v, '연사 ' + lv.find((x) => x[0] === v)[1]); render(); })));
  }

  const inp = h('input', { class: 'search', placeholder: '예: RUN"GAME.BAS"', autocapitalize: 'characters', spellcheck: 'false' });
  body.append(block('텍스트 입력 (BASIC 명령 등)', h('form', { class: 'seg', onsubmit: (e) => {
    e.preventDefault();
    if (!inp.value) return;
    if (run('type ' + q(inp.value + '\r')).ok) { status('입력했습니다'); inp.value = ''; closeMenu(); }
  } }, inp, h('button', { class: 'btn primary', type: 'submit' }, '입력 후 Enter'))));

  const others = conns.filter((x) => !PORT_LABEL[x.c] && x.c !== 'cassetteport' && !/midi|rs232|audio/i.test(x.c));
  if (others.length) body.append(navRow('기타 포트', others.map((x) => x.c).join(', '), () => openOtherPorts(others.map((x) => x.c))));
  body.append(navRow('조작 안내', '화면 조이패드, F1~F5, STOP, GRAPH', openHelp));
}

function openPort(port) {
  const [who, where] = PORT_LABEL[port];
  openPage(who + ' 장치 (' + where + ')', (body) => {
    const conns = readConnectors();
    const me = conns.find((x) => x.c === port);
    if (!me) return;
    const usedBy = {};
    for (const x of conns) if (x.c !== port && x.cur) usedBy[x.cur] = x.c;
    const n = port === 'joyportb' ? '2' : '1';
    const quick = QUICK_DEVICES.map(([v, l]) => [v === 'msxjoystick' ? 'msxjoystick' + n : v, l])
      .filter(([v]) => v === '' || me.opts.some(([p]) => p === v));
    const plug = (v) => {
      if (v && usedBy[v]) tcl('unplug ' + usedBy[v]);
      if (run(v ? 'plug ' + port + ' ' + q(v) : 'unplug ' + port).ok) status(who + ': ' + (v || '비움'));
      if (bridge.portsChanged) bridge.portsChanged();
      render();
    };
    body.append(chips(quick, me.cur, plug));
    const groups = [['특수 컨트롤러', /paddle|arkanoid|vaus|handle|mega|coleco|trackball|magic/i],
      ['멀티탭', /tap/i], ['동글', /dongle/i], ['그 밖의 장치', /./]];
    const rest = me.opts.filter(([p]) => !quick.some(([v]) => v === p));
    const shown = new Set();
    for (const [title, re] of groups) {
      const items = rest.filter(([p, d]) => !shown.has(p) && (re.test(p) || re.test(d || '')));
      if (!items.length) continue;
      body.append(label(title));
      for (const [p, d] of items) {
        shown.add(p);
        body.append(h('button', { class: 'pick' + (p === me.cur ? ' on' : ''), onclick: () => plug(p) },
          h('div', { class: 'grow' }, h('div', { class: 'name' }, p),
            h('div', { class: 'sub' }, usedBy[p] ? (PORT_LABEL[usedBy[p]] || [usedBy[p]])[0] + '에서 사용 중 · 누르면 옮김' : (d || '').split('\n')[0].slice(0, 70)))));
      }
    }
  }, 'input.port', { port });
}
function openOtherPorts(names) {
  openPage('기타 포트', (body) => {
    for (const x of readConnectors().filter((y) => names.includes(y.c))) {
      body.append(block(x.c === 'printerport' ? '프린터 포트' : x.c,
        chips([['', '비움']].concat(x.opts.map(([p]) => [p, p])), x.cur, (v) => { run(v ? 'plug ' + x.c + ' ' + q(v) : 'unplug ' + x.c); if (bridge.portsChanged) bridge.portsChanged(); render(); })));
    }
  });
}
function openHelp() {
  openPage('조작 안내', (body) => {
    body.append(
      block('화면 조이패드', note('세로는 게임 화면 아래, 가로는 양옆에 있습니다. 방향과 A·B는 MSX 조이스틱(1P)과 키보드(방향키, A=스페이스, B=M)에 함께 들어가서 어느 쪽 게임이든 움직입니다.')),
      block('F1~F5, STOP, ESC, RET', note('조이패드 윗줄에 있습니다. 시작할 때 F1이나 F5를 누르라는 게임이 많습니다. 길게 누르고 옆으로 밀면 F6~F10, CTRL+STOP을 고를 수 있습니다.')),
      block('MSX 키보드', note('조이패드의 "⌨ 키보드"를 누르면 전체 자판이 나옵니다. SHIFT·CTRL·GRAPH·CODE는 한 번 누르면 다음 키까지 눌린 채로 있습니다. 키보드 맨 위 "▼ 키보드 닫기"나 휴대폰 뒤로 버튼으로 넣습니다.')),
      block('라이브러리로', note('메뉴 맨 위 "라이브러리" 버튼. 나가기 전에 자동 저장되고 라이브러리의 "이어하기"로 이어집니다.')),
      block('디스크 여러 장', note('미디어 탭 맨 위 "디스크 세트" 칩으로 한 번에 바꿉니다.')),
      block('저장', note('게임 탭에서 빠른 저장·불러오기를 씁니다. 불러오기 전 상태는 자동으로 백업되어 되돌릴 수 있습니다.')));
  }, 'input.help');
}

// ---------- 속도 ----------
function renderSpeed(body) {
  const s = settingsMap(['speed', 'fastforward_speed', 'fastforward', 'fullspeedwhenloading']);
  const ff = isOn(s.fastforward);
  body.append(h('div', { class: 'bigrow' }, h('button', { class: 'big' + (ff ? ' on' : ''), onclick: () => {
    run('set fastforward ' + (ff ? 'off' : 'on'));
    if (!ff) closeMenu(); else render();
  } }, ff ? '빨리감기 끄기' : '빨리감기 켜기')));
  body.append(block('빨리감기 배속', chips([[200, '2배'], [400, '4배'], [1000, '최대']], Number(s.fastforward_speed), (v) => { run('set fastforward_speed ' + v); render(); })),
    block('기본 속도', chips([[50, '50%'], [100, '100%']], Number(s.speed), (v) => { run('set speed ' + v); render(); })),
    switchRow('로딩 최고속', 'fullspeedwhenloading', s.fullspeedwhenloading, '디스크·테이프를 읽는 동안 자동으로 최고속'),
    navRow('느린 기기용', (ui.ctx ? POWER_TEXT[ui.ctx.power] + ' · ' : '절전 모드 · ') + '프레임 건너뛰기' + (perfLine() ? ' · 느려짐 감지' : ''), openSlow),
    note('속도를 바꿔도 MSX 소프트웨어는 차이를 알 수 없습니다.'));
}

// ---------- 확장 ----------
function openExtList() { openPage('확장 기기', (body) => renderExt(body), 'ext.list'); }
function renderExt(body) {
  const exts = tclList(tclOk('list_extensions'));
  if (!exts.length) body.append(note('꽂힌 확장 기기가 없습니다.'));
  for (const e of exts) {
    body.append(h('div', { class: 'card' }, badge('EXT'),
      h('div', { class: 'grow' }, h('div', { class: 'name' }, extName(e)), h('div', { class: 'sub' }, EXT_CAT_NAME(extCat(e)))),
      h('div', { class: 'btns' }, confirmBtn('ext:' + e, '빼기', '한 번 더', () => { run('remove_extension ' + q(e), extName(e) + ' 뺐습니다'); readContext(); render(); }))));
    if (isSoundExt(e)) body.append(h('div', { class: 'seg' }, h('button', { class: 'btn', onclick: () => go('sound.chips') }, '음원 칩 ›')));
  }
  body.append(h('button', { class: 'btn primary wide', onclick: () => pickExtension() }, '확장 기기 추가'),
    note('실행 중에 꽂으면 리셋해야 인식하는 기기가 많습니다.'));
}
// 확장 기기 추가: every extension openMSX has, same chips and names as the
// launcher; the ones whose ROMs are missing go last, dimmed.
function pickExtension(filter) {
  const all = tclList(tclOk('openmsx_info extensions'));
  const shas = romShas();
  const ok = (id) => extUsable(id, shas);
  const fdd = EXT_FDD_ORDER.filter((id) => all.includes(id)).find(ok)
    || all.find((id) => extCat(id) === 'fdd' && ok(id)) || EXT_FDD_ORDER[0];
  const rec = EXT_REC.map((id) => (id === '*fdd' ? fdd : id)).filter((id) => all.includes(id));
  const inChip = (id, chip) => chip === 'all' || (chip === 'rec' ? rec.includes(id) : (EXT_CHIP_CATS[chip] || [chip]).includes(extCat(id)));
  openPage('확장 기기 추가', (box) => {
    const me = topPage();
    if (me.filter === undefined) me.filter = filter || 'rec';
    const search = h('input', { class: 'search', type: 'search', placeholder: '이름 검색 (예: FM-PAC, SCC, IDE)', value: me.q || '' });
    const list = h('div');
    const draw = () => {
      list.textContent = '';
      const f = search.value.trim().toLowerCase();
      const hit = all.filter((id) => inChip(id, me.filter) && (!f || (id + ' ' + extName(id) + ' ' + ((extMeta(id) || {}).type || '')).toLowerCase().includes(f)));
      const sorted = me.filter === 'rec' ? rec.filter((id) => hit.includes(id)).sort((a, b) => ok(b) - ok(a))
        : hit.slice().sort((a, b) => (ok(b) - ok(a)) || extName(a).localeCompare(extName(b)));
      if (!sorted.length) list.append(note('맞는 기기가 없습니다.'));
      for (const e of sorted) {
        const m = extMeta(e) || {};
        const sub = [EXT_CAT_NAME(extCat(e)), m.slot === undefined ? null : (m.slot ? '슬롯 1' : '슬롯 안 씀'), ok(e) ? null : 'ROM 필요'].filter(Boolean).join(' · ');
        list.append(h('button', { class: 'pick' + (ok(e) ? '' : ' need'), onclick: () => {
          if (!run('ext ' + q(e)).ok) return;
          readContext();
          const acts = [['지금 리셋', () => { backupThen(() => run('reset')); status('리셋했습니다'); render(); }]];
          closePage();
          // next steps, except the page we are already back on
          if (isSoundExt(e) && !(topPage() && topPage().id === 'sound.chips')) acts.push(['음원 칩 ›', () => go('sound.chips')]);
          if (extCat(e) === 'fdd') acts.push(['디스크 넣기 ›', () => { ui.stack = []; ui.tab = 'media'; render(); }]);
          status(extName(e) + ' 꽂음 · 리셋해야 인식하는 기기가 많습니다', false, acts);
        } }, badge('EXT'), h('div', { class: 'grow' }, h('div', { class: 'name' }, extName(e)), h('div', { class: 'sub' }, sub))));
      }
    };
    search.oninput = () => { me.q = search.value; draw(); };
    const row = chips(EXT_CATS.map(([k, l]) => [k, l + ' ' + all.filter((id) => inChip(id, k)).length]), me.filter, (v) => { me.filter = v; render(); }, 'scrollseg');
    box.append(search, row, list); draw();
    const on = row.querySelector('.on'); if (on) requestAnimationFrame(() => on.scrollIntoView({ inline: 'nearest', block: 'nearest' }));
  }, 'ext.add');
}

// ---------- 치트 (openMSX trainer) ----------
function renderCheat(body) {
  const names = tclList(tclOk('mobileui::trainers'));
  if (!names.length) { body.append(note('트레이너 목록을 읽지 못했습니다.')); return; }
  const guess = (ui.title || '').toLowerCase();
  ui.trainer = ui.trainer || names.find((n) => guess && (n.toLowerCase() === guess || guess.includes(n.toLowerCase()))) || '';
  if (ui.trainer) {
    body.append(h('div', { class: 'card' }, badge('', 'cheat'),
      h('div', { class: 'grow' }, h('div', { class: 'sub' }, '지금 게임'), h('div', { class: 'name' }, ui.trainer))));
    trainerItems(body, ui.trainer);
  } else {
    body.append(note('이 게임에 맞는 트레이너를 찾지 못했습니다.'));
  }
  body.append(navRow('다른 게임 찾기', names.length + '개 게임', () => openPage('트레이너 고르기', (b) => {
    const search = h('input', { class: 'search', type: 'search', placeholder: '게임 이름 검색' });
    const list = h('div');
    const draw = () => {
      list.textContent = '';
      const f = search.value.trim().toLowerCase();
      for (const n of names.filter((x) => !f || x.toLowerCase().includes(f)).slice(0, 80)) {
        list.append(h('button', { class: 'pick' + (n === ui.trainer ? ' on' : ''), onclick: () => { ui.trainer = n; closePage(); } }, h('div', { class: 'name' }, n)));
      }
    };
    search.oninput = draw; b.append(search, list); draw();
  })));
  body.append(h('button', { class: 'btn wide', onclick: () => { run('trainer deactivate', '치트를 모두 껐습니다'); ui.cheatCount = 0; render(); } }, '치트 모두 끄기'));
}
function trainerItems(body, name) {
  const items = tclList(tclOk('mobileui::trainer_items ' + q(name))).map(tclList);
  ui.cheatCount = items.filter(([, on]) => isOn(on)).length;
  items.forEach(([n, on], i) => {
    body.append(h('div', { class: 'row' }, n, toggle(isOn(on), (v) => {
      run('trainer ' + q(name) + ' ' + (i + 1));
      ui.cheatCount += v ? 1 : -1;
    })));
  });
}

// ---------- 고급: console + analysis ----------
function renderAdvanced(body) {
  body.append(chips([['console', '콘솔'], ['analysis', '분석']], ui.advSeg, (v) => { ui.advSeg = v; render(); }, 'segtop'));
  if (ui.advSeg === 'analysis') renderAnalysis(body); else renderConsole(body);
}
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
    h('div', { class: 'row' }, '기종', h('span', { class: 'val' }, tclOk('machine_info config_name'))),
    h('div', { class: 'row' }, 'openMSX', h('span', { class: 'val' }, tclOk('openmsx_info version'))));
  setTimeout(() => { pre.scrollTop = pre.scrollHeight; }, 0);
}
function renderAnalysis(body) {
  const broken = isOn(tclOk('debug breaked', '0'));
  body.append(h('div', { class: 'sub autoline' }, broken ? 'CPU 정지 @ ' + tclOk('format %04X [reg pc]') : 'CPU 실행 중'));
  body.append(h('pre', { class: 'mono' }, tclOk('mobileui::analysis', '레지스터를 읽지 못했습니다')));
  body.append(chips([['break', '⏸ 정지'], ['cont', '▶ 계속'], ['step', '스텝'], ['over', '넘기기'], ['back', '⏪ 뒤로']], '', (v) => {
    const cmd = { break: 'debug break', cont: 'debug cont', step: 'step_in', over: 'step_over', back: 'step_back' }[v];
    run(cmd); render();
  }, 'wide'));
  body.append(note('CPU가 멈춘 채 메뉴를 닫으면 자동으로 계속합니다. "뒤로"는 되감기 기록이 켜져 있어야 합니다.'));
}

// ---------- header ----------
$('closeBtn').onclick = () => { if (isOn(tclOk('debug breaked', '0'))) tcl('debug cont'); closeMenu(); };
$('scrim').onclick = $('closeBtn').onclick;
$('backBtn').onclick = closePage;
$('homeBtn').onclick = goHome;
$('backBtn').append(omniIcon('back')); $('homeBtn').append(omniIcon('library')); $('closeBtn').append(omniIcon('close'));
$('body').addEventListener('scroll', fade, { passive: true });

// ---------- browser preview (no openMSX) ----------
function mockBridge() {
  const settings = { pause: 'false', fastforward: 'false', scale_algorithm: 'simple', scanline: 0, blur: 0, glow: 0,
    noise: 0, brightness: 0, contrast: 0, gamma: 1.1, deinterlace: 'true', deflicker: 'false', horizontal_stretch: 272,
    master_volume: 75, mute: 'false', speed: 100, fastforward_speed: 400, minframeskip: 0, maxframeskip: 3,
    fullspeedwhenloading: 'true', renshaturbo: 0, limitsprites: 'true', accuracy: 'pixel', resampler: 'blip', firmwareswitch: 'false' };
  const now = Math.floor(Date.now() / 1000);
  const replies = {
    'guess_title': 'Nemesis 2', 'machine_info config_name': 'Panasonic_FS-A1GT', 'openmsx_info version': 'openMSX 21.0-dev',
    'mobileui::media': '{carta /x/roms/nemesis2.rom} {cartb {}} {diska /x/share/software/disks/sorcerian-1.dsk} {diskb {}} {cassetteplayer /x/t/game.cas}',
    'mobileui::states': `{nemesis2_quick ${now - 180}} {nemesis2_auto ${now - 20}} {nemesis2_1 ${now - 7200}} {aleste_1 ${now - 90000}}`,
    'mobileui::chips': '{PSG 21 0} {SCC 21 0} {MSX-MUSIC 21 0}',
    'mobileui::connectors': '{joyporta {Joystick Port} msxjoystick1 {{msxjoystick1 {MSX joystick}} {msxjoystick2 {MSX joystick}} {mouse {MSX mouse}} {touchpad {Touchpad}} {gunstick {Gun stick}} {paddle {MSX paddle}} {ninjatap {Ninja Tap}} {simple-dongle {Dongle}}}} {joyportb {Joystick Port} msxjoystick2 {{msxjoystick1 {MSX joystick}} {msxjoystick2 {MSX joystick}} {mouse {MSX mouse}}}} {printerport {Printer Port} {} {{msx-printer {MSX printer}}}}',
    'mobileui::tape': '34 120', 'mobileui::freq': '60', 'monitor_type': 'normal',
    'reverse status': 'status enabled begin 0 end 95.5 current 95.5 snapshots {} last_event 0',
    'list_extensions': 'fmpac gfx9000',
    'mobileui::mapper carta': 'KonamiSCC',
    'mobileui::romtypes': '{ASCII8 {ASCII 8kB}} {ASCII16 {ASCII 16kB}} {ASCII16X {ASCII-X 16kB}} {Konami {Konami MegaROM}} {KonamiSCC {Konami with SCC}} {Mirrored {Plain rom, mirrored (any size)}} {Normal {Plain rom (any size)}} {MSXDOS2 {MSX-DOS2 Rom}} {RType {R-Type cartridge}}',
    'mobileui::vsources': 'MSX {MSX GFX9000}',
    'openmsx_info extensions': (window.OMNI_EXTENSIONS || []).map((e) => e.id).join(' '),
    'mobileui::trainers': '{Nemesis 2} {Nemesis 3} Aleste',
    'mobileui::trainer_items {Nemesis 2}': '{{lives} 1} {{power up} 0} {{invincible} 0}',
    'mobileui::analysis': 'AF=0044 BC=0000 DE=1234 HL=C000\nIX=0000 IY=0000 PC=4010 SP=F380\n4010 ld a,(hl)\n4011 inc hl',
  };
  return {
    cmd(c) {
      let m = /^set (\S+) (.+)$/.exec(c);
      if (m) { settings[m[1]] = m[2]; return JSON.stringify({ ok: true, result: m[2] }); }
      m = /^set (\S+)$/.exec(c);
      if (m) return JSON.stringify({ ok: true, result: String(settings[m[1]]) });
      if (c.startsWith('mobileui::settings')) {
        const names = c.slice(c.indexOf('{') + 1, -1).split(' ').filter((n) => n in settings);
        return JSON.stringify({ ok: true, result: names.map((n) => n + ' ' + settings[n]).join(' ') });
      }
      if (c in replies) return JSON.stringify({ ok: true, result: replies[c] });
      return JSON.stringify({ ok: true, result: '' });
    },
    close() { status('(미리보기) 메뉴 닫기'); },
    // Preview: ?pick=ask shows the keep question; a slot gets a fitting file.
    pickFiles(slot, many) {
      const kind = slot ? (MEDIA_LABEL[slot] || [0, 'ROM'])[1] : '';
      const ask = /pick=ask/.test(location.search);
      const one = (name, k) => ({ rel: ask ? 'ref:abc/' + name : 'share/software/' + name, kind: k, name, path: '/x/' + name, ask });
      const files = kind === 'DSK' ? [one('Sorcerian (Disk 2).dsk', 'DSK')] : kind === 'CAS' ? [one('Zanac.cas', 'CAS')]
        : kind === 'ROM' ? [one('Aleste.rom', 'ROM')] : [one('Sorcerian (Disk 2).dsk', 'DSK'), one('Nemesis 3.rom', 'ROM')];
      setTimeout(() => { window.onPicking(files.length); setTimeout(() => window.onPicked(JSON.stringify({ files: many ? files : files.slice(0, 1), bios: 0, failed: 0 }), slot), 300); }, 300);
    },
    quit() { status('(미리보기) 종료'); },
    launchInfo() { return JSON.stringify({ machine: 'Panasonic_FS-A1GT', cart: 'share/software/roms/nemesis2.rom' }); },
    perfReport() { return JSON.stringify(/slow/.test(location.search) ? { game: 'nemesis2', slow: true, slowNow: true, ratio: 0.83, fps: 41, dismissed: false } : { slow: false }); },
    perfDismiss() {},
    orientation() { return localStorage.getItem('mockOrient') || 'auto'; },
    setOrientation(v) { localStorage.setItem('mockOrient', v); },
    controls() { return localStorage.getItem('mockControls') || 'pad'; },
    setControls(v) { localStorage.setItem('mockControls', v); },
    padStyle() { return localStorage.getItem('mockPad') || 'dpad 45'; },
    systemRomSha1s() { return '[]'; },
    setPadStyle(st, d) { localStorage.setItem('mockPad', st + ' ' + d); },
    home() { status('(미리보기) 라이브러리로'); },
    romType() { return localStorage.getItem('mockRomType') || ''; },
    systemBars() { return localStorage.getItem('mockBars') || '{"hide":true,"cutout":false,"launcher":false}'; },
    setSystemBars(h, c) { localStorage.setItem('mockBars', JSON.stringify({ hide: h, cutout: c, launcher: false })); },
    setRomType(v) { localStorage.setItem('mockRomType', v); },
    keepReceived(rels, kinds, mode) { return JSON.stringify(JSON.parse(rels).map((r) => mode === 'keep' ? r.replace(/^ref:[^/]*\//, 'share/software/') : r)); },
    switchTo(rel, kind) { status('(미리보기) 새 게임으로 전환: ' + rel); },
    listMedia() { return JSON.stringify([
      { name: 'nemesis2.rom', path: '/x/roms/nemesis2.rom', kind: 'ROM' },
      { name: 'sorcerian-1.dsk', path: '/x/share/software/disks/sorcerian-1.dsk', kind: 'DSK' },
      { name: 'sorcerian-2.dsk', path: '/x/share/software/disks/sorcerian-2.dsk', kind: 'DSK' },
      { name: 'sorcerian-3.dsk', path: '/x/share/software/disks/sorcerian-3.dsk', kind: 'DSK' },
      { name: 'aleste.dsk', path: '/x/aleste.dsk', kind: 'DSK' }]); },
  };
}
if (bridge.setAutoSave) bridge.setAutoSave(pref('autosave', 'on') === 'on');
if (bridge.setPauseOnMenu && pref('pauseOnMenu', 'on') === 'off') bridge.setPauseOnMenu(false);
if (!window.MSX) { document.body.style.background = '#2b3a55'; window.onMenuOpen(); }

// Design v1: a switch row is one touch target. A tap anywhere on the row
// (not on another control in it) flips its switch.
document.addEventListener('click', (e) => {
  const row = e.target.closest && e.target.closest('.row');
  if (!row || e.target.closest('button, input, a, select, textarea, .switch')) return;
  const sws = row.querySelectorAll('.switch');
  if (sws.length === 1 && !sws[0].disabled) sws[0].click();
});
