// GlassOverlay web side v3: report outermost container rects to the native
// glass layer. Only runs inside the Capacitor iOS app; web/Mac = CSS glass.
// v2 fixes kept: page only goes transparent AFTER native confirms its layer
// is up (ok:true); nested elements deduped; fixed elements pinned in
// viewport coordinates; viewport width sent for CSS px -> pt scaling.
// v3 fixes: (1) sticky is NOT fixed (it scrolls until stuck, so it uses
// document coordinates); (2) duplicate glassIds (cloned nodes) reassigned;
// (3) setRects failure reverts to CSS glass, later success re-enables;
// (4) collect throttled DURING scroll, not only after it stops, so cards
// entering during a fling get glass; (5) transitionend/animationend +
// delayed re-collect so rects match post-animation layout (dashMenu .18s,
// card fade .34s); (6) retry start if the native bridge registers late.
(function () {
  'use strict';
  var SELECTOR = '.card, .hero, .sheet, .panel, .tile, .task, .item, .bottomnav, #dashMenu';
  var timer = null, timer2 = null, started = false, seq = 0, attempts = 0;
  var nativeOk = false, lastCollect = 0;

  function plugin() {
    var cap = window.Capacitor;
    if (!cap || !cap.isNativePlatform || !cap.isNativePlatform()) return null;
    return (cap.Plugins && cap.Plugins.GlassOverlay) || null;
  }
  function isNative() {
    var cap = window.Capacitor;
    return !!(cap && cap.isNativePlatform && cap.isNativePlatform());
  }

  function collect() {
    var p = plugin(); if (!p) return;
    lastCollect = Date.now();
    var els = Array.prototype.slice.call(document.querySelectorAll(SELECTOR));
    // Outermost only: drop any element nested inside another selected one.
    els = els.filter(function (el) {
      var a = el.parentElement;
      while (a) { if (a.matches && a.matches(SELECTOR)) return false; a = a.parentElement; }
      return true;
    });
    var vh = window.innerHeight, vw = window.innerWidth, margin = vh;
    var sx = window.scrollX, sy = window.scrollY;
    var items = [], seenIds = {};
    els.forEach(function (el) {
      var cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || +cs.opacity === 0) return;
      var r = el.getBoundingClientRect();
      if (r.width < 8 || r.height < 8) return;
      var fixed = cs.position === 'fixed'; // sticky scrolls: document coords
      if (!fixed && (r.bottom < -margin || r.top > vh + margin)) return;
      if (!el.dataset.glassId || seenIds[el.dataset.glassId]) el.dataset.glassId = 'g' + (++seq);
      seenIds[el.dataset.glassId] = true;
      var radius = parseFloat(cs.borderTopLeftRadius) || 16;
      items.push({
        id: el.dataset.glassId,
        x: fixed ? r.left : r.left + sx,
        y: fixed ? r.top : r.top + sy,
        w: r.width, h: r.height,
        r: Math.min(radius, r.height / 2),
        fixed: fixed,
        _d: fixed ? -1 : Math.abs(r.top + r.height / 2 - vh / 2)
      });
    });
    items.sort(function (a, b) { return a._d - b._d; });
    items = items.slice(0, 80);
    items.forEach(function (i) { delete i._d; });
    p.setRects({ items: items, vw: vw, vh: vh }).then(function (res) {
      if (res && res.ok === false) {
        // Native layer died: back to CSS glass on the pale background.
        document.documentElement.classList.remove('native-glass');
      } else if (nativeOk) {
        document.documentElement.classList.add('native-glass');
      }
    }).catch(function () {
      document.documentElement.classList.remove('native-glass');
    });
  }

  function schedule() {
    clearTimeout(timer); timer = setTimeout(collect, 80);
    // Second pass after transitions/animations settle (.18-.34s in pages).
    clearTimeout(timer2); timer2 = setTimeout(collect, 480);
  }

  function start() {
    if (started) return;
    var p = plugin();
    if (!p) {
      // Bridge may register the plugin after this script runs; retry a
      // few times on native only. Web/Mac: CSS glass, no retry loop.
      if (isNative() && attempts < 10) { attempts++; setTimeout(start, 500); }
      return;
    }
    started = true;
    var done = false;
    var guard = setTimeout(function () {
      if (!done) document.documentElement.classList.remove('native-glass');
    }, 2500);
    p.setEnabled({ enabled: true }).then(function (res) {
      done = true; clearTimeout(guard);
      if (res && res.ok) {
        nativeOk = true;
        document.documentElement.classList.add('native-glass');
        collect();
        // Rects must match final layout: re-collect as things settle.
        setTimeout(collect, 300); setTimeout(collect, 1000);
        window.addEventListener('load', schedule);
        if (document.fonts && document.fonts.ready) document.fonts.ready.then(schedule);
        new MutationObserver(schedule).observe(document.body, {
          childList: true, subtree: true, attributes: true,
          attributeFilter: ['class', 'style', 'hidden']
        });
        if (window.ResizeObserver) new ResizeObserver(schedule).observe(document.documentElement);
        window.addEventListener('resize', schedule);
        window.addEventListener('orientationchange', schedule);
        document.addEventListener('transitionend', schedule, true);
        document.addEventListener('animationend', schedule, true);
        var scrollEnd = null;
        window.addEventListener('scroll', function () {
          // Throttled collect during the scroll itself (fling-safe),
          // plus a final collect once it stops.
          if (Date.now() - lastCollect >= 200) collect();
          clearTimeout(scrollEnd); scrollEnd = setTimeout(collect, 160);
        }, { passive: true });
      }
      // res.ok false: native layer unavailable -> keep CSS glass + pale bg.
    }).catch(function () {
      done = true; clearTimeout(guard);
      document.documentElement.classList.remove('native-glass');
    });
  }

  window.GlassOverlayWeb = { start: start, refresh: collect };
})();

GlassOverlayWeb.start();
