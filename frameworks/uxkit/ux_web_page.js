// ux_web_page.js — UXKit's PAGE-side services for the web backend: what needs the DOM.
//
// In the interactive run loop the app runs in a worker (the loader's runLoop: "worker"), drawing
// into an OffscreenCanvas through ux_web_browser.js; the DOM stays here, on the page.  The worker
// posts what it needs (xccPost -> xccOnMessage) and this script answers through the ring
// (xccPushEvent).  Without a worker -- a plain page -- ux_web_browser.js calls uxPage directly.
//
// Load it on the page, before the app's script:  <script src="ux_web_page.js"></script>
//
// THE MENU BAR (UXMenuBar): a DOM bar above the canvas.  A click opens a title's pull-down; while
// one is open, moving onto another title opens that one; a pick, a click elsewhere or Escape closes
// it.  A pick goes into the ring as type 9 (a = title, b = item), which the driver turns into a
// menu-select.  Ticked items show a check, greyed ones do not respond.
//
// THE POPUP LIST (UXPopUpButton): see popup() below; a pick is ring type 10.
//
// NOTIFICATIONS (UXNotifier): see notify() below; the user's answer to the prompt is ring type 25, a
// notification the user opens ring type 26.
//
// THE MODAL ALERT (UXAlert): see alert() below; the answer is ring type 7, the 1-based button.
//
// INPUT DETAIL the loader's own listeners leave out: the modifier keys, as ring type 20 (a = the
// toolkit's UX_MOD_* bits, b = 1 when the browser runs on Apple's platforms, where Command is the
// command key) whenever they change, before the press, move, wheel or key they apply to; and each
// key as ring type 21 (a = the toolkit's key code, b = 1 pressed / 0 released), which the driver
// takes in place of the loader's raw keyCodes; the wheel both ways as ring type 22, and the pinch
// as ring type 23 (see the wheel listener).
(() => {
  const css = `
.ux-menubar { display: flex; gap: 2px; padding: 2px 4px; font: 13px system-ui, sans-serif;
  background: #ececec; border-bottom: 1px solid #c8c8c8; user-select: none; position: relative; }
.ux-menubar .ux-title { padding: 3px 9px; border-radius: 4px; cursor: default; position: relative; }
.ux-menubar .ux-title.open, .ux-menubar .ux-title:hover { background: #d4d4d4; }
.ux-menubar .ux-drop { position: absolute; top: 100%; left: 0; min-width: 170px; z-index: 1000;
  background: #fafafa; border: 1px solid #bdbdbd; border-radius: 5px; padding: 4px 0;
  box-shadow: 0 4px 14px rgba(0,0,0,.18); display: none; }
.ux-menubar .ux-title.open > .ux-drop { display: block; }
.ux-menubar .ux-item.ux-sub > .ux-drop { top: -5px; left: 100%; color: #1c1b1f; }
.ux-menubar .ux-item.ux-sub.open > .ux-drop { display: block; }
.ux-menubar .ux-arrow { float: right; margin-left: 18px; opacity: 0.7; }
.ux-menubar .ux-item { padding: 3px 22px 3px 24px; position: relative; white-space: nowrap; }
.ux-menubar .ux-item:hover:not(.disabled) { background: #2a6fdb; color: #fff; }
.ux-menubar .ux-item.disabled { color: #a0a0a0; }
.ux-menubar .ux-item.checked::before { content: "\\2713"; position: absolute; left: 8px; }
.ux-menubar .ux-key { float: right; margin-left: 24px; opacity: 0.6; }
.ux-menubar .ux-sep { height: 1px; background: #d6d6d6; margin: 4px 0; }
@media (prefers-color-scheme: dark) {
  .ux-menubar { background: #2b2b2b; border-color: #444; color: #e6e6e6; }
  .ux-menubar .ux-title.open, .ux-menubar .ux-title:hover { background: #3d3d3d; }
  .ux-menubar .ux-drop { background: #323232; border-color: #4a4a4a; }
  .ux-menubar .ux-item.ux-sub > .ux-drop { color: #e6e6e6; }
  .ux-menubar .ux-item.disabled { color: #777; }
  .ux-menubar .ux-sep { background: #4a4a4a; }
}`;
  let bar = null;      // the bar element
  let model = [];      // [{title, items:[{text, checked, disabled} | {sep}]}]
  let open = -1;       // the title whose pull-down is open
  const picks = [];    // every pick, for a test to read
  globalThis.uxMenuPicks = picks;

  const pick = (t, j) => {
    picks.push([t, j]);
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(9, t, j);
    else if (globalThis.uxPage.onPick) globalThis.uxPage.onPick(t, j);
  };
  const close = () => {
    if (open >= 0 && bar) {
      bar.children[open].classList.remove('open');
      bar.children[open].querySelectorAll('.ux-sub.open').forEach((s) => { s.classList.remove('open'); s.setAttribute('aria-expanded', 'false'); });
    }
    open = -1;
  };
  const show = (t) => {
    if (open === t) return;
    close();
    if (bar && bar.children[t]) { bar.children[t].classList.add('open'); open = t; }
    // the toolkit validates the menu's items as it opens (UXMenuBar.setValidator): type 42, a = title;
    // the states it sets repaint the open menu
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(42, t, 0);
  };
  // an item by its ordinal (a submenu's entries are in its own drop, so not a child index)
  const itemEl = (t, j) => bar && bar.children[t] && bar.children[t].querySelector(`[data-ord="${j}"]`);
  // A submenu's item: its entries in a drop beside it, shown while the pointer is over it or once it
  // is clicked; a disabled one does not open.
  const subItem = (it, text) => {
    const el = document.createElement('div');
    el.className = 'ux-item ux-sub';
    el.setAttribute('role', 'menuitem');
    el.setAttribute('aria-haspopup', 'menu');
    el.setAttribute('aria-expanded', 'false');
    el.textContent = text;
    const arrow = document.createElement('span');
    arrow.className = 'ux-arrow';
    arrow.textContent = '\u25b8';
    el.appendChild(arrow);
    const sd = document.createElement('div');
    sd.className = 'ux-drop';
    sd.setAttribute('role', 'menu');
    el.appendChild(sd);
    const openIt = (on) => {
      if (on && el.classList.contains('disabled')) return;
      el.classList.toggle('open', on);
      el.setAttribute('aria-expanded', on ? 'true' : 'false');
    };
    el.addEventListener('mouseenter', () => openIt(true));
    el.addEventListener('mouseleave', () => openIt(false));
    el.addEventListener('click', (e) => { e.stopPropagation(); openIt(!el.classList.contains('open')); });
    return [el, sd];
  };
  const paint = (el, it) => {
    el.classList.toggle('checked', !!it.checked);
    el.classList.toggle('disabled', !!it.disabled);
  };

  // A shortcut: Command on a Mac, Control elsewhere, as the platform's own menus spell it.
  const isMac = /Mac|iPhone|iPad/.test((globalThis.navigator && navigator.platform) || '');

  // The modifier keys and the keys themselves, for the driver (ring 20 and 21; see the top).  The
  // modifier listeners capture on the window, so they run before the loader's own on the canvas.
  // The key listeners do not: they are on the window too, registered before the loader's, so they
  // run first, and a key the page keeps (an open alert's, a menu's Escape) stops before either.
  const ring = (...a) => { if (globalThis.xccPushEvent) globalThis.xccPushEvent(...a); };
  const modsOf = (e) => (e.shiftKey ? 0x03 : 0) | (e.ctrlKey ? 0x04 : 0) | (e.altKey ? 0x08 : 0) | (e.metaKey ? 0x10 : 0);
  let modsSent = -1;
  const sendMods = (e) => {
    const m = modsOf(e);
    if (m !== modsSent) { modsSent = m; ring(20, m, isMac ? 1 : 0); }
  };
  // the keys with no character, as GEM's scan codes (UX_KEY_* in UXEvent.xc)
  const named = { ArrowUp: 0x4800, ArrowDown: 0x5000, ArrowLeft: 0x4B00, ArrowRight: 0x4D00,
                  Home: 0x4700, End: 0x4F00, PageUp: 0x4900, PageDown: 0x5100,
                  F10: 0x4400, ContextMenu: 0x5D00,
                  Backspace: 0x0E08, Delete: 0x537F, Escape: 0x011B, Enter: 0x0D, Tab: 0x09 };
  const keyOf = (e) => {
    if (named[e.key] !== undefined) return named[e.key];
    if (e.key && e.key.length === 1) { const c = e.key.charCodeAt(0); return c < 256 ? c : 0; }
    return 0;
  };
  for (const t of ['mousedown', 'mouseup', 'mousemove', 'wheel']) globalThis.addEventListener(t, sendMods, { capture: true });
  // A drag that leaves the canvas: the loader listens on the canvas alone, so the moves and the
  // release outside it are sent from here, in the canvas's coordinates, while a press on the canvas
  // is held; and a page that loses the focus mid-drag releases it, so a modal drag always ends.
  let held = false, lastX = 0, lastY = 0;
  const theCanvas = () => document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                          document.querySelector('canvas');
  const local = (e) => {
    const c = theCanvas(), r = c ? c.getBoundingClientRect() : { left: 0, top: 0 };
    return [Math.round(e.clientX - r.left), Math.round(e.clientY - r.top)];
  };
  globalThis.addEventListener('mousedown', (e) => { if (e.target === theCanvas()) held = true; }, { capture: true });
  globalThis.addEventListener('mousemove', (e) => {
    if (!held) return;
    [lastX, lastY] = local(e);
    if (e.target !== theCanvas()) ring(3, lastX, lastY, 0);
  }, { capture: true });
  globalThis.addEventListener('mouseup', (e) => {
    if (!held) return;
    if (e.target !== theCanvas()) { const [x, y] = local(e); ring(2, x, y, e.button); }
    held = false;
  }, { capture: true });
  globalThis.addEventListener('blur', () => { if (held) { held = false; ring(2, lastX, lastY, 0); } });
  // The wheel over the canvas, both ways (ring 22: x, y, deltaY, deltaX in pixels), and the pinch,
  // which the browsers send as a wheel with Control held (ring 23: x, y, the change in scale in
  // thousandths).  Taken here, before the loader's own listener, which sends the vertical delta
  // alone; the page does not scroll or zoom.
  const px = (d, mode, size) => mode === 1 ? d * 100 : mode === 2 ? d * size : d;
  globalThis.addEventListener('wheel', (e) => {
    const c = theCanvas();
    if (!c || e.target !== c || !globalThis.xccPushEvent) return; // without the ring, the loader's own
    e.preventDefault();
    e.stopPropagation();
    sendMods(e);
    const [x, y] = local(e);
    const dy = px(e.deltaY, e.deltaMode, c.clientHeight), dx = px(e.deltaX, e.deltaMode, c.clientWidth);
    if (e.ctrlKey) {
      const milli = Math.round((Math.exp(-dy / 100) - 1) * 1000);
      if (milli !== 0) ring(23, x, y, Math.max(-500, Math.min(500, milli)));
    } else ring(22, x, y, Math.round(dy), Math.round(dx));
  }, { capture: true, passive: false });
  globalThis.addEventListener('keydown', (e) => {
    // Tab while the canvas has the keyboard (a view the toolkit draws): the toolkit's, not the page's
    // focus chain (a part in a document may take Tab; Control-Tab leaves it)
    if (e.key === 'Tab' && document.activeElement === theCanvas()) e.preventDefault();
    sendMods(e); ring(21, keyOf(e), 1);
  });
  globalThis.addEventListener('keyup', (e) => { sendMods(e); ring(21, keyOf(e), 0); });
  // A menu shortcut (UXMenuKey): the key byte and the modifiers ($03 Shift, $04 Control, $08 Alt or
  // Option, $10 Command) for this platform; a Mac reads mk/mm, elsewhere ok/om.
  const scKey = (it) => (isMac ? it.mk : it.ok) || 0;
  const scMods = (it) => (isMac ? it.mm : it.om) || 0;
  const scSpecial = { 8: ['Backspace', '\u232b', 'Backspace'], 9: ['Tab', '\u21e5', 'Tab'], 13: ['Enter', '\u21a9', 'Enter'],
    27: ['Escape', '\u238b', 'Esc'], 32: ['Space', 'Space', 'Space'], 127: ['Delete', '\u2326', 'Del'],
    128: ['ArrowUp', '\u2191', 'Up'], 129: ['ArrowDown', '\u2193', 'Down'], 130: ['ArrowLeft', '\u2190', 'Left'],
    131: ['ArrowRight', '\u2192', 'Right'], 132: ['Home', '\u2196', 'Home'], 133: ['End', '\u2198', 'End'],
    134: ['PageUp', '\u21de', 'PgUp'], 135: ['PageDown', '\u21df', 'PgDn'] };
  const scMarks = { '[': 'BracketLeft', ']': 'BracketRight', '\\': 'Backslash', ';': 'Semicolon', '=': 'Equal',
    ',': 'Comma', '-': 'Minus', '.': 'Period', '/': 'Slash', '`': 'Backquote', "'": 'Quote' };
  // the key's KeyboardEvent.code, its glyph on a Mac, its name elsewhere
  const scCode = (k) => scSpecial[k] ? scSpecial[k][0] : k >= 0x90 && k < 0x9c ? 'F' + (k - 0x8f)
    : k >= 65 && k <= 90 ? 'Key' + String.fromCharCode(k) : k >= 48 && k <= 57 ? 'Digit' + String.fromCharCode(k)
    : scMarks[String.fromCharCode(k)] || '';
  const scName = (k) => scSpecial[k] ? scSpecial[k][isMac ? 1 : 2] : k >= 0x90 && k < 0x9c ? 'F' + (k - 0x8f) : String.fromCharCode(k);
  const keyLabel = (it) => {
    const k = scKey(it), m = scMods(it);
    if (isMac) return (m & 4 ? '\u2303' : '') + (m & 8 ? '\u2325' : '') + (m & 3 ? '\u21e7' : '') + (m & 16 ? '\u2318' : '') + scName(k);
    return (m & 4 ? 'Ctrl+' : '') + (m & 8 ? 'Alt+' : '') + (m & 3 ? 'Shift+' : '') + scName(k);
  };
  // does the key press e match key byte k? By its code where the event has one (Option-U types a dead
  // key on a Mac), else by the character
  const scMatches = (e, k) => {
    if (e.code) return e.code === scCode(k);
    if (scSpecial[k]) return e.key === scSpecial[k][0] || (k === 13 && e.key === 'Return');
    return !!e.key && e.key.length === 1 && e.key.toUpperCase().charCodeAt(0) === k;
  };
  document.addEventListener('keydown', (e) => {
    const held = (e.shiftKey ? 3 : 0) | (e.ctrlKey ? 4 : 0) | (e.altKey ? 8 : 0) | (e.metaKey ? 16 : 0);
    if (!e.key && !e.code) return;
    // a shortcut being recorded: no menu item takes it, and the browser's own (save, print...) is kept
    // from it where the page can; it goes on to the toolkit as a key press
    if (globalThis.uxMenuSuspended) { if (held & 28) e.preventDefault(); return; }
    for (let t = 0; t < model.length; t++) {
      const items = model[t].items;
      for (let j = 0; j < items.length; j++) {
        const it = items[j];
        const k = scKey(it);
        // a disabled item's shortcut is taken too: the toolkit asks its validator before firing it
        // (UXMenuBar.handleSelection), since the item may be usable now though it was shown disabled
        if (k && scMods(it) === held && (held & 28 || !(k >= 32 && k < 127)) && scMatches(e, k)) {
          e.preventDefault();
          e.stopPropagation();
          close();
          pick(t, j);
          return;
        }
      }
    }
  }, true);

  const ensureStyle = () => {
    if (document.getElementById('ux-menu-style')) return;
    const st = document.createElement('style');
    st.id = 'ux-menu-style';
    st.textContent = css;
    document.head.appendChild(st);
  };
  const build = (json) => {
    model = typeof json === 'string' ? JSON.parse(json) : json;
    ensureStyle();
    if (bar) bar.remove();
    bar = document.createElement('div');
    bar.className = 'ux-menubar';
    bar.setAttribute('role', 'menubar');
    model.forEach((m, t) => {
      const title = document.createElement('div');
      title.className = 'ux-title';
      title.setAttribute('role', 'menuitem');
      title.textContent = m.title;
      const drop = document.createElement('div');
      drop.className = 'ux-drop';
      drop.setAttribute('role', 'menu');
      const stack = [drop]; // the drop being filled: the title's, then a submenu's
      m.items.forEach((it, j) => {
        const into = stack[stack.length - 1];
        if (it.end) { if (stack.length > 1) stack.pop(); return; }
        if (it.sub) {
          const [el, sd] = subItem(it, it.text);
          el.dataset.ord = j;
          paint(el, it);
          into.appendChild(el);
          stack.push(sd);
          return;
        }
        const el = document.createElement('div');
        el.dataset.ord = j;
        if (it.sep) {
          el.className = 'ux-sep';
        } else {
          el.className = 'ux-item';
          el.setAttribute('role', 'menuitem');
          el.textContent = it.text;
          if (scKey(it)) {
            const k = document.createElement('span');
            k.className = 'ux-key';
            k.textContent = keyLabel(it);
            el.appendChild(k);
          }
          paint(el, it);
          el.addEventListener('click', (e) => {
            e.stopPropagation();
            if (model[t].items[j].disabled) return;
            close();
            pick(t, j);
          });
        }
        into.appendChild(el);
      });
      title.appendChild(drop);
      title.addEventListener('click', (e) => { e.stopPropagation(); open === t ? close() : show(t); });
      title.addEventListener('mouseenter', () => { if (open >= 0) show(t); });
      bar.appendChild(title);
    });
    const canvas = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                   document.querySelector('canvas');
    if (canvas && canvas.parentNode) canvas.parentNode.insertBefore(bar, canvas);
    else document.body.prepend(bar);
  };

  const state = (st) => {
    const it = model[st.t] && model[st.t].items[st.j];
    if (!it || it.sep) return;
    if (st.what === 2) {
      it.text = st.title; // UXMenuItem.setTitle: the label in place, its shortcut kept
      const el = itemEl(st.t, st.j);
      if (el && el.firstChild && el.firstChild.nodeType === 3) el.firstChild.nodeValue = st.title;
      return;
    }
    if (st.what === 0) it.checked = st.on ? 1 : 0;
    else it.disabled = st.on ? 0 : 1;
    const el = itemEl(st.t, st.j);
    if (el) paint(el, it);
  };
  // UXWindow.setFullScreen: the page's own full screen.  A browser grants it only while a click or key
  // is fresh, which a menu item's pick is.
  const fullscreen = (on) => {
    const d = globalThis.document;
    if (!d) return;
    if (on && !d.fullscreenElement && d.documentElement.requestFullscreen) d.documentElement.requestFullscreen().catch(() => {});
    else if (!on && d.fullscreenElement && d.exitFullscreen) d.exitFullscreen().catch(() => {});
  };

  document.addEventListener('click', close);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && open >= 0) { close(); e.stopPropagation(); } }, true);

  // THE POPUP LIST (UXPopUpButton): a list at the button, the current choice marked.  A pick goes
  // into the ring as type 10 (a = the token the driver gave, b = the item); a click elsewhere,
  // Escape or another popup closes it with b = -1, so a menu waiting for its pick (UXMenu.popUp, a
  // UXChoiceSheet) hears that nothing was picked.
  let pop = null;
  let popTok = null;
  const popupPicks = [];
  globalThis.uxPopupPicks = popupPicks;
  const closePopup = (picked) => {
    if (!pop) return;
    pop.remove();
    pop = null;
    const t = popTok;
    popTok = null;
    if (picked !== true && t !== null && t !== undefined) {
      if (globalThis.xccPushEvent) globalThis.xccPushEvent(10, t, -1);
      else if (globalThis.uxPage.onPopupPick) globalThis.uxPage.onPopupPick(t, -1);
    }
  };
  const popup = (json) => {
    const o = typeof json === 'string' ? JSON.parse(json) : json;
    closePopup(false);
    ensureStyle();
    const canvas = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                   document.querySelector('canvas');
    const r = canvas ? canvas.getBoundingClientRect() : { left: 0, top: 0 };
    pop = document.createElement('div');
    popTok = o.token;
    pop.className = 'ux-menubar ux-popup';
    pop.setAttribute('role', 'listbox');
    pop.style.cssText = `position:absolute; display:block; padding:4px 0; border:1px solid #bdbdbd;
      border-radius:5px; box-shadow:0 4px 14px rgba(0,0,0,.18); background:#fafafa; z-index:1000;
      left:${r.left + window.scrollX + o.x}px; top:${r.top + window.scrollY + o.y}px; min-width:${o.w}px;`;
    if (o.menu) pop.setAttribute('role', 'menu'); // a context menu (UXMenu.popUp), not a popup's list
    const stack = [pop]; // the list being filled: the menu's, then a submenu's (flags 4 ... 8)
    o.items.forEach((text, i) => {
      const fl = o.flags ? o.flags[i] : 0;
      const into = stack[stack.length - 1];
      if (fl & 8) { if (stack.length > 1) stack.pop(); return; }
      if (fl & 4) {
        const [el, sd] = subItem({}, text);
        el.dataset.ord = i;
        if (fl & 2) { el.classList.add('disabled'); el.setAttribute('aria-disabled', 'true'); }
        into.appendChild(el);
        stack.push(sd);
        return;
      }
      if (fl & 1) { const sep = document.createElement('div'); sep.className = 'ux-sep'; into.appendChild(sep); return; }
      const el = document.createElement('div');
      el.className = 'ux-item' + (i === o.selected ? ' checked' : '') + ((fl & 2) ? ' disabled' : '');
      el.setAttribute('role', o.menu ? 'menuitem' : 'option');
      el.dataset.ord = i;
      if (fl & 2) el.setAttribute('aria-disabled', 'true');
      el.textContent = text;
      if (fl & 2) { into.appendChild(el); return; }
      el.addEventListener('click', (e) => {
        e.stopPropagation();
        closePopup(true);
        popupPicks.push([o.token, i]);
        if (globalThis.xccPushEvent) globalThis.xccPushEvent(10, o.token, i);
        else if (globalThis.uxPage.onPopupPick) globalThis.uxPage.onPopupPick(o.token, i);
      });
      into.appendChild(el);
    });
    document.body.appendChild(pop);
    // the click that opened it must not close it
    setTimeout(() => document.addEventListener('click', () => closePopup(false), { once: true }), 0);
  };
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && pop) { closePopup(false); e.stopPropagation(); } }, true);

  // THE MODAL ALERT (UXAlert, in the worker run loop): a dialog over a dimmed page.  The worker is
  // blocked on the ring until the answer: the 1-based button, as ring type 7.  Return presses the
  // default button and Escape the cancel one (the last), as the native alerts do; nothing behind
  // the dialog can be clicked while it is up.
  const alertCss = `
.ux-alert-back { position: fixed; inset: 0; background: rgba(0,0,0,.28); z-index: 2000;
  display: flex; align-items: center; justify-content: center; font: 13px system-ui, sans-serif; }
.ux-alert { background: #fafafa; border-radius: 10px; padding: 18px 20px 14px; min-width: 260px;
  max-width: 420px; box-shadow: 0 10px 34px rgba(0,0,0,.3); color: #1c1b1f; }
.ux-alert .ux-alert-line { margin: 0 0 6px; }
.ux-alert .ux-alert-line:first-child { font-weight: 600; font-size: 14px; }
.ux-alert .ux-alert-buttons { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px; }
.ux-alert button { font: inherit; padding: 5px 16px; border-radius: 6px; border: 1px solid #c4c4c4;
  background: #fff; cursor: default; }
.ux-alert button.default { background: #2a6fdb; border-color: #2a6fdb; color: #fff; }
@media (prefers-color-scheme: dark) {
  .ux-alert { background: #323232; color: #e6e6e6; }
  .ux-alert button { background: #444; border-color: #555; color: #e6e6e6; }
}`;
  const alertPicks = [];
  globalThis.uxAlertPicks = alertPicks;
  let alertBack = null;
  const answerAlert = (n) => {
    if (!alertBack) return;
    alertBack.remove();
    alertBack = null;
    document.removeEventListener('keydown', alertKeys, true);
    alertPicks.push(n);
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(7, n);
    else if (globalThis.uxPage.onAlert) globalThis.uxPage.onAlert(n);
  };
  let alertModel = null;
  const alertKeys = (e) => {
    if (!alertBack) return;
    if (e.key === 'Enter' && alertModel.def > 0) { e.preventDefault(); e.stopPropagation(); answerAlert(alertModel.def); }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); answerAlert(alertModel.buttons.length); }
  };
  const alert = (a) => {
    if (!document.getElementById('ux-alert-style')) {
      const st = document.createElement('style');
      st.id = 'ux-alert-style';
      st.textContent = alertCss;
      document.head.appendChild(st);
    }
    if (alertBack) alertBack.remove();
    alertModel = { lines: a.lines.filter((l) => l !== ''), buttons: a.buttons.filter((b) => b !== ''), def: a.def | 0 };
    if (!alertModel.buttons.length) alertModel.buttons = ['OK'];
    alertBack = document.createElement('div');
    alertBack.className = 'ux-alert-back';
    const box = document.createElement('div');
    box.className = 'ux-alert';
    box.setAttribute('role', 'alertdialog');
    box.setAttribute('aria-modal', 'true');
    alertModel.lines.forEach((l) => {
      const p = document.createElement('p');
      p.className = 'ux-alert-line';
      p.textContent = l;
      box.appendChild(p);
    });
    const row = document.createElement('div');
    row.className = 'ux-alert-buttons';
    alertModel.buttons.forEach((b, i) => {
      const el = document.createElement('button');
      el.textContent = b;
      if (i + 1 === alertModel.def) el.className = 'default';
      el.addEventListener('click', (e) => { e.stopPropagation(); answerAlert(i + 1); });
      row.appendChild(el);
    });
    box.appendChild(row);
    alertBack.appendChild(box);
    alertBack.addEventListener('mousedown', (e) => e.stopPropagation()); // nothing behind it
    document.body.appendChild(alertBack);
    document.addEventListener('keydown', alertKeys, true);
    const d = row.children[(alertModel.def || 1) - 1];
    if (d) d.focus();
  };

  // FILES.  A write is a DOWNLOAD of the file.  An OPEN is a small dialog whose Choose button
  // opens the real file picker (a picker may only open from a user's click, so it cannot open
  // straight from the worker's request).  The picked file is kept by a token, pushed through the
  // ring as type 15 (0: cancelled), and the worker pulls its name and bytes with requests.
  const download = (d) => {
    globalThis.uxDownloads = globalThis.uxDownloads || [];
    globalThis.uxDownloads.push({ name: d.name, length: d.bytes.length, text: new TextDecoder().decode(d.bytes) });
    const url = URL.createObjectURL(new Blob([d.bytes]));
    const a = document.createElement('a');
    a.href = url;
    a.download = d.name;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10000);
  };
  const picked = new Map();
  let nextPick = 1;
  let openBack = null;
  const openDone = (token) => {
    if (openBack) { openBack.remove(); openBack = null; }
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(15, token);
  };
  const openFile = (o) => {
    if (!document.getElementById('ux-alert-style')) {
      const st = document.createElement('style');
      st.id = 'ux-alert-style';
      st.textContent = alertCss;
      document.head.appendChild(st);
    }
    if (openBack) openBack.remove();
    openBack = document.createElement('div');
    openBack.className = 'ux-alert-back';
    const box = document.createElement('div');
    box.className = 'ux-alert ux-open';
    box.setAttribute('role', 'dialog');
    box.setAttribute('aria-modal', 'true');
    const p = document.createElement('p');
    p.className = 'ux-alert-line';
    p.textContent = o.prompt || 'Open a file';
    box.appendChild(p);
    const input = document.createElement('input');
    input.type = 'file';
    input.style.display = 'none';
    input.addEventListener('change', () => {
      const f = input.files && input.files[0];
      if (!f) return;
      f.arrayBuffer().then((buf) => {
        const token = nextPick++;
        picked.set(token, { name: f.name, bytes: new Uint8Array(buf) });
        openDone(token);
      });
    });
    box.appendChild(input);
    const row = document.createElement('div');
    row.className = 'ux-alert-buttons';
    const cancel = document.createElement('button');
    cancel.textContent = 'Cancel';
    cancel.addEventListener('click', (e) => { e.stopPropagation(); openDone(0); });
    const choose = document.createElement('button');
    choose.textContent = 'Choose File\u2026';
    choose.className = 'default';
    choose.addEventListener('click', (e) => { e.stopPropagation(); input.click(); });
    row.appendChild(cancel);
    row.appendChild(choose);
    box.appendChild(row);
    openBack.appendChild(box);
    openBack.addEventListener('mousedown', (e) => e.stopPropagation());
    document.body.appendChild(openBack);
    choose.focus();
  };
  // COLOUR.  A small dialog holding the browser's own colour control, <input type=color>, seeded with
  // the colour; OK pushes it through the ring as type 16 (1, r, g, b), Cancel as (0).
  let colorBack = null;
  const colorDone = (ok, hex) => {
    if (colorBack) { colorBack.remove(); colorBack = null; }
    const v = parseInt((hex || '#000000').slice(1), 16);
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(16, ok ? 1 : 0, (v >> 16) & 255, (v >> 8) & 255, v & 255);
  };
  const pickColor = (o) => {
    if (!document.getElementById('ux-alert-style')) {
      const st = document.createElement('style');
      st.id = 'ux-alert-style';
      st.textContent = alertCss;
      document.head.appendChild(st);
    }
    if (colorBack) colorBack.remove();
    colorBack = document.createElement('div');
    colorBack.className = 'ux-alert-back';
    const box = document.createElement('div');
    box.className = 'ux-alert ux-color';
    box.setAttribute('role', 'dialog');
    box.setAttribute('aria-modal', 'true');
    const p = document.createElement('p');
    p.className = 'ux-alert-line';
    p.textContent = 'Colour';
    box.appendChild(p);
    const input = document.createElement('input');
    input.type = 'color';
    input.value = '#' + [o.r, o.g, o.b].map((c) => (c & 255).toString(16).padStart(2, '0')).join('');
    input.style.cssText = 'width: 100%; height: 40px; border: 0; padding: 0; background: none;';
    box.appendChild(input);
    const row = document.createElement('div');
    row.className = 'ux-alert-buttons';
    const cancel = document.createElement('button');
    cancel.textContent = 'Cancel';
    cancel.addEventListener('click', (e) => { e.stopPropagation(); colorDone(false); });
    const ok = document.createElement('button');
    ok.textContent = 'OK';
    ok.className = 'default';
    ok.addEventListener('click', (e) => { e.stopPropagation(); colorDone(true, input.value); });
    row.appendChild(cancel);
    row.appendChild(ok);
    box.appendChild(row);
    colorBack.appendChild(box);
    colorBack.addEventListener('mousedown', (e) => e.stopPropagation());
    box.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') { e.preventDefault(); colorDone(false); }
      else if (e.key === 'Enter') { e.preventDefault(); colorDone(true, input.value); }
    });
    document.body.appendChild(colorBack);
    ok.focus();
  };
  // NOTIFICATIONS: the browser's Notification (shown only once the user has allowed them) and the
  // app badge (an installed app's; elsewhere the call is refused quietly).  Each shown one is kept by
  // the driver's number, so the app can take it away and hear it opened (a click brings the page to
  // the front).  0 not asked, 1 granted, 2 denied, 3 unavailable.
  const permOf = (p) => p === 'granted' ? 1 : (p === 'denied' ? 2 : 0);
  globalThis.uxNotifyShown = new Map();
  const notify = (q) => {
    if (typeof Notification === 'undefined') return q.op === 'perm' ? 3 : 0;
    if (q.op === 'perm') return permOf(Notification.permission);
    if (q.op === 'post') {
      if (Notification.permission !== 'granted') return 0;
      const old = uxNotifyShown.get(q.n);
      if (old) old.close();
      const n = new Notification(q.title, { body: q.body, tag: 'ux-' + q.n });
      n.onclick = () => { try { window.focus(); } catch (e) {} n.close(); uxNotifyShown.delete(q.n); ring(26, q.n); };
      uxNotifyShown.set(q.n, n);
      return 1;
    }
    if (q.op === 'remove') {
      const n = uxNotifyShown.get(q.n);
      if (n) { n.close(); uxNotifyShown.delete(q.n); }
      return 1;
    }
    if (q.op === 'badge') {
      if (!navigator.setAppBadge) return 0;
      (q.n > 0 ? navigator.setAppBadge(q.n) : navigator.clearAppBadge()).catch(() => {});
      return 1;
    }
    return 0;
  };
  const notifyAsk = () => {
    if (typeof Notification === 'undefined') return ring(25, 3);
    Notification.requestPermission().then((p) => ring(25, permOf(p)), () => ring(25, 2));
  };
  // Foundation Bundle's fetch/cache in the worker run loop: the page does the async IndexedDB
  // lookup and fetch, keeps the answer under the worker's id, and wakes it with ring type 46 (id,
  // kind 0 cache / 1 fetch, token, status/found, size).  The worker then pulls the bytes with
  // xccRequest('uxBundleTake'), synchronously from `bundleAnswers`, into its own buffer.
  const bundleAnswers = new Map();
  const bundleDb = () => new Promise((resolve, reject) => {
    let rq;
    try { rq = indexedDB.open('xcc-cache', 1); } catch (e) { reject(e); return; }
    rq.onupgradeneeded = () => {
      const d = rq.result;
      if (!d.objectStoreNames.contains('resources')) d.createObjectStore('resources');
    };
    rq.onsuccess = () => resolve(rq.result);
    rq.onerror = () => reject(rq.error);
  });
  const bundleCacheGet = (q) => {
    const done = (v) => {
      const b = v ? new Uint8Array(v) : null;
      bundleAnswers.set(q.id, b);
      ring(46, q.id, 0, q.tok, b ? 1 : 0, b ? b.length : 0);
    };
    if (typeof indexedDB === 'undefined') { done(null); return; }
    bundleDb().then((d) => new Promise((res, rej) => {
      const rq = d.transaction('resources', 'readonly').objectStore('resources').get(q.key);
      rq.onsuccess = () => res(rq.result || null); rq.onerror = () => rej(rq.error);
    })).then(done, () => done(null));
  };
  const bundleCachePut = (q) => {
    if (typeof indexedDB === 'undefined') return;
    bundleDb().then((d) => new Promise((res, rej) => {
      const tx = d.transaction('resources', 'readwrite');
      tx.objectStore('resources').put(q.bytes, q.key);
      tx.oncomplete = () => res(); tx.onerror = () => rej(tx.error);
    })).catch(() => {});
  };
  const bundleFetchDo = (q) => {
    fetch(q.url).then(async (r) => {
      const b = new Uint8Array(await r.arrayBuffer());
      bundleAnswers.set(q.id, b);
      ring(46, q.id, 1, q.tok, r.status, b.length);
    }).catch(() => ring(46, q.id, 1, q.tok, 0, 0));
  };
  const bundleTake = (q) => {
    const b = bundleAnswers.get(q.id);
    if (!b) return -1;
    const n = Math.min(b.length, q.sab.byteLength);
    new Uint8Array(q.sab).set(b.subarray(0, n));
    bundleAnswers.delete(q.id);
    return n;
  };
  // The spelling dictionary's ignored and learned words (#1523): kept in the same store as the
  // dictionary, by language, as UTF-8 text (one lowercase word per line).  The worker asks for a
  // language's list when the dictionary starts (answered through ring type 47: id, found, size)
  // and pulls it with xccRequest('uxSpellTake'); each change is posted to keep.
  const spellAnswers = new Map();
  const spellWordsGet = (q) => {
    const done = (v) => {
      const b = v ? new Uint8Array(v) : null;
      spellAnswers.set(q.id, b);
      ring(47, q.id, b ? 1 : 0, b ? b.length : 0);
    };
    if (typeof indexedDB === 'undefined') { done(null); return; }
    bundleDb().then((d) => new Promise((res, rej) => {
      const rq = d.transaction('resources', 'readonly').objectStore('resources').get('ux-spell-extra:' + q.lang);
      rq.onsuccess = () => res(rq.result || null); rq.onerror = () => rej(rq.error);
    })).then(done, () => done(null));
  };
  const spellWordsPut = (q) => {
    if (typeof indexedDB === 'undefined') return;
    bundleDb().then((d) => new Promise((res, rej) => {
      const tx = d.transaction('resources', 'readwrite');
      tx.objectStore('resources').put(q.bytes, 'ux-spell-extra:' + q.lang);
      tx.oncomplete = () => res(); tx.onerror = () => rej(tx.error);
    })).catch(() => {});
  };
  const spellTake = (q) => {
    const b = spellAnswers.get(q.id);
    if (!b) return -1;
    const n = Math.min(b.length, q.sab.byteLength);
    new Uint8Array(q.sab).set(b.subarray(0, n));
    spellAnswers.delete(q.id);
    return n;
  };
  // the worker's pulls of a picked file: its name, its size, its bytes (into the request's buffer)
  const prevReq = globalThis.xccOnRequest;
  globalThis.xccOnRequest = (req) => {
    const f = req && req.payload && picked.get(req.payload.token);
    if (req && req.kind === 'uxFileName') {
      if (!f) return -1;
      const enc = new TextEncoder().encode(f.name).slice(0, req.payload.sab.byteLength);
      new Uint8Array(req.payload.sab).set(enc);
      return enc.length;
    }
    if (req && req.kind === 'uxTv') return textView(req.payload);
    if (req && req.kind === 'uxClipTest') return clipTest(req.payload);
    if (req && req.kind === 'uxField') return fieldAnswer(req.payload);
    if (req && req.kind === 'uxHtml') return htmlView(req.payload);
    if (req && req.kind === 'uxCamera') return camera(req.payload);
    if (req && req.kind === 'uxNotify') return notify(req.payload);
    if (req && req.kind === 'uxOpenURL') return openURL(req.payload.url);
    if (req && req.kind === 'uxSpellTake') return spellTake(req.payload);
    if (req && req.kind === 'uxFileSize') return f ? f.bytes.length : -1;
    if (req && req.kind === 'uxFileFill') {
      if (!f) return -1;
      new Uint8Array(req.payload.sab).set(f.bytes);
      picked.delete(req.payload.token);
      return f.bytes.length;
    }
    if (req && req.kind === 'uxBundleTake') return bundleTake(req.payload);
    return prevReq ? prevReq(req) : 0;
  };

  // THE FRAME (the worker run loop): the worker draws on a canvas of its own and posts a bitmap of
  // it at each present, because a canvas transferred to a blocked worker never commits a frame.  It
  // is painted on a display canvas laid exactly over the page's canvas; that one takes no pointer
  // events, so clicks and keys still reach the canvas underneath, where the loader listens.
  let display = null;
  const frame = (bmp) => {
    const under = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                  document.querySelector('canvas:not(.ux-display)');
    if (!display) {
      display = document.createElement('canvas');
      display.className = 'ux-display';
      display.style.cssText = 'position:absolute; pointer-events:none; z-index:1;';
      document.body.appendChild(display);
    }
    if (under) {
      const r = under.getBoundingClientRect();
      display.style.left = (r.left + window.scrollX) + 'px';
      display.style.top = (r.top + window.scrollY) + 'px';
      display.style.width = r.width + 'px';
      display.style.height = r.height + 'px';
    }
    if (display.width !== bmp.width || display.height !== bmp.height) { display.width = bmp.width; display.height = bmp.height; }
    display.getContext('2d').drawImage(bmp, 0, 0);
    if (bmp.close) bmp.close();
    globalThis.uxFrames = (globalThis.uxFrames || 0) + 1; // for a gate: frames really painted
  };

  // THE TEXT FIELD (UXTextField, in the worker run loop): while a field has the keyboard, a REAL
  // <input> sits over it, so the browser's own editing works -- IME composition, selection, the
  // clipboard, a phone's keyboard -- none of which a canvas can offer.  Every change goes back as
  // the whole text, UTF-8 through the ring (type 12: token + length, then type 13: token + offset +
  // twenty bytes), and Return as type 14.  Composition is sent once it ends, not stroke by stroke.
  let field = null;      // { el, token }
  const fieldPicks = [];
  globalThis.uxFieldSent = fieldPicks; // what was sent, for a test to read
  const fieldSend = () => {
    if (!field || !globalThis.xccPushEvent) return;
    const bytes = new TextEncoder().encode(field.el.value).slice(0, Math.max(0, field.cap - 1));
    globalThis.xccPushEvent(12, field.token, bytes.length);
    for (let off = 0; off < bytes.length; off += 20) {
      const w = [0, 0, 0, 0, 0];
      for (let k = 0; k < 20 && off + k < bytes.length; k++) w[k >> 2] |= bytes[off + k] << ((k & 3) * 8);
      globalThis.xccPushEvent(13, field.token, off, w[0], w[1], w[2], w[3], w[4]);
    }
    fieldPicks.push(field.el.value);
  };
  // The worker's questions about the <input> (UXTextField.selectionStart, setSelection, replaceSelection),
  // in code points: a JavaScript string counts UTF-16 units.  -1 when this field has no input here.
  const fieldCp = (t, u) => Array.from(t.slice(0, u)).length;
  const fieldU16 = (t, cp) => Array.from(t).slice(0, Math.max(0, cp)).join('').length;
  const fieldAnswer = (q) => {
    if (!field || field.token !== q.token) return -1;
    const el = field.el, t = el.value;
    if (q.op === 'sel') {
      const a = fieldCp(t, el.selectionStart || 0), b = fieldCp(t, el.selectionEnd || 0);
      const w = new Int32Array(q.sab); w[0] = a; w[1] = b - a;
      return 1;
    }
    if (q.op === 'setsel') { el.setSelectionRange(fieldU16(t, q.start), fieldU16(t, q.start + q.len)); return 1; }
    if (q.op === 'focus') { if (document.activeElement !== el) el.focus({ preventScroll: true }); return 1; }
    if (q.op === 'text') { // the value now, as UTF-8 (the worker syncs it at once after replace)
      const b = new TextEncoder().encode(t), out = new Uint8Array(q.sab), n = Math.min(b.length, out.length);
      out.set(b.subarray(0, n));
      return n;
    }
    if (q.op === 'replace') {
      // as typing does, so the browser's own undo has it, where the input has the focus; the input's
      // 'input' event then sends the text once
      if (document.activeElement === el && document.execCommand && document.execCommand('insertText', false, q.text)) return 1;
      el.setRangeText(q.text, el.selectionStart || 0, el.selectionEnd || 0, 'end');
      fieldSend();
      return 1;
    }
    return -1;
  };
  globalThis.uxFieldAnswer = fieldAnswer; // for a test on the page
  // text set from code while the <input> is up (UXTextField.setText): shown, caret at its end, no change
  // sent back (the worker has it)
  const fieldSetText = (o) => {
    if (!field || field.token !== o.token || field.el.value === o.text) return;
    field.el.value = o.text;
    field.el.setSelectionRange(o.text.length, o.text.length);
  };
  // the field's placeholder on its <input>, dimmed as the drawn field draws it (rgb 150); set when
  // the input appears and again when the field's placeholder changes while it is up
  const fieldPlaceCss = () => {
    if (document.getElementById('ux-field-placeholder')) return;
    const st = document.createElement('style');
    st.id = 'ux-field-placeholder';
    st.textContent = '.ux-field::placeholder { color: rgb(150,150,150); opacity: 1; }';
    document.head.appendChild(st);
  };
  // UXWorkspace.openFile on the web: the browser downloads the bytes under the file's name.
  const uxDownload = (d) => {
    const url = URL.createObjectURL(new Blob([d.bytes], { type: d.mime || 'application/octet-stream' }));
    const a = document.createElement('a');
    a.href = url; a.download = d.name || 'file'; a.style.display = 'none';
    document.body.appendChild(a); a.click(); a.remove();
    globalThis.uxLastDownload = { name: a.download, type: d.mime, size: d.bytes.length };  // tests
    (globalThis.uxDownloads = globalThis.uxDownloads || []).push(
      { name: a.download, length: d.bytes.length, text: new TextDecoder().decode(d.bytes) });  // tests
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };
  globalThis.uxDownload = uxDownload;
  // UXWorkspace.openURL on the web: a new window with no opener to the app.
  const openURL = (url) => {
    try {
      const w = window.open(String(url), '_blank', 'noopener');
      if (w) { try { w.opener = null; } catch (e) {} }
      return 1;
    } catch (e) { return 0; }
  };
  const fieldSetPlace = (o) => {
    if (!field || field.token !== o.token) return;
    fieldPlaceCss();
    if (o.text) field.el.placeholder = o.text; else field.el.removeAttribute('placeholder');
  };
  const fieldHide = (token) => {
    if (field && (token === undefined || token === field.token)) { field.el.remove(); field = null; }
  };
  // Spell checking here would be the BROWSER's, which may be a cloud service the user turned on
  // (Chrome's Enhanced spell check, Edge's Editor), and a page can neither see nor stop that.  So no
  // editor or field of the page is ever spell checked: spellcheck is written false, since a browser
  // checks editable text by default.  (An element's wish is still kept in data-spell, unused.)
  const uxSpellApply = (el) => { el.spellcheck = false; };
  // Sensitive text (UXTextField/UXTextView.setSensitive): shown, but the browser does not spellcheck,
  // correct, capitalise, complete or offer writing suggestions for it.
  const uxQuiet = (el, on) => {
    el.dataset.sensitive = on ? '1' : '';
    uxSpellApply(el);
    for (const [k, v] of [['autocorrect', 'off'], ['autocapitalize', 'off'], ['autocomplete', 'off'], ['writingsuggestions', 'false']]) {
      if (on) el.setAttribute(k, v); else el.removeAttribute(k);
    }
  };
  const fieldShow = (f) => {
    fieldHide();
    const canvas = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                   document.querySelector('canvas');
    const r = canvas ? canvas.getBoundingClientRect() : { left: 0, top: 0 };
    const el = document.createElement('input');
    el.type = (f.secure & 1) ? 'password' : 'text';
    el.className = 'ux-field';
    el.dataset.spell = (f.secure & 1) ? '' : '1';
    uxSpellApply(el);
    if (f.secure & 2) uxQuiet(el, true);
    if (f.secure & 8) { // a number (UXTextField.setDigits): the numeric keyboard, nothing corrected
      el.inputMode = 'numeric';
      for (const [k, v] of [['autocorrect', 'off'], ['autocapitalize', 'off'], ['autocomplete', 'off']]) el.setAttribute(k, v);
      el.spellcheck = false;
    }
    el.value = f.text;
    el.style.cssText = `position:absolute; z-index:900; box-sizing:border-box; margin:0;
      left:${r.left + window.scrollX + f.x}px; top:${r.top + window.scrollY + f.y}px;
      width:${f.w}px; height:${f.h}px; font:13px system-ui, sans-serif; padding:0 4px;
      border:1px solid #2a6fdb; border-radius:3px; background:#fff; color:#1c1b1f; outline:none;`;
    field = { el, token: f.token, cap: f.cap || 256 };
    el.addEventListener('input', (e) => { if (!e.isComposing) fieldSend(); });
    el.addEventListener('compositionend', () => fieldSend());
    const keys = (f.secure & 4) !== 0; // its owner hears Up, Down, Escape, Backspace at the start and Tab
    el.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.isComposing) {
        e.preventDefault();
        fieldSend();
        if (globalThis.xccPushEvent) globalThis.xccPushEvent(14, field.token);
        return;
      }
      if (!keys || e.isComposing || !globalThis.xccPushEvent) return;
      // the worker cannot answer in time to keep a key from the input, so Up and Down (which would only
      // move the caret to an end) are always kept from it; Escape and Backspace at the start do nothing
      // in an <input> anyway
      const k = e.key === 'ArrowUp' ? 1 : e.key === 'ArrowDown' ? 2 : e.key === 'Escape' ? 3
              : (e.key === 'Backspace' && el.selectionStart === 0 && el.selectionEnd === 0) ? 4
              : e.key === 'Tab' ? (e.shiftKey ? 6 : 5) : 0;
      if (!k) return;
      // Tab too is kept from the page: the worker moves the focus itself when the owner does not take it
      if (k <= 2 || k >= 5) e.preventDefault();
      fieldSend();
      globalThis.xccPushEvent(40, field.token, k);
    });
    document.body.appendChild(el);
    el.focus();
    el.setSelectionRange(el.value.length, el.value.length);
  };

  // THE TEXT VIEW (UXTextView): a contenteditable <div> over the view's rect, there while the view
  // is, so the browser does the editing -- typing, the caret, selection, IME, the clipboard, emoji, a
  // phone's keyboard.  Its content is rendered from UTF-8 text and style runs (five ints each: byte
  // start, byte length, flags, colour, size; flags 1 bold, 2 italic, 4 underline, 8 monospace, 64
  // strikethrough, and the paragraph's alignment in bits 4-5, its quote level in bits 8-10 and 2048 a
  // list item) as one <div> per paragraph of <span>s, and read back the same way.  A quote level is
  // an indent of its <div>; a list item's later lines hang past its marker (a negative text-indent).  The worker asks for the content, the selection and edits with xccRequest
  // ('uxTv'), which is answered here at once.  The user's edits go to the worker through the ring:
  // type 17 (id) the content changed, 18 (id) the selection moved, 19 (id, 0 undo / 1 redo) an
  // undo key.  Undo is the worker's: the browser's own stops working once content is set from code.
  const tvs = new Map(); // id -> { el, typing }
  const tvAligns = ['left', 'right', 'center', 'justify'];
  // a paragraph's quote level, list bit, heading level (bits 12-13; its bold and size come in its runs)
  // and indent steps (bits 14-16); a run's font family is bits 17-22 of its flags, an index into
  // tvFonts (op 'font'), and its size word is the size in bits 0-7 and the highlight above (1 black)
  const TV_PARA = (7 << 8) | 2048 | (3 << 12) | (7 << 14);
  const TV_FONT = 63 << 17;
  const tvFonts = [];
  const tvParaStyle = (d, pf) => {
    const q = (pf >> 8) & 7, list = (pf & 2048) !== 0, ind = (pf >> 14) & 7;
    d.style.marginLeft = ((q + ind) * 24 + (list ? 18 : 0)) + 'px';
    d.style.textIndent = list ? '-18px' : '0px';
    d.dataset.p = pf;
  };
  const tvSpan = (text, f, c, z) => {
    const sp = document.createElement('span');
    sp.dataset.f = f; sp.dataset.c = c; sp.dataset.s = z;
    let css = '';
    if (f & 1) css += 'font-weight:bold;';
    if (f & 2) css += 'font-style:italic;';
    if (f & (4 | 64)) css += 'text-decoration:' + ((f & 4) ? 'underline ' : '') + ((f & 64) ? 'line-through' : '') + ';';
    const fam = tvFonts[(f >> 17) & 63];
    if (f & 8) css += 'font-family:ui-monospace,Menlo,Consolas,monospace;';
    else if (fam) css += 'font-family:"' + fam.replace(/["\\;<>]/g, '') + '";';
    if (c & 0x1000000) css += 'color:#' + (c & 0xffffff).toString(16).padStart(6, '0') + ';';
    if (z & 255) css += 'font-size:' + (z & 255) + 'px;';
    const hi = (z >>> 8) & 0xffffff;
    if (hi) css += 'background-color:#' + (hi === 1 ? 0 : hi).toString(16).padStart(6, '0') + ';';
    sp.style.cssText = css;
    sp.textContent = text;
    return sp;
  };
  const enc = new TextEncoder(), dec = new TextDecoder();
  const u8len = (t) => enc.encode(t).length;
  // A UTF-8 byte offset into t as a UTF-16 index (backed off to a character's start), and back.
  const u16of = (t, b) => {
    const bytes = enc.encode(t);
    if (b <= 0) return 0;
    if (b >= bytes.length) return t.length;
    while (b > 0 && (bytes[b] & 0xc0) === 0x80) b--;
    return dec.decode(bytes.slice(0, b)).length;
  };
  const u8of = (t, i) => {
    if (i > 0 && i < t.length) { const c = t.charCodeAt(i); if (c >= 0xdc00 && c < 0xe000) i--; }
    return u8len(t.slice(0, i));
  };
  // A text view's placeholder: its words in data-placeholder, shown by a ::before rule while the
  // editor has no text (the ux-tv-empty class, kept by phSync after each render and each input).
  const phCss = () => {
    if (document.getElementById('ux-tv-placeholder')) return;
    const s = document.createElement('style');
    s.id = 'ux-tv-placeholder';
    s.textContent = '.ux-textview.ux-tv-empty::before { content: attr(data-placeholder); position: absolute; left: 6px; top: 4px; ' +
      'color: #8e8e93; pointer-events: none; }';
    document.head.appendChild(s);
  };
  const phSync = (el) => {
    el.classList.toggle('ux-tv-empty', !!el.dataset.placeholder && el.textContent.length === 0);
  };
  const tvRender = (el, text, runs) => {
    queueMicrotask(() => phSync(el)); // once this render has written the editor
    // paragraphs of [text, f, c, z] pieces
    const paras = [[]];
    let aligns = [0];
    let pfs = [0];
    const take = (piece, f, c, z) => {
      const parts = piece.split('\n');
      parts.forEach((pt, k) => {
        if (k > 0) { paras.push([]); aligns.push(0); pfs.push(0); }
        if (pt.length) paras[paras.length - 1].push([pt, f, c, z]);
        // a run's alignment, quote level and list bit are its paragraphs': each it has text in, and
        // each whose newline it has
        if (pt.length || k < parts.length - 1) {
          if ((f >> 4) & 3) aligns[aligns.length - 1] = (f >> 4) & 3;
          if (f & TV_PARA) pfs[pfs.length - 1] = f & TV_PARA;
        }
      });
    };
    const bytes = enc.encode(text);
    let at = 0;
    for (let k = 0; k <= runs.length / 5; k++) {
      const st = k < runs.length / 5 ? runs[k * 5] : bytes.length;
      const ln = k < runs.length / 5 ? runs[k * 5 + 1] : 0;
      if (st > at) take(dec.decode(bytes.slice(at, st)), 0, 0, 0);
      if (k < runs.length / 5 && ln > 0) take(dec.decode(bytes.slice(st, st + ln)), runs[k * 5 + 2], runs[k * 5 + 3], runs[k * 5 + 4]);
      at = Math.max(at, st + ln);
    }
    el.textContent = '';
    paras.forEach((ps, k) => {
      const d = document.createElement('div');
      d.style.textAlign = tvAligns[aligns[k]];
      d.dataset.a = aligns[k];
      tvParaStyle(d, pfs[k]);
      for (const [pt, f, c, z] of ps) d.appendChild(tvSpan(pt, f, c, z));
      if (!ps.length) d.appendChild(document.createElement('br'));
      el.appendChild(d);
    });
  };
  // The content as paragraphs of styled text nodes: [{align, nodes: [{node, text, f, c, z}]}].
  const tvWalk = (el) => {
    const paras = [];
    let cur = null;
    const para = (block) => {
      const a = block ? (block.dataset.a !== undefined ? +block.dataset.a
                         : Math.max(0, tvAligns.indexOf(getComputedStyle(block).textAlign))) : 0;
      const pf = block && block.dataset.p !== undefined ? +block.dataset.p & TV_PARA : 0;
      cur = { align: a, pf, nodes: [], block };
      paras.push(cur);
    };
    const styleOf = (n) => {
      let f = 0, c = 0, z = 0;
      for (let e = n.parentElement; e && e !== el; e = e.parentElement) {
        if (e.dataset && e.dataset.f !== undefined) { f |= +e.dataset.f & (15 | 64 | TV_FONT); if (!c) c = +e.dataset.c; if (!z) z = +e.dataset.s; }
        const tag = e.tagName;
        if (tag === 'B' || tag === 'STRONG') f |= 1;
        if (tag === 'I' || tag === 'EM') f |= 2;
        if (tag === 'U') f |= 4;
        if (tag === 'S' || tag === 'STRIKE' || tag === 'DEL') f |= 64;
      }
      return [f, c, z];
    };
    const visit = (n) => {
      if (n.nodeType === 3) {
        if (!cur) para(null);
        const [f, c, z] = styleOf(n);
        cur.nodes.push({ node: n, text: n.nodeValue, f, c, z });
      } else if (n.tagName === 'BR') {
        if (!cur) para(null);
        // a <br> that is not its block's last child is a line break inside it
        if (n.nextSibling) { cur.nodes.push({ node: n, text: '\n', f: 0, c: 0, z: 0 }); }
      } else if (n.tagName === 'DIV' || n.tagName === 'P') {
        para(n);
        for (const k of n.childNodes) visit(k);
        cur = null;
      } else {
        for (const k of n.childNodes) visit(k);
      }
    };
    for (const k of el.childNodes) visit(k);
    if (!paras.length) para(null);
    return paras;
  };
  // The plain text, and a UTF-16 index for each (node, offset) found in it.
  const tvText = (paras) => paras.map((p) => p.nodes.map((x) => x.text).join('')).join('\n');
  const tvRead = (el) => {
    const paras = tvWalk(el);
    let text = '';
    const runs = [];
    let bytes = 0;
    paras.forEach((p, k) => {
      if (k > 0) {
        // the newline takes the previous paragraph's alignment, quote level and list bit
        runs.push(bytes, 1, ((paras[k - 1].align & 3) << 4) | paras[k - 1].pf, 0, 0);
        text += '\n'; bytes += 1;
      }
      for (const x of p.nodes) {
        if (!x.text.length) continue;
        const n = u8len(x.text);
        const f = (x.text === '\n' ? 0 : x.f) | ((p.align & 3) << 4) | p.pf;
        const last = runs.length - 5;
        if (last >= 0 && runs[last] + runs[last + 1] === bytes && runs[last + 2] === f &&
            runs[last + 3] === x.c && runs[last + 4] === x.z) runs[last + 1] += n;
        else runs.push(bytes, n, f, x.c, x.z);
        text += x.text; bytes += n;
      }
    });
    return { text, runs };
  };
  // DOM position -> UTF-16 index in tvText, and back.
  const tvIndexOf = (el, node, off) => {
    const paras = tvWalk(el);
    let at = 0;
    for (let k = 0; k < paras.length; k++) {
      const p = paras[k];
      if (k > 0) at += 1;
      if (p.block && (node === p.block || node === el && el.childNodes[off] === p.block)) {
        if (node === el) return at;
        // (block, off): the off-th child of the block
        let a2 = at;
        for (const x of p.nodes) { if (p.block.childNodes[off] && (p.block.childNodes[off] === x.node || p.block.childNodes[off].contains(x.node))) return a2; a2 += x.text.length; }
        return a2;
      }
      for (const x of p.nodes) {
        if (x.node === node) return at + (x.node.nodeType === 3 ? off : 0);
        if (node.nodeType === 1 && node.contains(x.node) && node !== x.node) {
          // (element, off): before the off-th child
          const ch = node.childNodes[off];
          if (ch && (ch === x.node || ch.contains(x.node))) return at;
        }
        at += x.text.length;
      }
    }
    return at;
  };
  const tvPosOf = (el, idx) => {
    const paras = tvWalk(el);
    let at = 0;
    for (let k = 0; k < paras.length; k++) {
      const p = paras[k];
      if (k > 0) at += 1;
      let end = at + p.nodes.reduce((a, x) => a + x.text.length, 0);
      if (idx <= end) {
        let a2 = at;
        for (const x of p.nodes) {
          if (x.node.nodeType === 3 && idx <= a2 + x.text.length) return [x.node, idx - a2];
          a2 += x.text.length;
        }
        return [p.block || el, p.block ? 0 : el.childNodes.length];
      }
      at = end;
    }
    return [el, el.childNodes.length];
  };
  const tvSel = (t) => {
    const sel = document.getSelection();
    if (!sel || !sel.rangeCount || !t.el.contains(sel.anchorNode)) return t.lastSel || [0, 0];
    const r = sel.getRangeAt(0);
    const text = tvText(tvWalk(t.el));
    const a = tvIndexOf(t.el, r.startContainer, r.startOffset), b = tvIndexOf(t.el, r.endContainer, r.endOffset);
    const s8 = u8of(text, a), e8 = u8of(text, b);
    return [s8, e8 - s8];
  };
  const tvSetSel = (t, s8, l8) => {
    const text = tvText(tvWalk(t.el));
    const a = u16of(text, s8), b = u16of(text, s8 + l8);
    t.lastSel = [s8, l8];
    t.quietSel = true;
    const sel = document.getSelection();
    const r = document.createRange();
    const [n0, o0] = tvPosOf(t.el, a), [n1, o1] = tvPosOf(t.el, b);
    r.setStart(n0, o0); r.setEnd(n1, o1);
    if (document.activeElement === t.el || !document.activeElement || document.activeElement === document.body) {
      sel.removeAllRanges(); sel.addRange(r);
      tvPaint(t, null);
    } else {
      tvPaint(t, r); // not the document's selection to hold: painted
    }
  };
  const tvPush = (type, id, a) => { if (globalThis.xccPushEvent) globalThis.xccPushEvent(type, id, a || 0); };
  // Which edge (UX_TV_EDGE_*) an arrow, Backspace or Delete would take the caret over, or 0: up on the
  // first line, down on the last, left or Backspace at the start, right or Delete at the end, with
  // nothing selected.  Lines are told apart by the caret's rectangle against the text's first and last.
  const tvEdge = (t, key) => {
    const sel = document.getSelection();
    if (!sel || sel.rangeCount === 0 || !sel.isCollapsed || !t.el.contains(sel.anchorNode)) return 0;
    const at = sel.getRangeAt(0);
    const before = document.createRange(); before.setStart(t.el, 0); before.setEnd(at.startContainer, at.startOffset);
    const after = document.createRange(); after.setStart(at.startContainer, at.startOffset); after.setEnd(t.el, t.el.childNodes.length);
    const atStart = before.toString().length === 0, atEnd = after.toString().replace(/\n$/, '').length === 0;
    if (key === 'ArrowLeft') return atStart ? 3 : 0;
    if (key === 'ArrowRight') return atEnd ? 4 : 0;
    if (key === 'Backspace') return atStart ? 5 : 0;
    if (key === 'Delete') return atEnd ? 6 : 0;
    if (key !== 'ArrowUp' && key !== 'ArrowDown') return 0;
    if (atStart && key === 'ArrowUp') return 1;
    if (atEnd && key === 'ArrowDown') return 2;
    const rects = at.getClientRects();
    const caret = rects.length ? rects[0] : null;
    const all = document.createRange(); all.selectNodeContents(t.el);
    const lines = all.getClientRects();
    if (!caret || lines.length === 0) return 0;
    const lh = parseFloat(getComputedStyle(t.el).lineHeight) || caret.height || 16;
    if (key === 'ArrowUp') return caret.top - lines[0].top < lh * 0.5 ? 1 : 0;
    return lines[lines.length - 1].bottom - caret.bottom < lh * 0.5 ? 2 : 0;
  };
  // Shift with an arrow, the selection's moving end at the text's edge (UX_TV_EDGE_EXTEND_*): up 11 on the
  // first line, down 12 on the last, left 13 at the start, right 14 at the end, whatever is selected.
  const tvExtend = (t, key) => {
    const sel = document.getSelection();
    if (!sel || sel.rangeCount === 0 || !t.el.contains(sel.anchorNode)) return 0;
    const at = sel.getRangeAt(0);
    const before = document.createRange(); before.setStart(t.el, 0); before.setEnd(at.startContainer, at.startOffset);
    const after = document.createRange(); after.setStart(at.endContainer, at.endOffset); after.setEnd(t.el, t.el.childNodes.length);
    const atStart = before.toString().length === 0, atEnd = after.toString().replace(/\n$/, '').length === 0;
    if (key === 'ArrowLeft') return atStart ? 13 : 0;
    if (key === 'ArrowRight') return atEnd ? 14 : 0;
    if (key !== 'ArrowUp' && key !== 'ArrowDown') return 0;
    if (key === 'ArrowUp' && atStart) return 11;
    if (key === 'ArrowDown' && atEnd) return 12;
    const all = document.createRange(); all.selectNodeContents(t.el);
    const lines = all.getClientRects();
    const lh = parseFloat(getComputedStyle(t.el).lineHeight) || 16;
    const end = document.createRange();
    if (key === 'ArrowUp') { end.setStart(at.startContainer, at.startOffset); end.collapse(true); }
    else { end.setStart(at.endContainer, at.endOffset); end.collapse(true); }
    const rs = end.getClientRects();
    const c = rs.length ? rs[0] : null;
    if (!c || lines.length === 0) return 0;
    if (key === 'ArrowUp') return c.top - lines[0].top < lh * 0.5 ? 11 : 0;
    return lines[lines.length - 1].bottom - c.bottom < lh * 0.5 ? 12 : 0;
  };
  // A selection the page cannot hold in the document's one selection (an editor without the focus, its
  // share of a document's selection across blocks) is painted with the CSS Custom Highlight API instead.
  const tvHl = (globalThis.CSS && CSS.highlights && globalThis.Highlight) ? new Highlight() : null;
  if (tvHl) {
    CSS.highlights.set('ux-tv-sel', tvHl);
    const st = document.createElement('style');
    st.textContent = '::highlight(ux-tv-find) { background-color: #ffeb5a; color: inherit; }\n' +
      '::highlight(ux-tv-findcur) { background-color: #ff9600; color: inherit; }\n' +
      '::highlight(ux-tv-sel) { background-color: #b4d5fe; color: inherit; }\n' +
      '::highlight(ux-tv-spell) { text-decoration: underline wavy #e00000; text-decoration-skip-ink: none; }';
    document.head.appendChild(st);
  }
  // A find's matches (UXTextView.find), painted with two more highlights: never in the document.
  const tvFindHl = tvHl ? new Highlight() : null, tvFindCurHl = tvHl ? new Highlight() : null;
  if (tvHl) { CSS.highlights.set('ux-tv-find', tvFindHl); CSS.highlights.set('ux-tv-findcur', tvFindCurHl); }
  // Spelling marks (#1523): one highlight across the page's editors, ranges added per view.
  const tvSpellHl = tvHl ? new Highlight() : null;
  if (tvHl) CSS.highlights.set('ux-tv-spell', tvSpellHl);
  const tvSetSpell = (t, ranges) => {
    if (!tvSpellHl) return;
    for (const r of (t.spellRanges || [])) tvSpellHl.delete(r);
    t.spellRanges = [];
    if (!ranges || !ranges.length) return;
    const text = tvText(tvWalk(t.el));
    for (let i = 0; i < ranges.length; i += 2) {
      const a = u16of(text, ranges[i]), b = u16of(text, ranges[i] + ranges[i + 1]);
      const r = document.createRange();
      const [n0, o0] = tvPosOf(t.el, a), [n1, o1] = tvPosOf(t.el, b);
      r.setStart(n0, o0); r.setEnd(n1, o1);
      t.spellRanges.push(r); tvSpellHl.add(r);
    }
  };
  const tvSetFind = (t, ranges, current) => {
    if (!tvFindHl) return;
    for (const r of (t.find || [])) { tvFindHl.delete(r); tvFindCurHl.delete(r); }
    t.find = []; t.findCur = -1;
    const text = tvText(tvWalk(t.el));
    for (let i = 0; i < ranges.length; i += 2) {
      const a = u16of(text, ranges[i]), b = u16of(text, ranges[i] + ranges[i + 1]);
      const r = document.createRange();
      const [n0, o0] = tvPosOf(t.el, a), [n1, o1] = tvPosOf(t.el, b);
      r.setStart(n0, o0); r.setEnd(n1, o1);
      t.find.push(r);
      (i / 2 === current ? tvFindCurHl : tvFindHl).add(r);
    }
    t.findCur = current;
  };
  const tvPaint = (t, r) => {
    if (!tvHl) return;
    if (t.hl) { tvHl.delete(t.hl); t.hl = null; }
    if (r && !r.collapsed) { t.hl = r; tvHl.add(r); }
  };
  // The byte offset of the character under client point (cx, cy) of the editor, or -1 off the text: the
  // caret boundary there, and the character after it or before it, whichever's box holds the point.
  const tvCharAt = (t, cx, cy) => {
    let n = null, o = 0;
    if (document.caretPositionFromPoint) { const cp = document.caretPositionFromPoint(cx, cy); if (cp) { n = cp.offsetNode; o = cp.offset; } }
    else if (document.caretRangeFromPoint) { const cr = document.caretRangeFromPoint(cx, cy); if (cr) { n = cr.startContainer; o = cr.startOffset; } }
    if (!n || !t.el.contains(n)) return -1;
    const text = tvText(tvWalk(t.el)), i = tvIndexOf(t.el, n, o);
    for (const c of [i, i - 1]) {
      if (c < 0 || c >= text.length || text[c] === '\n') continue;
      const [a, ao] = tvPosOf(t.el, c), [b, bo] = tvPosOf(t.el, c + 1), r = document.createRange();
      try { r.setStart(a, ao); r.setEnd(b, bo); } catch (e) { continue; }
      for (const rc of r.getClientRects())
        if (cx >= rc.left && cx < rc.right && cy >= rc.top && cy < rc.bottom) return u8of(text, c);
    }
    return -1;
  };
  // A click (no drag, nothing selected after it) in an editor the user cannot edit: the character under
  // it, to the worker (ring 31: a = window * 4096 + node, b = the byte offset), for the toolkit's links.
  const tvClicks = (t, id) => {
    let down = null;
    t.el.addEventListener('pointerdown', (e) => {
      down = e.button === 0 && t.el.contentEditable === 'false' ? { x: e.clientX, y: e.clientY, at: tvCharAt(t, e.clientX, e.clientY) } : null;
    });
    t.el.addEventListener('pointerup', (e) => {
      const d = down;
      down = null;
      if (!d || d.at < 0 || Math.abs(e.clientX - d.x) > 4 || Math.abs(e.clientY - d.y) > 4) return;
      const sel = document.getSelection();
      if (sel && !sel.isCollapsed && t.el.contains(sel.anchorNode)) return;
      tvPush(31, id, d.at);
    });
  };
  const tvMake = (q) => {
    if (tvs.has(q.id)) return;
    const el = document.createElement('div');
    el.className = 'ux-textview';
    el.contentEditable = 'true';
    el.dataset.spell = ''; // the toolkit says what it wants once the view is attached ('spelling')
    uxSpellApply(el);
    el.style.cssText = `position:absolute; z-index:800; box-sizing:border-box; margin:0; overflow:auto;
      font:13px system-ui, sans-serif; padding:4px 6px; border:1px solid #b9b9b9; background:#fff;
      color:#1c1b1f; outline:none; white-space:pre-wrap; overflow-wrap:break-word;`;
    const t = { el, typing: null, lastSel: [0, 0], quietSel: false, composing: false };
    tvs.set(q.id, t);
    tvClicks(t, q.id);
    // Spelling under the right button (#1523): a right-click on a marked word asks the worker for
    // its spelling menu (suggestions, Ignore Spelling, Learn Spelling) at the pointer's place in the
    // window (ring 48: id, byte offset, x, y); anywhere else opens the browser's own menu.
    el.addEventListener('contextmenu', (e) => {
      if (!globalThis.xccPushEvent) return; // plain page: the browser's own menu
      const at = tvCharAt(t, e.clientX, e.clientY);
      if (at < 0) return;
      const sp = t.spell || [];
      let mark = false;
      for (let i = 0; i < sp.length; i += 2) if (at >= sp[i] && at < sp[i] + sp[i + 1]) { mark = true; break; }
      if (!mark) return;
      e.preventDefault();
      const c = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') || document.querySelector('canvas');
      const r = c ? c.getBoundingClientRect() : { left: 0, top: 0 };
      ring(48, q.id, at, Math.round(e.clientX - r.left), Math.round(e.clientY - r.top));
    });
    tvRender(el, '', []);
    el.addEventListener('compositionstart', () => { t.composing = true; });
    el.addEventListener('compositionend', () => { t.composing = false; tvPush(17, q.id); });
    el.addEventListener('input', (e) => { phSync(el); if (!e.isComposing && !t.composing) { t.typed = true; tvPush(17, q.id); } });
    el.addEventListener('beforeinput', (e) => {
      if (e.inputType === 'historyUndo' || e.inputType === 'historyRedo') {
        e.preventDefault();
        tvPush(19, q.id, e.inputType === 'historyRedo' ? 1 : 0);
        return;
      }
      // a style chosen at an empty selection: what is typed next is a span of that style
      if (t.typing && e.inputType === 'insertText' && !e.isComposing && e.data && t.el.isContentEditable) { // not into a read-only one
        e.preventDefault();
        const sel = document.getSelection();
        const r = sel.getRangeAt(0);
        r.deleteContents();
        const sp = tvSpan(e.data, t.typing.f & (15 | 64 | TV_FONT), t.typing.c, t.typing.z);
        r.insertNode(sp);
        r.setStart(sp.firstChild, sp.firstChild.length); r.collapse(true);
        sel.removeAllRanges(); sel.addRange(r);
        t.typing = null;
        t.typed = true;
        tvPush(17, q.id);
      }
    });
    el.addEventListener('paste', (e) => {
      // pasted as text, in the style at the caret: a page's styles are not this view's
      e.preventDefault();
      const s = (e.clipboardData && e.clipboardData.getData('text/plain')) || '';
      if (s) document.execCommand('insertText', false, s);
    });
    el.addEventListener('keydown', (e) => {
      const mod = isMac ? e.metaKey : e.ctrlKey;
      // Tab and Shift-Tab: a tab typed, or the toolkit moves the keyboard on (UXTextView.acceptsTab); a
      // document's block (tabs 2) leaves them to the browser
      const tabs = t.tabs === undefined ? 1 : t.tabs;
      if (e.key === 'Tab' && tabs !== 2 && !e.ctrlKey && !e.altKey && !e.metaKey && !t.composing) {
        e.preventDefault(); e.stopPropagation();
        if (!e.shiftKey && tabs === 1 && t.el.isContentEditable) document.execCommand('insertText', false, '\t');
        else tvPush(30, q.id, e.shiftKey ? 21 : 20);
        return;
      }
      // the caret trying to leave the text: the toolkit's (a document moves to the block beside it)
      if (t.edges && !mod && !e.altKey && !e.shiftKey && !t.composing) {
        const edge = tvEdge(t, e.key);
        if (edge) { e.preventDefault(); e.stopPropagation(); tvPush(30, q.id, edge); return; }
      }
      // Control-Tab (Shift-Control-Tab), where the browser lets the page have it: out of the text to a
      // document's next (previous) part
      if ((t.edges || tabs !== 2) && e.key === 'Tab' && e.ctrlKey && !e.altKey && !e.metaKey && !t.composing) {
        e.preventDefault(); e.stopPropagation(); tvPush(30, q.id, e.shiftKey ? 16 : 15); return;
      }
      // Command-B, -I, -U (Control off Apple's platforms): the toolkit toggles the style, in every text
      // view (not only a document's, which take the caret's edges)
      if (mod && !e.altKey && !e.shiftKey && !t.composing && /^[biuBIU]$/.test(e.key)) {
        const k = e.key.toLowerCase();
        e.preventDefault(); e.stopPropagation(); tvPush(30, q.id, k === 'b' ? 17 : k === 'i' ? 18 : 19); return;
      }
      // Shift with an arrow at the edge: the selection goes on into the next block
      if (t.edges && !mod && !e.altKey && e.shiftKey && !t.composing) {
        const edge = tvExtend(t, e.key);
        if (edge) { e.preventDefault(); e.stopPropagation(); tvPush(30, q.id, edge); return; }
      }
      if (mod && !e.altKey && (e.key === 'z' || e.key === 'Z' || (!isMac && (e.key === 'y' || e.key === 'Y')))) {
        e.preventDefault();
        tvPush(19, q.id, (e.shiftKey || e.key === 'y' || e.key === 'Y') ? 1 : 0);
      }
      // the view's editing keys are its own, not the menu bar's
      if (mod) e.stopPropagation();
    });
    document.body.appendChild(el);
  };
  document.addEventListener('selectionchange', () => {
    for (const [id, t] of tvs) {
      const sel = document.getSelection();
      if (!sel || !sel.anchorNode || !t.el.contains(sel.anchorNode)) continue;
      const now = tvSel(t);
      if (t.quietSel || t.typed) { t.quietSel = false; t.typed = false; t.lastSel = now; continue; }
      if (now[0] !== t.lastSel[0] || now[1] !== t.lastSel[1]) { t.lastSel = now; t.typing = null; tvPush(18, id); }
    }
  });
  const tvFrame = (q) => {
    const t = tvs.get(q.id);
    if (!t) return;
    const canvas = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') ||
                   document.querySelector('canvas');
    const r = canvas ? canvas.getBoundingClientRect() : { left: 0, top: 0 };
    const st = t.el.style;
    st.left = (r.left + window.scrollX + q.x) + 'px'; st.top = (r.top + window.scrollY + q.y) + 'px';
    st.width = q.w + 'px'; st.height = q.h + 'px';
    st.display = q.hidden ? 'none' : 'block';
  };
  // The worker's text-view requests (and, on a plain page, the browser shim's direct calls).
  const textView = (q) => {
    if (q.op === 'make') { tvMake(q); tvFrame(q); return 1; }
    if (q.op === 'spellPolicy') return 1; // no policy opens the browser's checker (see uxSpellApply)
    if (q.op === 'menuSuspend') { globalThis.uxMenuSuspended = !!q.on; return 1; } // a shortcut being recorded
    if (q.op === 'drawnFocus') {
      // the keyboard to a view the toolkit draws: off any editor, onto the canvas (focusable from code)
      const ae = document.activeElement;
      if (ae && ae.classList && ae.classList.contains('ux-textview')) ae.blur();
      const c = document.getElementById('ux-canvas') || document.getElementById('xcc-canvas') || document.querySelector('canvas');
      if (c) { if (!c.hasAttribute('tabindex')) c.tabIndex = -1; c.focus({ preventScroll: true }); }
      return 1;
    }
    if (q.op === 'frame') { tvFrame(q); return 1; }
    if (q.op === 'font') { if (q.index > 0 && q.index < 64) tvFonts[q.index] = String(q.name); return 1; }
    const t = tvs.get(q.id);
    if (!t) return -1;
    if (q.op === 'set') { tvPaint(t, null); tvRender(t.el, dec.decode(q.text), q.runs); t.typing = null; tvSetSel(t, 0, 0); tvSetSpell(t, t.spell || []); return 1; }
    if (q.op === 'replace') {
      const cur = tvRead(t.el);
      const bytes = enc.encode(cur.text);
      const ins = q.text, n = ins.length;
      // the new content: the bytes before, the replacement, the bytes after; runs likewise
      const out = new Uint8Array(bytes.length - q.len + n);
      out.set(bytes.slice(0, q.start)); out.set(ins, q.start); out.set(bytes.slice(q.start + q.len), q.start + n);
      const runs = [];
      for (let k = 0; k < cur.runs.length; k += 5) {
        const s0 = cur.runs[k], e0 = s0 + cur.runs[k + 1];
        const keep = (a, b, shift) => { if (b > a) runs.push(a + shift, b - a, cur.runs[k + 2], cur.runs[k + 3], cur.runs[k + 4]); };
        keep(s0, Math.min(e0, q.start), 0);
        keep(Math.max(s0, q.start + q.len), e0, n - q.len);
      }
      for (let k = 0; k < q.runs.length; k += 5) runs.push(q.runs[k] + q.start, q.runs[k + 1], q.runs[k + 2], q.runs[k + 3], q.runs[k + 4]);
      const order = [];
      for (let k = 0; k < runs.length; k += 5) order.push(runs.slice(k, k + 5));
      order.sort((x, y) => x[0] - y[0]);
      const sel = tvSel(t);
      tvRender(t.el, dec.decode(out), [].concat(...order));
      tvSetSel(t, sel[0], sel[1]);
      tvSetSpell(t, t.spell || []);
      return 1;
    }
    if (q.op === 'size') { const c = tvRead(t.el); const w = new Int32Array(q.sab); w[0] = u8len(c.text); w[1] = c.runs.length / 5; return 1; }
    if (q.op === 'read') {
      const c = tvRead(t.el);
      const b = enc.encode(c.text).slice(0, q.cap);
      new Uint8Array(q.text).set(b);
      const k = Math.min(q.maxRuns, c.runs.length / 5);
      new Int32Array(q.runs).set(c.runs.slice(0, k * 5));
      return k;
    }
    if (q.op === 'sel') { const s = tvSel(t); const w = new Int32Array(q.sab); w[0] = s[0]; w[1] = s[1]; return 1; }
    // For a test: a press on the character at byte q.at and its release there (q.drag: 80 px on, the text
    // between selected as a drag would), through the editor's own pointer listeners
    if (q.op === 'testClick') {
      const text = tvText(tvWalk(t.el)), c = u16of(text, q.at), [a, ao] = tvPosOf(t.el, c), [b, bo] = tvPosOf(t.el, c + 1);
      const r = document.createRange(); r.setStart(a, ao); r.setEnd(b, bo);
      const rc = r.getClientRects()[0];
      if (!rc) return 0;
      const x = (rc.left + rc.right) / 2, y = (rc.top + rc.bottom) / 2, ux = q.drag ? x + 80 : x;
      t.el.dispatchEvent(new PointerEvent('pointerdown', { clientX: x, clientY: y, button: 0, bubbles: true }));
      if (q.drag) { const e = Math.min(c + 6, text.length), [p, po] = tvPosOf(t.el, e); const s2 = document.getSelection(); s2.setBaseAndExtent(a, ao, p, po); }
      t.el.dispatchEvent(new PointerEvent('pointerup', { clientX: ux, clientY: y, button: 0, bubbles: true }));
      if (q.drag) document.getSelection().collapse(a, ao);
      return 1;
    }
    if (q.op === 'setsel') { tvSetSel(t, q.start, q.len); return 1; }
    // Where a caret goes at a point of the editor (its own coordinates): the byte offset, -1 if not in it
    if (q.op === 'indexAt') {
      const er = t.el.getBoundingClientRect(), cx = er.left + q.x, cy = er.top + q.y;
      let n = null, o = 0;
      if (document.caretPositionFromPoint) { const cp = document.caretPositionFromPoint(cx, cy); if (cp) { n = cp.offsetNode; o = cp.offset; } }
      else if (document.caretRangeFromPoint) { const cr = document.caretRangeFromPoint(cx, cy); if (cr) { n = cr.startContainer; o = cr.startOffset; } }
      if (!n || !t.el.contains(n)) return -1;
      return u8of(tvText(tvWalk(t.el)), tvIndexOf(t.el, n, o));
    }
    // Where a caret at byte q.at is drawn, in the editor's coordinates: x, y, height
    if (q.op === 'caretRect') {
      const text = tvText(tvWalk(t.el)), [n, o] = tvPosOf(t.el, u16of(text, q.at));
      const r = document.createRange();
      r.setStart(n, o); r.collapse(true);
      let rc = r.getClientRects()[0] || r.getBoundingClientRect();
      if (!rc || (rc.height === 0 && rc.width === 0)) { // an empty line: the line's element
        const e = n.nodeType === 1 ? n : n.parentElement;
        if (e) rc = e.getBoundingClientRect();
      }
      const er = t.el.getBoundingClientRect(), w = new Int32Array(q.sab);
      w[0] = Math.round(rc.left - er.left); w[1] = Math.round(rc.top - er.top); w[2] = Math.round(rc.height || 16);
      return 1;
    }
    if (q.op === 'findmarks') { try { tvSetFind(t, q.ranges || [], q.current); return 1; } catch (e) { console.log('uxfind: ' + e); return -2; } }
    if (q.op === 'spellmarks') { t.spell = q.ranges || []; try { tvSetSpell(t, t.spell); return 1; } catch (e) { return -2; } }
    // For a test: a find's mark at byte q.at -- 2 the current match, 1 another, 0 none
    if (q.op === 'testFindMark') {
      try {
        const text = tvText(tvWalk(t.el)), u = u16of(text, q.at);
        const [n, o] = tvPosOf(t.el, u);
        const hit = (r) => r.comparePoint(n, o) === 0 && !(r.endContainer === n && r.endOffset === o);
        for (let i = 0; i < (t.find || []).length; i++) if (hit(t.find[i])) return i === t.findCur ? 2 : 1;
        return 0;
      } catch (e) { console.log('uxfind: ' + e); return -2; }
    }
    if (q.op === 'typing') { t.typing = { f: q.flags, c: q.colour, z: q.size }; return 1; }
    if (q.op === 'focus') { t.el.focus(); tvPaint(t, null); tvSetSel(t, t.lastSel[0], t.lastSel[1]); return 1; }
    if (q.op === 'hasFocus') return document.activeElement === t.el ? 1 : 0;
    // For tests: text typed at the selection as the user types it, and how byte q.b shows -- its size,
    // 1 if bold, the highlight (0x01RRGGBB, 0 none), its paragraph's left margin and alignment
    // (UX_ALIGN_*) into q.sab's ints, its font family (the first named) as UTF-8 into q.fam.
    if (q.op === 'testType') {
      const s = tvSel(t);
      t.el.focus();
      tvSetSel(t, s[0], s[1]);
      document.execCommand('insertText', false, q.text);
      return 1;
    }
    if (q.op === 'testLook') {
      let at = 0, hit = null;
      for (const p of tvWalk(t.el)) {
        for (const x of p.nodes) {
          const n = u8len(x.text);
          if (!hit && q.b >= at && q.b < at + n) hit = { node: x.node, block: p.block };
          at += n;
        }
        at += 1; // the newline
      }
      if (!hit) return 0;
      const e = hit.node.nodeType === 3 ? hit.node.parentElement : hit.node;
      const cs = getComputedStyle(e), w = new Int32Array(q.sab);
      w[0] = Math.round(parseFloat(cs.fontSize));
      w[1] = (parseInt(cs.fontWeight, 10) || 400) >= 600 ? 1 : 0;
      const m = /rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?\)/.exec(cs.backgroundColor);
      w[2] = m && (m[4] === undefined || +m[4] > 0) ? 0x1000000 | (+m[1] << 16) | (+m[2] << 8) | +m[3] : 0;
      const bs = getComputedStyle(hit.block || t.el);
      w[3] = Math.round(parseFloat(bs.marginLeft) || 0);
      const ta = bs.textAlign;
      w[4] = ta === 'right' || ta === 'end' ? 1 : ta === 'center' ? 2 : ta === 'justify' ? 3 : 0;
      const fam = e.style.fontFamily ? cs.fontFamily.split(',')[0].trim().replace(/^["']|["']$/g, '') : '';
      new Uint8Array(q.fam).set(enc.encode(fam).slice(0, q.fam.byteLength - 1));
      return 1;
    }
    if (q.op === 'remove') { t.el.remove(); if (t.sheet) t.sheet.remove(); tvs.delete(q.id); return 1; }
    // Sensitive text: no spellcheck, correction, capitals, completion or writing suggestions.
    if (q.op === 'sensitive') { uxQuiet(t.el, !!q.on); return 1; }
    // Read-only: not contenteditable, its text still selects; the app's own changes still go in (they
    // write the DOM).  Its text's height: the content's box (a range over it) and the padding, which a
    // fixed-size editor's scrollHeight would not give when the text is shorter than the box.
    if (q.op === 'framed') { // the rigs': 1 with a border or a scroller of its own, 0 with neither
      const cs = getComputedStyle(t.el);
      return (parseFloat(cs.borderTopWidth) > 0 || cs.overflowY === 'auto' || cs.overflowY === 'scroll') ? 1 : 0;
    }
    if (q.op === 'embedded') {
      // part of a document: no border, no scroller, no background of its own; sized to its text
      t.el.style.border = q.on ? 'none' : '1px solid #b9b9b9';
      t.el.style.overflow = q.on ? 'hidden' : 'auto';
      t.el.style.background = q.on ? 'transparent' : '#fff';
      t.el.dataset.embedded = q.on ? '1' : '';
      return 1;
    }
    // Misspellings marked as the user types (bit 0): the browser's own checker on the editor; it never
    // changes a word by itself.  Browsers check no grammar.  spellState reads it back.
    if (q.op === 'spelling') { t.el.dataset.spell = (q.flags & 1) ? '1' : ''; uxSpellApply(t.el); return 1; }
    if (q.op === 'spellState') return t.el.spellcheck ? 1 : 0;
    if (q.op === 'editable') { t.el.contentEditable = q.on ? 'true' : 'false'; t.el.style.userSelect = 'text'; return 1; }
    if (q.op === 'placeholder') {
      phCss();
      if (q.text) t.el.dataset.placeholder = q.text; else delete t.el.dataset.placeholder;
      phSync(t.el);
      return 1;
    }
    if (q.op === 'edges') { t.edges = !!q.on; return 1; }
    if (q.op === 'tabs') { t.tabs = q.on; return 1; } // UXTextView.acceptsTab: 1 typed, 0 the toolkit's, 2 the browser's
    if (q.op === 'height') {
      // at the width asked for (the view's, which its frame message may not have brought yet): the
      // editor takes it while it is measured, and its own back
      const st = t.el.style, was = st.width;
      if (q.w > 0) st.width = q.w + 'px'; // border-box, as the frame sets it
      const r = document.createRange();
      r.selectNodeContents(t.el);
      const cs = getComputedStyle(t.el);
      const box = r.getBoundingClientRect();
      const line = parseFloat(cs.lineHeight) || parseFloat(cs.fontSize) * 1.2 || 16;
      const h = Math.ceil(Math.max(box.height, line) + parseFloat(cs.paddingTop) + parseFloat(cs.paddingBottom));
      if (q.w > 0) st.width = was;
      return h;
    }
    if (q.op === 'look') {
      // colours are 0x01RRGGBB, 0 for the page's own; text with no colour or size of its own
      // inherits these from the editor, so reading the spans back is not affected
      const css = (c) => '#' + (c & 0xffffff).toString(16).padStart(6, '0');
      const st = t.el.style;
      st.background = q.bg ? css(q.bg) : '#fff';
      st.color = q.ink ? css(q.ink) : '#1c1b1f';
      st.caretColor = q.caret ? css(q.caret) : (q.ink ? css(q.ink) : 'auto');
      st.fontSize = (q.size > 0 ? q.size : 13) + 'px';
      st.fontFamily = q.mono ? 'ui-monospace, Menlo, Consolas, monospace' : 'system-ui, sans-serif';
      if (!t.sheet) { t.sheet = document.createElement('style'); document.head.appendChild(t.sheet); }
      t.el.dataset.tv = q.id;
      t.sheet.textContent = q.sel ? `.ux-textview[data-tv="${q.id}"] ::selection, .ux-textview[data-tv="${q.id}"]::selection { background: ${css(q.sel)}; }` : '';
      return 1;
    }
    return 0;
  };
  globalThis.uxTextViews = tvs; // for a test to reach the editors

  // The worker's settings snapshot, for xccConfig.workerData: every stored setting, by key.
  const settingsSnapshot = () => {
    const out = {};
    try {
      for (let i = 0; i < localStorage.length; i++) {
        const k = localStorage.key(i);
        if (k && k.startsWith('uxkit:')) out[k.slice(6)] = localStorage.getItem(k);
      }
    } catch (e) {}
    return out;
  };
  // THE APPEARANCE (UXApplication.isDarkAppearance): prefers-color-scheme.  A worker has no matchMedia,
  // so it starts from the page's answer (workerData.uxDark); every change is ring type 29 (a = 1 dark).
  const darkQuery = globalThis.matchMedia ? globalThis.matchMedia('(prefers-color-scheme: dark)') : null;
  if (darkQuery && darkQuery.addEventListener)
    darkQuery.addEventListener('change', (e) => ring(29, e.matches ? 1 : 0));
  // REDUCE MOTION (UXAccessibility.prefersReducedMotion): prefers-reduced-motion, the same way; every
  // change is ring type 41 (a = 1 reduced), and a worker starts from workerData.uxMotion.
  const motionQuery = globalThis.matchMedia ? globalThis.matchMedia('(prefers-reduced-motion: reduce)') : null;
  if (motionQuery && motionQuery.addEventListener)
    motionQuery.addEventListener('change', (e) => ring(41, e.matches ? 1 : 0));
  if (globalThis.xccConfig && globalThis.xccConfig.runLoop === 'worker')
    globalThis.xccConfig.workerData = Object.assign({}, globalThis.xccConfig.workerData, { uxSettings: settingsSnapshot(),
                                                                                           uxDark: darkQuery && darkQuery.matches ? 1 : 0,
                                                                                           uxMotion: motionQuery && motionQuery.matches ? 1 : 0 });

  // THE HTML VIEW (UXHTMLView): an <iframe sandbox="allow-same-origin"> over the view's rect.  With
  // no allow-scripts nothing runs in it -- the page's script, its event handlers, and (in Chrome)
  // not even listeners this script adds -- and with no allow-forms, allow-popups or
  // allow-top-navigation it cannot submit, open or navigate the app; allow-same-origin only lets THIS
  // script read and change its document.  The page comes from the worker with its cid: parts, which
  // go in as data: addresses (a browser has no cid:).  Before it is shown, the page is parsed inert
  // (DOMParser runs nothing and loads nothing) to take out what could leave on its own -- a meta
  // refresh and the page's own <base>, replaced by about:srcdoc -- and each link out of the page
  // becomes a place in it, #ux-link-N, so a
  // click only moves the frame's fragment.  The frame's fragment is watched from here: a new
  // #ux-link-N is the user activating link N, and ring type 24 (id) tells the worker, which asks for
  // the address ('link').  The link's own place then moves on (#ux-link-N-k), so a second click on it
  // is a change too.  A link to a place in the page (#name) is left alone and scrolls.  The page's own
  // Content-Security-Policy (default-src 'none') blocks every other load.
  const htmls = new Map(); // id -> { el, links, link, hash, clicks, watch }
  const htmlB64 = (bytes) => {
    let s = '';
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(s);
  };
  const htmlClean = (h, src, parts) => {
    for (const p of parts)
      src = src.split(p.url).join('data:' + (p.mime || 'application/octet-stream') + ';base64,' + htmlB64(p.bytes));
    const doc = new DOMParser().parseFromString(src, 'text/html');
    for (const m of doc.querySelectorAll('meta[http-equiv]'))
      if (m.getAttribute('http-equiv').toLowerCase() === 'refresh') m.remove();
    for (const b of doc.querySelectorAll('base')) b.remove();
    // A srcdoc page resolves relative addresses against the APP's page, so a bare #name would load the
    // app's page into the frame.  Its own base, first in the head (ahead of the policy's base-uri
    // 'none'), keeps every #name a place in this document.
    const base = doc.createElement('base');
    base.setAttribute('href', 'about:srcdoc');
    doc.head.insertBefore(base, doc.head.firstChild);
    // Links in every form a click follows: <a> and <area> in HTML and SVG (href, or SVG's older
    // xlink:href) and any MathML element with an href.
    h.links = [];
    const XLINK = 'http://www.w3.org/1999/xlink', MATHML = 'http://www.w3.org/1998/Math/MathML';
    for (const a of doc.querySelectorAll('a, area, [href]')) {
      if (a.localName !== 'a' && a.localName !== 'area' && a.namespaceURI !== MATHML) continue;
      const href = a.getAttribute('href') ?? a.getAttributeNS(XLINK, 'href');
      if (href === null || href.startsWith('#')) continue;
      a.removeAttributeNS(XLINK, 'href');
      a.setAttribute('href', '#ux-link-' + h.links.length);
      a.removeAttribute('target');
      h.links.push(href);
    }
    return '<!DOCTYPE html>' + doc.documentElement.outerHTML;
  };
  const htmlWatch = (id, h) => {
    let hash = '';
    try { hash = h.el.contentWindow.location.hash; } catch (e) { return; }
    if (hash === h.hash) return;
    h.hash = hash;
    const m = /^#ux-link-(\d+)(?:-\d+)?$/.exec(hash);
    if (!m || !(+m[1] < h.links.length)) return;
    const n = +m[1];
    h.link = h.links[n];
    h.clicks++;
    const a = h.el.contentDocument && h.el.contentDocument.querySelector('[href="' + hash + '"]');
    if (a) a.setAttribute('href', '#ux-link-' + n + '-' + h.clicks);
    if (globalThis.xccPushEvent) globalThis.xccPushEvent(24, id, 0);
  };
  const htmlMake = (q) => {
    if (htmls.has(q.id)) return;
    const el = document.createElement('iframe');
    el.className = 'ux-htmlview';
    // a print job's frame may also open the print dialog (no script runs in it: the message cannot)
    el.setAttribute('sandbox', q.print ? 'allow-same-origin allow-modals' : 'allow-same-origin');
    el.setAttribute('referrerpolicy', 'no-referrer');
    el.style.cssText = 'position:absolute; z-index:800; box-sizing:border-box; margin:0; border:1px solid #b9b9b9; background:#fff;';
    const h = { el, links: [], link: '', hash: '', clicks: 0, watch: 0 };
    htmls.set(q.id, h);
    h.watch = setInterval(() => htmlWatch(q.id, h), 100);
    document.body.appendChild(el);
  };
  const htmlView = (q) => {
    if (q.op === 'make') { htmlMake(q); }
    const h = htmls.get(q.id);
    if (!h) return -1;
    if (q.op === 'make' || q.op === 'frame') {
      const st = h.el.style;
      st.left = q.x + 'px'; st.top = q.y + 'px'; st.width = q.w + 'px'; st.height = q.h + 'px';
      st.display = q.hidden ? 'none' : 'block';
      return 1;
    }
    if (q.op === 'load') { h.el.srcdoc = htmlClean(h, dec.decode(q.html), q.parts || []); h.hash = ''; return 1; }
    if (q.op === 'link') {
      const b = enc.encode(h.link).slice(0, q.cap);
      new Uint8Array(q.sab).set(b);
      return b.length;
    }
    if (q.op === 'remove') { clearInterval(h.watch); h.el.remove(); htmls.delete(q.id); return 1; }
    // PRINTING (UXPrint): once the frame has its page, its own print dialog, titled; then the frame
    // goes and the job's end is pushed (ring type 28; the browser cannot tell printed from cancelled).
    if (q.op === 'print') {
      const go = () => {
        let res = 1;
        try {
          const cw = h.el.contentWindow;
          if (q.title) cw.document.title = q.title;
          cw.focus();
          cw.print();
        } catch (e) { res = -1; }
        clearInterval(h.watch);
        h.el.remove();
        htmls.delete(q.id);
        if (globalThis.xccPushEvent) globalThis.xccPushEvent(28, q.id, res);
      };
      const d = h.el.contentDocument;
      if (d && d.readyState === 'complete' && d.body && d.body.childNodes.length) setTimeout(go, 0);
      else h.el.addEventListener('load', () => setTimeout(go, 0), { once: true });
      return 1;
    }
    return -1;
  };
  // ACCESSIBILITY: what the canvas shows, for a screen reader.  Over the canvas, a layer that takes no
  // pointer input and shows nothing, with an element per readable item at its place (its ARIA role,
  // label, description and role description); and a live region, read out whenever words are put in it.
  const accLayers = new Map();   // window -> its layer
  let accLive = null;
  const accCanvas = () => document.getElementById('ux-canvas') || document.querySelector('canvas');
  // TOOLTIPS: each window's regions (canvas coordinates once its origin is added); over the canvas the
  // words of the region under the pointer become the canvas's title, which the browser shows as its own
  // tooltip after its usual delay, and moving off every region clears it.
  const tipSets = new Map(); // window -> { ox, oy, tips }
  const tips = (a) => {
    if (a.tips && a.tips.length) tipSets.set(a.win, a); else tipSets.delete(a.win);
  };
  const tipAt = (x, y) => {
    let found = '';
    for (const s of tipSets.values())
      for (const t of s.tips)
        if (x >= s.ox + t.x && x < s.ox + t.x + t.w && y >= s.oy + t.y && y < s.oy + t.y + t.h) found = t.t;
    return found;
  };
  globalThis.addEventListener('mousemove', (e) => {
    const cv = accCanvas();
    if (!cv || e.target !== cv) return;
    const r = cv.getBoundingClientRect();
    const t = tipAt(Math.round(e.clientX - r.left), Math.round(e.clientY - r.top));
    if (cv.title !== t) cv.title = t;
  }, { capture: true });
  const acc = (a) => {
    const cv = accCanvas();
    if (!cv) return;
    let layer = accLayers.get(a.win);
    if (!layer) {
      layer = document.createElement('div');
      layer.className = 'ux-a11y';
      layer.style.cssText = 'position:absolute;pointer-events:none;opacity:0;overflow:hidden;';
      document.body.appendChild(layer);
      accLayers.set(a.win, layer);
    }
    const r = cv.getBoundingClientRect();
    layer.style.left = (r.left + window.scrollX + a.ox) + 'px';
    layer.style.top = (r.top + window.scrollY + a.oy) + 'px';
    layer.style.width = (r.width - a.ox) + 'px';
    layer.style.height = (r.height - a.oy) + 'px';
    layer.textContent = '';
    for (const it of a.items) {
      const el = document.createElement('div');
      el.style.cssText = `position:absolute;left:${it.x}px;top:${it.y}px;width:${it.w}px;height:${it.h}px;`;
      if (it.role && it.role !== 'text') el.setAttribute('role', it.role);
      if (it.role === 'heading') el.setAttribute('aria-level', '2');
      if (it.label) { el.setAttribute('aria-label', it.label); el.textContent = it.label; }
      if (it.value) el.setAttribute('aria-valuetext', it.value);
      if (it.desc) el.setAttribute('aria-description', it.desc);
      if (it.roledesc) el.setAttribute('aria-roledescription', it.roledesc);
      layer.appendChild(el);
    }
  };
  const announce = (t) => {
    if (!accLive) {
      accLive = document.createElement('div');
      accLive.setAttribute('aria-live', 'assertive');
      accLive.setAttribute('role', 'status');
      accLive.style.cssText = 'position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap;';
      document.body.appendChild(accLive);
    }
    accLive.textContent = '';                       // the same words twice are read twice
    setTimeout(() => { accLive.textContent = t; }, 30);
  };
  // THE CAMERA (UXCamera): getUserMedia into a <video> the page never shows (UXQRScanner draws the
  // frames itself), sampled about ten times a second into a canvas at most 640 px a side.  Ring type 27
  // tells the worker: 1 a frame is ready (the next only after it took that one), 2 the user or a policy
  // refused, 3 no camera.  The worker pulls a frame ('frame'): its size, then RGBA, into its buffer.
  let cam = null;
  const camRing = (a) => { if (globalThis.xccPushEvent) globalThis.xccPushEvent(27, a); };
  const camSample = () => {
    const c = cam;
    if (!c || c.pending || c.video.readyState < 2 || !c.video.videoWidth) return;
    const vw = c.video.videoWidth, vh = c.video.videoHeight, k = Math.min(1, 640 / Math.max(vw, vh));
    const w = Math.max(1, Math.round(vw * k)), h = Math.max(1, Math.round(vh * k));
    if (c.canvas.width !== w || c.canvas.height !== h) { c.canvas.width = w; c.canvas.height = h; }
    const g = c.canvas.getContext('2d', { willReadFrequently: true });
    g.drawImage(c.video, 0, 0, w, h);
    c.img = g.getImageData(0, 0, w, h);
    c.pending = true;
    c.samples = (c.samples || 0) + 1;
    camRing(1);
  };
  const camStop = () => {
    if (!cam) return;
    clearInterval(cam.timer);
    if (cam.stream) for (const t of cam.stream.getTracks()) t.stop();
    cam.video.srcObject = null;
    cam = null;
  };
  const camera = (q) => {
    if (q.op === 'open') {
      camStop();
      const md = typeof navigator !== 'undefined' && navigator.mediaDevices;
      if (!md || !md.getUserMedia) { camRing(3); return 0; }
      const video = document.createElement('video');
      video.muted = true; video.playsInline = true; video.setAttribute('playsinline', '');
      const c = { video, canvas: document.createElement('canvas'), stream: null, timer: 0, pending: false, img: null };
      cam = c;
      md.getUserMedia({ audio: false, video: { facingMode: q.facing ? 'user' : 'environment', width: { ideal: 640 }, height: { ideal: 480 } } })
        .then((stream) => {
          if (cam !== c) { for (const t of stream.getTracks()) t.stop(); return; } // closed meanwhile
          c.stream = stream;
          video.srcObject = stream;
          video.play().catch(() => {});
          c.timer = setInterval(camSample, 100);
        })
        .catch((e) => {
          if (cam !== c) return;
          cam = null;
          camRing(e && (e.name === 'NotAllowedError' || e.name === 'SecurityError') ? 2 : 3);
        });
      return 1;
    }
    if (q.op === 'frame') {
      if (!cam || !cam.img) return 0;
      const img = cam.img, n = img.width * img.height * 4;
      cam.pending = false;
      cam.img = null;
      if (n > q.cap) return 0;
      new Int32Array(q.sab, 0, 2).set([img.width, img.height]);
      new Uint8Array(q.sab, 8, n).set(img.data);
      return n;
    }
    if (q.op === 'close') { camStop(); return 1; }
    if (q.op === 'info') return cam ? { stream: !!cam.stream, ready: cam.video.readyState, vw: cam.video.videoWidth, vh: cam.video.videoHeight, pending: cam.pending, samples: cam.samples || 0 } : null;
    return -1;
  };
  // A CLIPBOARD OF THE APP'S OWN (UXPasteboard.setGeneral with a private board): while it is on, the
  // page's text inputs and text views cut, copy and paste through clipText here, never the browser's
  // clipboard.  A copy or a cut goes to the worker as UTF-8 through the ring (type 43: the length, then
  // type 44: an offset and twenty bytes, four to an int, as a field's text goes); the worker's own writes
  // come here (uxClipText).  A password is never copied, and an input that is read-only or a view that
  // is not editable is not changed.
  let clipOn = false, clipText = null;
  const clipWriteItems = (it) => {
    // one copy offering each kind, where the browser takes ClipboardItem; else the text alone
    try {
      if (globalThis.navigator && navigator.clipboard && navigator.clipboard.write && globalThis.ClipboardItem) {
        const parts = {};
        if (it.text !== undefined) parts['text/plain'] = new Blob([it.text], { type: 'text/plain' });
        if (it.html !== undefined) parts['text/html'] = new Blob([it.html], { type: 'text/html' });
        if (it.png) parts['image/png'] = new Blob([it.png], { type: 'image/png' });
        navigator.clipboard.write([new ClipboardItem(parts)]).catch(() => {
          if (it.text !== undefined) navigator.clipboard.writeText(it.text).catch(() => {});
        });
        return 1;
      }
      if (it.text !== undefined && globalThis.navigator && navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(it.text).catch(() => {});
        return 1;
      }
    } catch (e) {}
    return 0;
  };
  const clipSent = [];
  globalThis.uxClipSent = clipSent; // what went to the worker, for a test to read
  const clipSend = (t) => {
    clipText = t;
    clipSent.push(t);
    if (!globalThis.xccPushEvent) return;
    const bytes = new TextEncoder().encode(t);
    globalThis.xccPushEvent(43, bytes.length);
    for (let off = 0; off < bytes.length; off += 20) {
      const w = [0, 0, 0, 0, 0];
      for (let k = 0; k < 20 && off + k < bytes.length; k++) w[k >> 2] |= bytes[off + k] << ((k & 3) * 8);
      globalThis.xccPushEvent(44, off, w[0], w[1], w[2], w[3], w[4]);
    }
  };
  const clipEvent = (e) => {
    if (!clipOn) return;
    const t = e.target && e.target.nodeType === 1 ? e.target : (e.target ? e.target.parentElement : null);
    const input = t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA') ? t : null;
    const editable = input ? !input.readOnly && !input.disabled : !!(t && t.isContentEditable);
    e.preventDefault();
    e.stopPropagation();
    if (e.type === 'paste') {
      if (editable && clipText !== null) document.execCommand('insertText', false, clipText);
      return;
    }
    if (input && input.type === 'password') return;
    const s = input ? input.value.slice(input.selectionStart, input.selectionEnd) : String(document.getSelection() || '');
    if (!s) return;
    clipSend(s);
    if (e.type === 'cut' && editable) document.execCommand('delete');
  };
  document.addEventListener('copy', clipEvent, true);
  document.addEventListener('cut', clipEvent, true);
  document.addEventListener('paste', clipEvent, true);
  // For a test (ux_web_test_clip): the user's copy (op 0), cut (1) or paste (2) at the focused input or
  // text view, as a ClipboardEvent; what the browser itself does with one nothing took is played against
  // testSysClip, a stand-in for the browser's clipboard (which a page reads only asynchronously, and with
  // leave).  Op 3 sets it, 4 reads it into the request's buffer (-1: empty).  Ops 5 and 6 read the last
  // copy of several kinds the worker sent (uxClipItems): its text and HTML, its picture's length.
  let testSysClip = null;
  let testSysItems = null; // the last copy of several kinds the worker sent (ops 5 and 6 read it)
  const clipTest = (q) => {
    if (q.op === 3) { testSysClip = q.text; return 1; }
    if (q.op === 5 || q.op === 6) {
      // the last copy of several kinds: its text (5, then HTML after a NUL) or its picture's length (6)
      if (!testSysItems) return -1;
      if (q.op === 6) return testSysItems.png ? testSysItems.png.length : -1;
      const enc = new TextEncoder().encode((testSysItems.text || '') + '\0' + (testSysItems.html || '')).slice(0, q.sab.byteLength);
      new Uint8Array(q.sab).set(enc);
      return enc.length;
    }
    if (q.op === 4) {
      if (testSysClip === null) return -1;
      const enc = new TextEncoder().encode(testSysClip).slice(0, q.sab.byteLength);
      new Uint8Array(q.sab).set(enc);
      return enc.length;
    }
    const type = q.op === 0 ? 'copy' : q.op === 1 ? 'cut' : 'paste';
    const el = document.activeElement || document.body;
    const init = { bubbles: true, cancelable: true };
    if (type === 'paste' && testSysClip !== null) {
      init.clipboardData = new DataTransfer();
      init.clipboardData.setData('text/plain', testSysClip);
    }
    const ev = new ClipboardEvent(type, init);
    el.dispatchEvent(ev);
    if (ev.defaultPrevented) return 1;
    const input = el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' ? el : null;
    if (type === 'paste') {
      if (testSysClip !== null) document.execCommand('insertText', false, testSysClip);
      return 1;
    }
    const s = input ? input.value.slice(input.selectionStart, input.selectionEnd) : String(document.getSelection() || '');
    if (s) {
      testSysClip = s;
      if (type === 'cut') document.execCommand('delete');
    }
    return 1;
  };
  const clipSetOn = (on) => { clipOn = !!on; clipText = null; };
  const clipSetText = (t) => { clipText = String(t); };
  globalThis.uxPage = { notify, camera, notifyAsk, menu: build, menuState: state, fullscreen, close, openTitle: show, onPick: null,
                        popup, closePopup, onPopupPick: null, alert, onAlert: null, download, openFile, openURL, pickColor,
                        textView, htmlView, acc, announce, tips, tipAt, clipOn: clipSetOn, clipText: clipSetText, clipTest };
  // The worker's posts (the loader forwards them here).
  const prev = globalThis.xccOnMessage;
  globalThis.xccOnMessage = (p) => {
    if (p && p.uxFrame !== undefined) frame(p.uxFrame);
    else if (p && p.uxTvFrame !== undefined) tvFrame(p.uxTvFrame);
    else if (p && p.uxField !== undefined) fieldShow(p.uxField);
    else if (p && p.uxFieldEnd !== undefined) fieldHide(p.uxFieldEnd);
    else if (p && p.uxFieldText !== undefined) fieldSetText(p.uxFieldText);
    else if (p && p.uxFieldPlace !== undefined) fieldSetPlace(p.uxFieldPlace);
    else if (p && p.uxDownload !== undefined) uxDownload(p.uxDownload);
    else if (p && p.uxTitle !== undefined) { document.title = p.uxTitle; }
    else if (p && p.uxAcc !== undefined) acc(p.uxAcc);
    else if (p && p.uxTips !== undefined) tips(p.uxTips);
    else if (p && p.uxAnnounce !== undefined) announce(p.uxAnnounce);
    else if (p && p.uxAppIcon !== undefined) {   // the worker's app icon, as the page's favicon
      const a = p.uxAppIcon, c = document.createElement('canvas');
      c.width = a.w; c.height = a.h;
      c.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(a.data), a.w, a.h), 0, 0);
      let link = document.querySelector('link[rel~="icon"]');
      if (!link) { link = document.createElement('link'); link.rel = 'icon'; document.head.appendChild(link); }
      link.type = 'image/png';
      link.href = c.toDataURL('image/png');
    }
    else if (p && p.uxClipOn !== undefined) clipSetOn(p.uxClipOn);   // the clipboard the app's own, or not
    else if (p && p.uxClipText !== undefined) clipSetText(p.uxClipText); // the app wrote its own clipboard
    else if (p && p.uxClipItems !== undefined) { testSysItems = p.uxClipItems; clipWriteItems(p.uxClipItems); } // a copy of several kinds
    else if (p && p.uxClip !== undefined) {      // the worker's copy: a worker has no clipboard, the page does
      try { if (navigator.clipboard) navigator.clipboard.writeText(String(p.uxClip)).catch(() => {}); } catch (e) {}
    }
    else if (p && p.uxSetting !== undefined) {   // the worker's settings, persisted here (no localStorage there)
      try {
        if (p.uxSetting.v === null) localStorage.removeItem('uxkit:' + p.uxSetting.k);
        else localStorage.setItem('uxkit:' + p.uxSetting.k, p.uxSetting.v);
      } catch (e) {}
    }
    else if (p && p.uxAlert !== undefined) alert(p.uxAlert);
    else if (p && p.uxOpen !== undefined) openFile(p.uxOpen);
    else if (p && p.uxColor !== undefined) pickColor(p.uxColor);
    else if (p && p.uxNotifyAsk !== undefined) notifyAsk();
    else if (p && p.uxCamera !== undefined) camera(p.uxCamera);
    else if (p && p.uxPopup !== undefined) popup(p.uxPopup);
    else if (p && p.uxMenu !== undefined) build(p.uxMenu);
    else if (p && p.uxMenuState) state(p.uxMenuState);
    else if (p && p.uxFullscreen !== undefined) fullscreen(p.uxFullscreen);
    else if (p && p.uxBundleCacheGet) bundleCacheGet(p.uxBundleCacheGet);
    else if (p && p.uxBundleCachePut) bundleCachePut(p.uxBundleCachePut);
    else if (p && p.uxBundleFetch) bundleFetchDo(p.uxBundleFetch);
    else if (p && p.uxSpellLoad) spellWordsGet(p.uxSpellLoad);
    else if (p && p.uxSpellSave) spellWordsPut(p.uxSpellSave);
    else if (prev) prev(p);
  };
})();
