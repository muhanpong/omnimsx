// OmniMSX desktop: window.MSX for the in-game menu page (assets/ingame).
// Android gives the page a Java bridge with synchronous answers; here each
// call is a synchronous POST to the app's omnimsx protocol (game_menu.rs).
// Methods Android has and the desktop doesn't (rotation, on-screen
// controls, system bars, share sheet, slow-device record) are left out, so
// the page hides those items.
'use strict';
(function () {
  const call = (m, ...args) => {
    try {
      const x = new XMLHttpRequest();
      x.open('POST', 'bridge/' + m, false);
      x.setRequestHeader('Content-Type', 'application/json');
      x.send(JSON.stringify(args));
      return x.status === 200 ? x.responseText : '';
    } catch (e) {
      return '';
    }
  };
  const later = (m, ...args) => setTimeout(() => call(m, ...args), 0);
  // After a command that changes what the game looks like, a new picture
  // of it behind the panel (game_menu.rs "shot"), once things settle.
  let shotTimer = 0;
  const changes = (tcl) => {
    const w = String(tcl).trim().split(/\s+/);
    if (w[0] === 'set') return w.length > 2 && w[1] !== 'pause';
    return ['monitor_type', 'toggle_freq', 'loadstate', 'reverse', 'set_scanline'].includes(w[0]) && w.length > 1 || w[0] === 'toggle_freq';
  };
  const refreshShot = () => {
    clearTimeout(shotTimer);
    shotTimer = setTimeout(() => { const n = call('shot'); if (n) window.__omniShot(n); }, 350);
  };
  // Page errors go to the app's stderr (diagnostics on the desktop).
  window.addEventListener('error', (e) => call('log', String(e.message) + ' @' + e.filename + ':' + e.lineno));
  window.MSX = {
    platform: 'desktop',
    cmd: (tcl) => {
      const r = call('cmd', tcl) || '{"ok":false,"result":"앱과 연결이 끊겼습니다"}';
      if (changes(tcl)) refreshShot();
      return r;
    },
    close: () => later('close'),
    home: () => later('home'),
    quit: () => later('quit'),
    switchTo: (rel, kind) => later('switchTo', rel, kind),
    switchToOn: (rel, kind, machine) => later('switchToOn', rel, kind, machine),
    launchInfo: () => call('launchInfo') || '{}',
    gameBase: () => call('gameBase'),
    listMedia: () => call('listMedia') || '[]',
    homePath: (rel) => call('homePath', rel),
    readText: (path) => call('readText', path),
    setPauseOnMenu: (on) => { call('setPauseOnMenu', !!on); },
    pausedByMenu: () => call('pausedByMenu') === 'true',
    setAutoSave: (on) => { call('setAutoSave', !!on); },
    romType: () => call('romType'),
    setRomType: (t) => { call('setRomType', t || ''); },
    gameMemory: () => call('gameMemory') || '{}',
    setGameMemory: (json) => { call('setGameMemory', json); },
    systemRomSha1s: () => call('systemRomSha1s') || '[]',
  };

  // The game as it was when the menu opened, behind the panel.
  window.__omniShot = (n) => {
    document.documentElement.style.setProperty('--omni-shot', 'url("shot.png?n=' + n + '")');
  };
  // The app opened the menu (n = its picture). The first time, the window
  // is still loading the page then: the page asks once it is ready.
  window.__omniOpened = (n) => {
    window.__omniShot(n);
    if (window.onMenuOpen) window.onMenuOpen();
  };
  window.addEventListener('load', () => {
    window.__omniReady = true;
    const n = Number(call('opened'));
    if (n) window.__omniOpened(n);
  });

  // Keyboard: Esc = the menu's ← (closes at a tab root), F10 = close.
  window.addEventListener('keydown', (e) => {
    if (e.key === 'F10' || (e.key === 'Escape' && !(window.onBack && window.onBack()))) {
      e.preventDefault();
      window.MSX.close();
    }
  });
})();
