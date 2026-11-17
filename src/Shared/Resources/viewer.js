(() => {
  'use strict';
  const host = window.chrome && window.chrome.webview;
  const post = (m) => host && host.postMessage(m);

  // ---- 自動リロード / 戻る・進む時にスクロール位置を復元
  const key = 'scroll:' + location.pathname;
  const nav = performance.getEntriesByType('navigation')[0];
  if (nav && (nav.type === 'reload' || nav.type === 'back_forward') && !location.hash) {
    const y = sessionStorage.getItem(key);
    if (y !== null) {
      history.scrollRestoration = 'manual';
      window.scrollTo(0, +y);
    }
  }
  addEventListener('pagehide', () => {
    try { sessionStorage.setItem(key, String(window.scrollY)); } catch { /* ignore */ }
  });

  // ---- シンタックスハイライト
  if (window.hljs) {
    hljs.configure({ ignoreUnescapedHTML: true });
    for (const el of document.querySelectorAll('pre code[class*="language-"]')) {
      const lang = (el.className.match(/language-([\w+#-]+)/) || [])[1];
      if (lang && hljs.getLanguage(lang)) {
        try { hljs.highlightElement(el); } catch { /* ignore */ }
      }
    }
  }

  // ---- 見出しアンカー
  for (const h of document.querySelectorAll('.markdown-body :is(h1,h2,h3,h4,h5,h6)[id]')) {
    const a = document.createElement('a');
    a.className = 'heading-link';
    a.href = '#' + h.id;
    a.textContent = '#';
    h.append(a);
  }

  // ---- キーボードショートカット
  addEventListener('keydown', (e) => {
    const ctrl = e.ctrlKey && !e.altKey && !e.shiftKey;
    if (ctrl && e.key.toLowerCase() === 'o') { e.preventDefault(); post('open'); }
    else if (ctrl && e.key.toLowerCase() === 'w') { e.preventDefault(); post('close'); }
    else if (ctrl && e.key.toLowerCase() === 'e') { e.preventDefault(); post('explorer'); }
    else if (e.key === 'Home' && !e.ctrlKey && document.activeElement === document.body) { window.scrollTo(0, 0); }
  });
})();
