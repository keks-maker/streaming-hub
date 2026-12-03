(function () {
  'use strict';
  var doc = document, root = doc.documentElement;
  if ('scrollRestoration' in history) history.scrollRestoration = 'manual';
  var reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
  var dark = window.matchMedia('(prefers-color-scheme: dark)');
  var EN = (root.lang || '').slice(0, 2) === 'en';
  var TX = EN ? {
    toLight: 'Switch to light theme', toDark: 'Switch to dark theme', show: 'Slideshow', shots: 'Screenshots: ',
    prev: 'Previous image', next: 'Next image', pause: 'Pause slideshow', play: 'Start slideshow',
    img: function (i, n) { return 'Image ' + i + ' of ' + n; }, epgLabel: 'Choose program guide view',
    views: [['raster', 'Grid'], ['liste', 'List'], ['jetzt-gleich', 'Now & Next'], ['kanalansicht', 'Channel view']],
    title: 'Streaming Hub – Features', titleTab: 'Streaming Hub – '
  } : {
    toLight: 'Zum hellen Design wechseln', toDark: 'Zum dunklen Design wechseln', show: 'Bildfolge', shots: 'Screenshots: ',
    prev: 'Vorheriges Bild', next: 'Nächstes Bild', pause: 'Diashow pausieren', play: 'Diashow starten',
    img: function (i, n) { return 'Bild ' + i + ' von ' + n; }, epgLabel: 'Ansicht des Programmführers wählen',
    views: [['raster', 'Raster'], ['liste', 'Liste'], ['jetzt-gleich', 'Jetzt & Gleich'], ['kanalansicht', 'Senderansicht']],
    title: 'Streaming Hub – Funktionen', titleTab: 'Streaming Hub – '
  };
  var TABS = ['start', 'livetv', 'radio', 'podcasts', 'mediatheken', 'streaming', 'mehr'];
  var panels = {}, tabLinks = {};
  doc.querySelectorAll('.panel').forEach(function (p) { panels[p.dataset.tab] = p; });
  doc.querySelectorAll('.tab').forEach(function (a) { tabLinks[a.dataset.tab] = a; });

  /* ---------- Hell/Dunkel ---------- */
  function theme() { return root.dataset.theme || (dark.matches ? 'dark' : 'light'); }
  function playClip(v) { var r = v.play(); if (r && r.catch) r.catch(function () {}); }
  function setClip(v, t) {
    var base = v.dataset.clip + '-' + t;
    if (v.getAttribute('poster') !== base + '.webp') v.setAttribute('poster', base + '.webp');
    var src = base + '.mp4';
    if (v.getAttribute('src') === src) return;
    var was = !v.paused, at = v.currentTime;
    v.setAttribute('src', src);
    if (!was) return;
    if (at > 0) v.addEventListener('loadedmetadata', function () { try { v.currentTime = at; } catch (e) {} }, { once: true });
    playClip(v);
  }
  function applyImages() {
    var t = theme();
    doc.querySelectorAll('video[data-clip]').forEach(function (v) { setClip(v, t); });
    doc.querySelectorAll('img[data-img]').forEach(function (img) {
      var want = img.dataset.img + '-' + t + '.' + img.dataset.ext;
      if (img.getAttribute('src') !== want) img.setAttribute('src', want);
    });
    var b = doc.getElementById('themebtn');
    if (b) {
      b.setAttribute('aria-label', t === 'dark' ? TX.toLight : TX.toDark);
      b.title = b.getAttribute('aria-label');
    }
  }
  function stripSources() { doc.querySelectorAll('picture source').forEach(function (s) { s.remove(); }); }
  var themeBtn = doc.getElementById('themebtn');
  themeBtn.hidden = false;
  themeBtn.addEventListener('click', function () {
    var n = theme() === 'dark' ? 'light' : 'dark';
    root.dataset.theme = n;
    try { localStorage.setItem('sh-theme', n); } catch (e) {}
    applyImages();
  });
  dark.addEventListener('change', applyImages);

  /* ---------- Diashow ---------- */
  var shows = [];
  function buildShow(panel) {
    var slot = panel.querySelector('[data-gallery-slot]');
    var figs = Array.prototype.slice.call(panel.querySelectorAll('.shots:not(.epg-switch) > figure'));
    if (!slot || !figs.length) return;
    var wrappers = [];
    figs.forEach(function (f) { if (wrappers.indexOf(f.parentNode) < 0) wrappers.push(f.parentNode); });
    var el = doc.createElement('div');
    el.className = 'slideshow';
    el.setAttribute('role', 'group');
    el.setAttribute('aria-roledescription', TX.show);
    el.setAttribute('aria-label', TX.shots + panel.dataset.label);
    var stage = doc.createElement('div'); stage.className = 'stage';
    var caps = [], clips = [];
    figs.forEach(function (f, i) {
      var cap = f.querySelector('figcaption');
      var media = f.querySelector('video[data-clip], img');
      var isClip = media.tagName === 'VIDEO';
      caps.push(cap ? cap.textContent : (media.alt || media.getAttribute('aria-label') || ''));
      if (cap) cap.remove();
      var slide = doc.createElement('figure'); slide.className = 'slide';
      if (!isClip) media.setAttribute('loading', 'lazy');
      slide.appendChild(media);
      stage.appendChild(slide);
      clips.push(isClip ? media : null);
    });
    wrappers.forEach(function (w) { w.remove(); });
    el.appendChild(stage);
    var slides = stage.children, n = slides.length;
    var ctl = doc.createElement('div'); ctl.className = 'show-ctl';
    var caption = doc.createElement('p'); caption.className = 'show-caption';
    var prev, next, pause, dots = [];
    function btn(cls, label, svg) {
      var b = doc.createElement('button'); b.type = 'button'; b.className = cls; b.setAttribute('aria-label', label); b.title = label; b.innerHTML = svg; return b;
    }
    var S = function (p) { return '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false">' + p + '</svg>'; };
    var hasClip = clips.some(Boolean);
    if (n > 1 || hasClip) {
      pause = btn('show-btn pausebtn', TX.pause, '<span class="i-pause">' + S('<rect x="14" y="3" width="5" height="18" rx="1"/><rect x="5" y="3" width="5" height="18" rx="1"/>') + '</span><span class="i-play">' + S('<path d="M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z"/>') + '</span>');
      ctl.appendChild(pause);
    }
    if (n > 1) {
      prev = btn('show-btn', TX.prev, S('<path d="m15 18-6-6 6-6"/>'));
      next = btn('show-btn', TX.next, S('<path d="m9 18 6-6-6-6"/>'));
      ctl.insertBefore(prev, pause); ctl.appendChild(next);
      var d = doc.createElement('div'); d.className = 'dots';
      for (var i = 0; i < n; i++) {
        (function (i) {
          var b = doc.createElement('button'); b.type = 'button'; b.className = 'dot';
          b.setAttribute('aria-label', TX.img(i + 1, n));
          b.addEventListener('click', function () { go(i); });
          dots.push(b); d.appendChild(b);
        })(i);
      }
      ctl.appendChild(d);
    }
    ctl.appendChild(caption);
    el.appendChild(ctl);
    slot.appendChild(el);

    var idx = 0, userPaused = reduced.matches, hover = false, focusIn = false, inView = false, timer = null;
    function isActive() { return panel.classList.contains('is-active') && inView && !doc.hidden; }
    function sync() {
      clearTimeout(timer); timer = null;
      var run = n > 1 && !userPaused && !hover && !focusIn && isActive();
      var cur = clips[idx], playClipNow = !userPaused && isActive();
      if (run && !(cur && !cur.dataset.failed)) timer = setTimeout(function () { go(idx + 1); }, 5000);
      clips.forEach(function (v, k) {
        if (!v) return;
        if (k === idx && playClipNow && !v.dataset.failed) { if (v.paused && !v.ended) playClip(v); }
        else if (!v.paused) v.pause();
      });
      el.dataset.playing = run ? 'true' : 'false';
      el.dataset.paused = userPaused ? 'true' : 'false';
      if (pause) { var l = userPaused ? TX.play : TX.pause; pause.setAttribute('aria-label', l); pause.title = l; }
      caption.setAttribute('aria-live', userPaused || hover || focusIn ? 'polite' : 'off');
    }
    function go(i) {
      var moved = (i + n) % n !== idx;
      idx = (i + n) % n;
      if (moved && clips[idx]) { try { clips[idx].currentTime = 0; } catch (e) {} }
      for (var k = 0; k < n; k++) {
        var on = k === idx;
        slides[k].classList.toggle('is-on', on);
        slides[k].setAttribute('aria-hidden', on ? 'false' : 'true');
        if (dots[k]) { if (on) dots[k].setAttribute('aria-current', 'true'); else dots[k].removeAttribute('aria-current'); }
      }
      caption.textContent = caps[idx];
      el.dataset.index = String(idx);
      sync();
    }
    if (pause) pause.addEventListener('click', function () { userPaused = !userPaused; sync(); });
    if (n > 1) {
      prev.addEventListener('click', function () { go(idx - 1); });
      next.addEventListener('click', function () { go(idx + 1); });
      el.addEventListener('keydown', function (e) {
        if (e.key === 'ArrowLeft') { go(idx - 1); } else if (e.key === 'ArrowRight') { go(idx + 1); }
      });
      el.addEventListener('mouseenter', function () { hover = true; sync(); });
      el.addEventListener('mouseleave', function () { hover = false; sync(); });
      el.addEventListener('focusin', function () { focusIn = true; sync(); });
      el.addEventListener('focusout', function () { focusIn = el.contains(doc.activeElement); sync(); });
    }
    clips.forEach(function (v, k) {
      if (!v) return;
      if (n > 1) v.loop = false;
      v.controls = false;
      v.addEventListener('ended', function () {
        if (n > 1 && !userPaused && !hover && !focusIn) { go(idx + 1); return; }
        v.currentTime = 0; sync();
      });
      v.addEventListener('error', function () { v.dataset.failed = '1'; sync(); });
    });
    if ('IntersectionObserver' in window) {
      new IntersectionObserver(function (es) { inView = es[es.length - 1].isIntersecting; sync(); }).observe(el);
    } else { inView = true; }
    go(0);
    shows.push({ sync: sync });
  }
  var rm = function () { shows.forEach(function (s) { s.sync(); }); };
  doc.addEventListener('visibilitychange', rm);
  doc.addEventListener('panelchange', rm);

  /* ---------- EPG-Umschalter ---------- */
  var sw = doc.querySelector('.epg-switch');
  if (sw) {
    var order = TX.views;
    var figs = sw.querySelectorAll('figure'), map = {};
    figs.forEach(function (f) { var m = /epg-([a-z-]+)-(?:dark|light)/.exec(f.querySelector('img').src); if (m) map[m[1]] = f; });
    var view = doc.createElement('div'); view.className = 'epg-view';
    var seg = doc.createElement('div'); seg.className = 'seg'; seg.setAttribute('role', 'group'); seg.setAttribute('aria-label', TX.epgLabel);
    var btns = {};
    function pick(k) {
      Object.keys(map).forEach(function (key) { map[key].hidden = key !== k; btns[key].setAttribute('aria-pressed', key === k ? 'true' : 'false'); });
      view.dataset.view = k;
    }
    order.forEach(function (o) {
      if (!map[o[0]]) return;
      var b = doc.createElement('button'); b.type = 'button'; b.textContent = o[1];
      b.addEventListener('click', function () { pick(o[0]); });
      btns[o[0]] = b; seg.appendChild(b); view.appendChild(map[o[0]]);
    });
    view.insertBefore(seg, view.firstChild);
    sw.replaceWith(view);
    pick('raster');
  }
  stripSources();
  applyImages();
  TABS.forEach(function (t) { buildShow(panels[t]); });

  /* ---------- Rand-Hinweis der Reiterleiste ---------- */
  var edge = doc.querySelector('.tabs-edge'), strip = doc.querySelector('.tabs');
  function edges() {
    edge.dataset.edgeStart = strip.scrollLeft > 1 ? '1' : '0';
    edge.dataset.edgeEnd = strip.scrollLeft + strip.clientWidth < strip.scrollWidth - 1 ? '1' : '0';
  }
  strip.addEventListener('scroll', edges, { passive: true });
  window.addEventListener('resize', edges);
  edges();

  /* ---------- Routing ---------- */
  var current = null;
  function show(tab) {
    if (current === tab) return;
    current = tab;
    TABS.forEach(function (t) {
      var on = t === tab;
      panels[t].classList.toggle('is-active', on);
      if (on) tabLinks[t].setAttribute('aria-current', 'page'); else tabLinks[t].removeAttribute('aria-current');
    });
    var a = tabLinks[tab], bar = a.parentNode;
    if (bar.scrollWidth > bar.clientWidth) bar.scrollTo({ left: a.offsetLeft - (bar.clientWidth - a.offsetWidth) / 2 });
    doc.title = tab === 'start' ? TX.title : TX.titleTab + panels[tab].dataset.label;
    doc.dispatchEvent(new Event('panelchange'));
    requestAnimationFrame(edges);
  }
  var langLinks = Array.prototype.slice.call(doc.querySelectorAll('a[hreflang]'));
  langLinks.forEach(function (a) { a.dataset.base = a.getAttribute('href'); });
  function syncLang() { langLinks.forEach(function (a) { a.setAttribute('href', a.dataset.base + location.hash); }); }
  function route() {
    syncLang();
    var id = '';
    try { id = decodeURIComponent(location.hash.slice(1)); } catch (e) {}
    if (!id || id === 'top') id = 'start';
    var el = doc.getElementById(id);
    if (TABS.indexOf(id) >= 0) { show(id); window.scrollTo({ top: 0, behavior: 'instant' }); return; }
    var p = el && el.closest('.panel');
    if (!p) { show('start'); window.scrollTo({ top: 0, behavior: 'instant' }); return; }
    show(p.dataset.tab);
    requestAnimationFrame(function () { el.scrollIntoView({ block: 'start' }); });
  }
  doc.addEventListener('click', function (e) {
    var a = e.target.closest && e.target.closest('a[href^="#"]');
    if (!a || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.button) return;
    e.preventDefault();
    var h = a.getAttribute('href');
    if (h !== location.hash) history.pushState(null, '', h);
    route();
  });
  window.addEventListener('popstate', route);
  window.addEventListener('hashchange', route);
  route();
  // Der Browser springt beim Laden zum gleichnamigen Abschnitt; Reiter-Hashes dann zurück nach oben.
  window.addEventListener('load', function () {
    var id = location.hash.slice(1);
    if (!id || TABS.indexOf(id) >= 0) window.scrollTo({ top: 0, behavior: 'instant' }); else route();
  });
})();
