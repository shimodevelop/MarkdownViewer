(() => {
  'use strict';
  const host = window.chrome && window.chrome.webview;
  const post = (m) => host && host.postMessage(m);

  // ---- 自動リロード / 戻る・進む時にスクロール位置を復元
  const key = 'scroll:' + location.pathname;
  const navEntry = performance.getEntriesByType('navigation')[0];
  if (navEntry && (navEntry.type === 'reload' || navEntry.type === 'back_forward') && !location.hash) {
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

  // ---- 戻る／進むボタン (左上に固定表示。状態はホストから "nav:<戻れる><進める>" で届く)
  const navBar = document.createElement('nav');
  navBar.className = 'mdv-nav';
  navBar.hidden = true;
  const makeButton = (label, title, action) => {
    const b = document.createElement('button');
    b.type = 'button';
    b.textContent = label;
    b.title = title;
    b.setAttribute('aria-label', title);
    b.addEventListener('click', action);
    navBar.append(b);
    return b;
  };
  const backBtn = makeButton('←', '戻る (Alt+← / Backspace)', () => history.back());
  const fwdBtn = makeButton('→', '進む (Alt+→)', () => history.forward());
  document.body.append(navBar);
  if (host) {
    host.addEventListener('message', (e) => {
      const m = e.data;
      if (typeof m !== 'string' || !m.startsWith('nav:')) return;
      const canBack = m[4] === '1';
      const canFwd = m[5] === '1';
      backBtn.disabled = !canBack;
      fwdBtn.hidden = !canFwd;
      navBar.hidden = !canBack && !canFwd;
    });
  }

  // ---- キーボードショートカット
  addEventListener('keydown', (e) => {
    const ctrl = e.ctrlKey && !e.altKey && !e.shiftKey;
    if (ctrl && e.key.toLowerCase() === 'o') { e.preventDefault(); post('open'); }
    else if (ctrl && e.key.toLowerCase() === 'w') { e.preventDefault(); post('close'); }
    else if (ctrl && e.key.toLowerCase() === 'e') { e.preventDefault(); post('explorer'); }
    else if (e.key === 'Home' && !e.ctrlKey && document.activeElement === document.body) { window.scrollTo(0, 0); }
    else if (e.key === 'Backspace' && !e.ctrlKey && !e.altKey && !backBtn.disabled && !navBar.hidden &&
             !(document.activeElement && document.activeElement.isContentEditable) &&
             !['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement && document.activeElement.tagName)) {
      e.preventDefault();
      history.back();
    }
  });
})();
