// Lesezeit reader: paginates an EPUB chapter into pages, handles page turns,
// and highlights the sentence / word being read aloud.
(function () {
  'use strict';
  if (window.LZ) return;
  var XHTML = 'http://www.w3.org/1999/xhtml';
  var post = function (m) { try { window.webkit.messageHandlers.lz.postMessage(m); } catch (e) {} };

  var opts = null, W = 1, H = 1, page = 0, pages = 1, cols = 1;
  var styleEl = null, endMark = null, model = null, current = -1;
  var hasHL = !!(window.CSS && CSS.highlights && window.Highlight);

  function el(tag) { return document.createElementNS(XHTML, tag); }

  function ensureViewport() {
    var head = document.head || document.documentElement;
    var m = document.querySelector('meta[name="viewport"]');
    if (!m) { m = el('meta'); m.setAttribute('name', 'viewport'); head.insertBefore(m, head.firstChild); }
    m.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no');
  }

  function css(g) {
    var t = opts.theme;
    var font = opts.font ? 'font-family:' + opts.font + ' !important;' : '';
    return [
      ':root{color-scheme:' + (t.dark ? 'dark' : 'light') + ';}',
      'html{margin:0!important;padding:0!important;height:100%!important;overflow:hidden!important;background:' + t.bg + '!important;-webkit-text-size-adjust:100%!important;}',
      'body{margin:0!important;box-sizing:border-box!important;height:100vh!important;width:100vw!important;max-width:none!important;min-height:0!important;',
      'padding:' + g.vpad + 'px ' + g.hpad + 'px!important;column-count:' + cols + '!important;column-gap:' + g.gap + 'px!important;column-fill:auto!important;',
      'overflow:visible!important;background:transparent!important;color:' + t.fg + '!important;font-size:' + opts.fontSize + 'px!important;',
      'line-height:' + opts.lineHeight + '!important;' + font + (opts.justify ? 'text-align:justify!important;-webkit-hyphens:auto;hyphens:auto;' : '') +
      (opts.bold ? 'font-weight:600!important;' : '') + 'opacity:1!important;-webkit-font-smoothing:antialiased;}',
      'body *{color:inherit!important;background-color:transparent!important;text-shadow:none!important;max-width:100%;box-sizing:border-box;}',
      font ? 'body *:not(code):not(pre){' + font + '}' : '',
      'p,div,span,li,td,blockquote,a,em,i,b,strong,dd,dt{font-size:inherit!important;line-height:inherit!important;}',
      opts.justify ? 'p{text-align:justify!important;}' : '',
      opts.bold ? 'body *{font-weight:600!important;} b,strong,h1,h2,h3,h4,h5,h6{font-weight:800!important;}' : '',
      'h1,h2,h3,h4,h5,h6{line-height:1.25!important;break-after:avoid;}',
      'img,svg,video{max-width:100%!important;max-height:calc(100vh - ' + (2 * g.vpad) + 'px)!important;height:auto;object-fit:contain;break-inside:avoid;}',
      'pre{white-space:pre-wrap!important;} table{max-width:100%!important;}',
      'a{text-decoration:underline!important;text-decoration-color:rgba(127,127,127,.5)!important;}',
      '::highlight(lz-sentence){background-color:' + t.sentence + ';}',
      '::highlight(lz-word){background-color:' + t.word + ';color:' + t.wordFg + ';}',
      '::selection{background:rgba(0,122,255,.3);}',
      '#lz-end{display:inline-block!important;width:1px!important;height:1px!important;}'
    ].join('\n');
  }

  function shift() {
    var t = getComputedStyle(document.body).transform;
    if (!t || t === 'none') return 0;
    try { return new DOMMatrixReadOnly(t).m41; } catch (e) { return 0; }
  }
  function pageOfRect(r) { return Math.floor((r.left - shift() + 2) / W); }

  function layout() {
    W = window.innerWidth; H = window.innerHeight;
    cols = (opts.twoPage && W >= 900 && W > H * 1.15) ? 2 : 1;
    var colArea = W / cols;
    var hpad = Math.max(18, Math.round(colArea * opts.margin));
    var maxCol = opts.fontSize * 34;
    if (colArea - 2 * hpad > maxCol) hpad = Math.round((colArea - maxCol) / 2);
    var vpad = Math.max(22, Math.round(H * 0.05));
    styleEl.textContent = css({ hpad: hpad, gap: 2 * hpad, vpad: vpad });
    void document.body.offsetHeight;
    pages = Math.max(1, lastContentPage() + 1);
  }

  // Page of the last visible content (the end marker alone can spill onto an empty extra page).
  function lastContentPage() {
    var last = endMark.previousElementSibling, best = -1;
    if (last) {
      var r = document.createRange();
      r.selectNodeContents(last);
      var rs = r.getClientRects(), sh = shift();
      for (var i = 0; i < rs.length; i++) {
        if (rs[i].width > 0 && rs[i].height > 0) best = Math.max(best, Math.floor((rs[i].left - sh + 2) / W));
      }
      var lr = last.getBoundingClientRect();
      if (best < 0 && (lr.width > 0 || lr.height > 0)) best = Math.floor((lr.left - sh + 2) / W);
    }
    var endPage = pageOfRect(endMark.getBoundingClientRect());
    return best >= 0 ? Math.min(best, endPage) : endPage;
  }

  function go(p, animate, auto) {
    p = Math.max(0, Math.min(pages - 1, p));
    var b = document.body;
    b.style.transition = animate ? 'transform 0.34s cubic-bezier(.25,.8,.25,1)' : 'none';
    b.style.transform = 'translate3d(' + (-p * W) + 'px,0,0)';
    page = p;
    post({ type: 'page', page: page, pages: pages, auto: !!auto });
  }

  // ---- text model for reading aloud ----
  var BLOCK = /^(P|DIV|H[1-6]|LI|BLOCKQUOTE|TD|TH|DT|DD|PRE|SECTION|ARTICLE|FIGCAPTION|FIGURE|TR|HEADER|FOOTER|ASIDE|TABLE|UL|OL|BODY)$/;
  function blockOf(n) {
    var e = n.parentElement;
    while (e && !BLOCK.test(e.tagName.toUpperCase())) e = e.parentElement;
    return e;
  }

  function buildModel() {
    if (model) return model;
    var nodes = [], text = '', lastBlock = null;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode: function (n) {
        var p = n.parentElement;
        if (!p) return NodeFilter.FILTER_REJECT;
        var tag = p.tagName.toUpperCase();
        if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'RT' || tag === 'RP') return NodeFilter.FILTER_REJECT;
        return n.nodeValue.length ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
      }
    });
    var n;
    while ((n = walker.nextNode())) {
      var b = blockOf(n);
      if (b !== lastBlock && text.length) text += '\n';
      lastBlock = b;
      var start = text.length;
      text += n.nodeValue;
      nodes.push({ node: n, start: start, end: text.length });
    }
    var sentences = [];
    var seg = null;
    try { seg = new Intl.Segmenter(opts.lang || undefined, { granularity: 'sentence' }); } catch (e) {}
    var parts = [];
    if (seg) {
      var it = seg.segment(text)[Symbol.iterator](), s;
      while (!(s = it.next()).done) parts.push({ i: s.value.index, t: s.value.segment });
    } else {
      var re = /[^.!?\n]+[.!?]*["'”’)]*\s*|\n+/g, m;
      while ((m = re.exec(text))) parts.push({ i: m.index, t: m[0] });
    }
    parts.forEach(function (p) {
      var a = p.i, z = p.i + p.t.length;
      while (a < z && /\s/.test(text[a])) a++;
      while (z > a && /\s/.test(text[z - 1])) z--;
      if (z <= a) return;
      var str = text.slice(a, z);
      if (!/[\p{L}\p{N}]/u.test(str)) return;
      sentences.push({ start: a, end: z, text: str.replace(/\s/g, ' ') });
    });
    model = { nodes: nodes, sentences: sentences };
    return model;
  }

  function point(off, isEnd) {
    var nodes = model.nodes, lo = 0, hi = nodes.length - 1;
    while (lo < hi) {
      var mid = (lo + hi) >> 1;
      if (isEnd ? nodes[mid].end < off : nodes[mid].end <= off) lo = mid + 1; else hi = mid;
    }
    var n = nodes[lo];
    var o = Math.max(0, Math.min(n.end - n.start, off - n.start));
    return [n.node, o];
  }

  function rangeFor(a, z) {
    var r = document.createRange();
    var s = point(a, false), e = point(z, true);
    r.setStart(s[0], s[1]); r.setEnd(e[0], e[1]);
    return r;
  }

  function firstRect(r) {
    var rs = r.getClientRects();
    for (var i = 0; i < rs.length; i++) if (rs[i].width > 0 || rs[i].height > 0) return rs[i];
    return null;
  }

  function sentencePage(i) {
    var s = model.sentences[i];
    var rect = firstRect(rangeFor(s.start, Math.min(s.end, s.start + 1)));
    return rect ? pageOfRect(rect) : -1;
  }

  function firstVisible() {
    buildModel();
    var ss = model.sentences;
    for (var i = 0; i < ss.length; i++) if (sentencePage(i) >= page) return i;
    return Math.max(0, ss.length - 1);
  }

  function ensureVisible(r) {
    var rect = firstRect(r);
    if (!rect) return;
    var p = pageOfRect(rect);
    if (p !== page && p >= 0) go(p, true, true);
  }

  function relayoutKeepingPlace() {
    if (!opts) return;
    var anchor = current >= 0 ? current : (model || page > 0 ? firstVisible() : -1);
    layout();
    if (anchor >= 0 && model && model.sentences.length) {
      var p = sentencePage(anchor);
      go(p >= 0 ? p : 0, false, true);
    } else go(Math.min(page, pages - 1), false, true);
  }

  // ---- public API used by Swift ----
  var LZ = window.LZ = {
    init: function (o, pos) {
      opts = o;
      ensureViewport();
      var boot = document.getElementById('lz-boot');
      if (boot) boot.parentNode.removeChild(boot);
      styleEl = el('style'); styleEl.id = 'lz-style';
      (document.head || document.documentElement).appendChild(styleEl);
      endMark = el('span'); endMark.id = 'lz-end';
      document.body.appendChild(endMark);
      layout();
      var p = 0;
      if (pos.kind === 'end') p = pages - 1;
      else if (pos.kind === 'fraction') p = Math.round(pos.value * pages);
      else if (pos.kind === 'anchor') p = LZ.pageOfAnchor(pos.value);
      go(p, false, true);
      post({ type: 'ready', page: page, pages: pages });
      if (document.fonts && document.fonts.ready) document.fonts.ready.then(function () { relayoutKeepingPlace(); });
    },
    setStyle: function (o) { opts = o; relayoutKeepingPlace(); },
    next: function () { if (page < pages - 1) go(page + 1, true, false); else post({ type: 'boundary', dir: 1 }); },
    prev: function () { if (page > 0) go(page - 1, true, false); else post({ type: 'boundary', dir: -1 }); },
    pageOfAnchor: function (id) {
      var t = id && document.getElementById(id);
      if (!t) return 0;
      var rect = t.getBoundingClientRect();
      return Math.max(0, pageOfRect(rect));
    },
    goToAnchor: function (id) { go(LZ.pageOfAnchor(id), true, false); },
    prepareSpeech: function () {
      buildModel();
      return JSON.stringify({ texts: model.sentences.map(function (s) { return s.text; }), start: firstVisible() });
    },
    highlightSentence: function (i) {
      buildModel();
      var s = model.sentences[i];
      if (!s) return;
      current = i;
      var r = rangeFor(s.start, s.end);
      if (hasHL) { CSS.highlights.set('lz-sentence', new Highlight(r)); CSS.highlights.delete('lz-word'); }
      ensureVisible(rangeFor(s.start, Math.min(s.end, s.start + 1)));
    },
    highlightWord: function (i, loc, len) {
      if (!model) return;
      var s = model.sentences[i];
      if (!s) return;
      var a = Math.min(s.end, s.start + loc), z = Math.min(s.end, a + Math.max(1, len));
      var r = rangeFor(a, z);
      if (hasHL && opts.words) CSS.highlights.set('lz-word', new Highlight(r));
      ensureVisible(r);
    },
    clearHighlights: function () {
      current = -1;
      if (hasHL) { CSS.highlights.delete('lz-sentence'); CSS.highlights.delete('lz-word'); }
    }
  };

  // ---- input ----
  document.addEventListener('click', function (e) {
    if (!opts) return;
    if (e.target && e.target.closest && e.target.closest('a[href]')) return;
    var sel = window.getSelection();
    if (sel && !sel.isCollapsed) return;
    if (e.clientX < W * 0.25) LZ.prev();
    else if (e.clientX > W * 0.75) LZ.next();
    else post({ type: 'tap' });
  }, true);

  var acc = 0, lockUntil = 0;
  window.addEventListener('wheel', function (e) {
    e.preventDefault();
    if (!opts) return;
    var now = Date.now();
    if (now < lockUntil) { lockUntil = now + 180; return; }   // swallow trackpad momentum
    var d = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
    acc += d;
    if (Math.abs(acc) > 45) { if (acc > 0) LZ.next(); else LZ.prev(); acc = 0; lockUntil = now + 350; }
  }, { passive: false });

  var tx = 0, ty = 0, tt = 0;
  document.addEventListener('touchstart', function (e) {
    var t = e.touches[0]; tx = t.clientX; ty = t.clientY; tt = Date.now();
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    var t = e.changedTouches[0], dx = t.clientX - tx, dy = t.clientY - ty;
    if (Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy) * 1.2 && Date.now() - tt < 900) {
      if (dx < 0) LZ.next(); else LZ.prev();
    }
  }, { passive: true });

  window.addEventListener('scroll', function () { window.scrollTo(0, 0); });
  var rt = null;
  window.addEventListener('resize', function () {
    if (!opts) return;
    clearTimeout(rt);
    rt = setTimeout(relayoutKeepingPlace, 120);
  });
})();
