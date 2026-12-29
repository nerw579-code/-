// GlassOverlay web side: report element rects (document coordinates) to the
// native glass layer. Only runs inside the Capacitor iOS app; on web/Mac it is
// a no-op and the CSS glass stays as the fallback.
//
// Usage in a page:
//   <script>/* paste glass-overlay-web.js */</script>
//   GlassOverlayWeb.start({ selector: '.card, button, .chk, .bottomnav' });
(function () {
  'use strict';
  var SELECTOR = '.card, .hero, button, .chk, input[type=checkbox], .bottomnav, .sheet';
  var timer = null, started = false, seq = 0;

  function plugin() {
    var cap = window.Capacitor;
    if (!cap || !cap.isNativePlatform || !cap.isNativePlatform()) return null;
    return (cap.Plugins && cap.Plugins.GlassOverlay) || null;
  }

  function collect() {
    var p = plugin(); if (!p) return;
    var els = document.querySelectorAll(SELECTOR);
    var items = [], vh = window.innerHeight, margin = vh; // one screen above/below
    var sx = window.scrollX, sy = window.scrollY;
    els.forEach(function (el) {
      var r = el.getBoundingClientRect();
      if (r.width < 5 || r.height < 5) return;
      if (r.bottom < -margin || r.top > vh + margin) return; // near-viewport only
      if (!el.dataset.glassId) el.dataset.glassId = 'g' + (++seq);
      var radius = parseFloat(getComputedStyle(el).borderTopLeftRadius) || 16;
      items.push({
        id: el.dataset.glassId,
        x: r.left + sx, y: r.top + sy,
        w: r.width, h: r.height,
        r: Math.min(radius, r.height / 2)
      });
    });
    p.setRects({ items: items.slice(0, 80) }).catch(function () {});
  }

  function schedule() {
    clearTimeout(timer);
    timer = setTimeout(collect, 80); // debounce layout bursts
  }

  function start(opts) {
    if (started) return;
    var p = plugin(); if (!p) return; // web / Mac: CSS fallback only
    started = true;
    if (opts && opts.selector) SELECTOR = opts.selector;
    document.documentElement.classList.add('native-glass');
    p.setEnabled({ enabled: true }).then(collect).catch(function () {});
    // Layout changes only; scrolling is followed natively via KVO, no JS needed.
    new MutationObserver(schedule).observe(document.body, {
      childList: true, subtree: true, attributes: true,
      attributeFilter: ['class', 'style', 'hidden']
    });
    window.addEventListener('resize', schedule);
    window.addEventListener('orientationchange', schedule);
    // Re-collect after scroll settles so the near-viewport window refills.
    var scrollEnd = null;
    window.addEventListener('scroll', function () {
      clearTimeout(scrollEnd); scrollEnd = setTimeout(collect, 160);
    }, { passive: true });
  }

  window.GlassOverlayWeb = { start: start, refresh: collect };
})();
