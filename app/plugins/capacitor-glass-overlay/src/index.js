// GlassOverlay web side v2: report outermost container rects to the native
// glass layer. Only runs inside the Capacitor iOS app; web/Mac = CSS glass.
// Fixes vs v1: (1) page only goes transparent AFTER native confirms its
// layer is up (ok:true) — otherwise CSS glass stays, never black;
// (2) nested elements deduped (outermost only, no overlapping glass);
// (3) fixed elements (bottom nav / menu) sent in viewport coordinates and
// pinned natively, not shifted by scroll; (4) viewport width sent so
// native can scale CSS px -> UIKit pt; (5) re-collect after load/fonts/
// layout shifts so rects match final layout.
(function () {
  'use strict';
  var SELECTOR = '.card, .hero, .sheet, .panel, .tile, .task, .item, .bottomnav, #dashMenu';
  var timer = null, started = false, seq = 0;

  function plugin() {
    var cap = window.Capacitor;
    if (!cap || !cap.isNativePlatform || !cap.isNativePlatform()) return null;
    return (cap.Plugins && cap.Plugins.GlassOverlay) || null;
  }

  function collect() {
    var p = plugin(); if (!p) return;
    var els = Array.prototype.slice.call(document.querySelectorAll(SELECTOR));
    // Outermost only: drop any element nested inside another selected one.
    els = els.filter(function (el) {
      var a = el.parentElement;
      while (a) { if (a.matches && a.matches(SELECTOR)) return false; a = a.parentElement; }
      return true;
    });
    var vh = window.innerHeight, vw = window.innerWidth, margin = vh;
    var sx = window.scrollX, sy = window.scrollY;
    var items = [];
    els.forEach(function (el) {
      var cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden' || +cs.opacity === 0) return;
      var r = el.getBoundingClientRect();
      if (r.width < 8 || r.height < 8) return;
      var fixed = cs.position === 'fixed' || cs.position === 'sticky';
      if (!fixed && (r.bottom < -margin || r.top > vh + margin)) return;
      if (!el.dataset.glassId) el.dataset.glassId = 'g' + (++seq);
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
    p.setRects({ items: items, vw: vw, vh: vh }).catch(function () {});
  }

  function schedule() { clearTimeout(timer); timer = setTimeout(collect, 80); }

  function start() {
    if (started) return;
    var p = plugin(); if (!p) return; // web / Mac: CSS glass only
    started = true;
    var done = false;
    var guard = setTimeout(function () {
      if (!done) document.documentElement.classList.remove('native-glass');
    }, 2500);
    p.setEnabled({ enabled: true }).then(function (res) {
      done = true; clearTimeout(guard);
      if (res && res.ok) {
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
        var scrollEnd = null;
        window.addEventListener('scroll', function () {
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
