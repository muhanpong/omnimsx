// Press-drag-release ("hold"), shared by the launcher and the in-game menu.
// Hold a button for a moment: its related actions appear as a short row of
// buttons right beside it (never under the finger, never a floating window).
// Slide onto one without lifting (a buzz on each) and lift to run it; lift
// anywhere else to cancel. A plain tap keeps the button's normal action.
//   holdable(el, () => [{ label, run }, ...])
'use strict';
(function () {
  const HOLD_MS = 380, SLOP = 10;
  let active = false, suppressUntil = 0;
  const vib = (ms) => { try { navigator.vibrate && navigator.vibrate(ms); } catch (e) { /* no vibrator */ } };
  // While a row is up the page must not scroll under the finger.
  document.addEventListener('touchmove', (e) => { if (active) e.preventDefault(); }, { passive: false });
  // The click that follows a hold must not also do the tap action (only that
  // one: a new touch clears it).
  document.addEventListener('pointerdown', () => { suppressUntil = 0; }, true);
  document.addEventListener('click', (e) => {
    if (Date.now() < suppressUntil) { e.stopImmediatePropagation(); e.preventDefault(); suppressUntil = 0; }
  }, true);

  function place(bar, r) {
    const W = innerWidth, H = innerHeight, g = 8;
    const bw = bar.offsetWidth, bh = bar.offsetHeight;
    // Below the button if it fits, else above; level with its left edge.
    let y = r.bottom + g;
    if (y + bh > H - g) y = r.top - g - bh;
    if (y < g) { // neither: beside it
      y = Math.max(g, Math.min(r.top, H - g - bh));
      let x = r.right + g;
      if (x + bw > W - g) x = r.left - g - bw;
      bar.style.left = Math.max(g, x) + 'px'; bar.style.top = y + 'px'; return;
    }
    const x = Math.max(g, Math.min(r.left, W - g - bw));
    bar.style.left = x + 'px'; bar.style.top = y + 'px';
  }

  window.holdable = function (el, items) {
    let timer = 0, sx = 0, sy = 0, pid = null, bar = null, hot = -1, list = [];
    el.classList.add('holdable');
    const setHot = (i) => {
      if (i === hot) return;
      hot = i;
      [...bar.children].forEach((c, j) => c.classList.toggle('hot', j === i));
      if (i >= 0) vib(8);
    };
    const open = () => {
      timer = 0;
      list = (items() || []).filter(Boolean);
      if (!list.length) return;
      active = true;
      bar = document.createElement('div');
      bar.className = 'holdbar';
      bar.setAttribute('role', 'menu');
      for (const it of list) {
        const b = document.createElement('div');
        b.className = 'holditem' + (it.danger ? ' danger' : '');
        b.textContent = it.label;
        bar.append(b);
      }
      document.body.append(bar);
      place(bar, el.getBoundingClientRect());
      el.classList.add('held');
      try { el.setPointerCapture(pid); } catch (e) { /* pointer gone */ }
      vib(20);
    };
    const close = (runIt) => {
      clearTimeout(timer); timer = 0;
      if (!bar) return;
      const it = runIt && hot >= 0 ? list[hot] : null;
      bar.remove(); bar = null; hot = -1; active = false;
      el.classList.remove('held');
      suppressUntil = Date.now() + 500;
      if (it) { vib(12); it.run(); }
    };
    el.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 || bar) return;
      sx = e.clientX; sy = e.clientY; pid = e.pointerId;
      timer = setTimeout(open, HOLD_MS);
    });
    el.addEventListener('pointermove', (e) => {
      if (!bar) {
        if (timer && (Math.abs(e.clientX - sx) > SLOP || Math.abs(e.clientY - sy) > SLOP)) { clearTimeout(timer); timer = 0; }
        return;
      }
      let i = -1;
      [...bar.children].forEach((c, j) => {
        const r = c.getBoundingClientRect();
        if (e.clientX >= r.left - 10 && e.clientX <= r.right + 10 && e.clientY >= r.top - 3 && e.clientY <= r.bottom + 3) i = j;
      });
      setHot(i);
    });
    el.addEventListener('pointerup', () => close(true));
    el.addEventListener('pointercancel', () => close(false));
    el.addEventListener('lostpointercapture', () => { if (bar) close(false); });
    el.addEventListener('contextmenu', (e) => e.preventDefault());
    return el;
  };
})();
