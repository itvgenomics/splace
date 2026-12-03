// Shared by the pages: language (English by default, Portuguese, Spanish)
// and image zoom. ?lang=pt or ?lang=es in the address picks a language; the
// last choice is kept in this browser.
(function () {
  const KEY = 'splace-site-lang';
  const LANGS = ['en', 'pt', 'es'];
  const HTML_LANG = { en: 'en', pt: 'pt-BR', es: 'es' };
  function stored() {
    try { return localStorage.getItem(KEY); } catch (e) { return null; }
  }
  function store(v) {
    try { localStorage.setItem(KEY, v); } catch (e) { /* private mode: the choice is not kept */ }
  }
  function initial() {
    const q = new URLSearchParams(location.search).get('lang');
    if (LANGS.includes(q)) return q;
    const s = stored();
    return LANGS.includes(s) ? s : 'en';
  }

  // Elements with data-en / data-pt / data-es get the text of the language
  // chosen (English when a translation is missing); pages listen to
  // 'splace:lang' to render their own content.
  function apply(lang) {
    document.documentElement.lang = HTML_LANG[lang];
    document.querySelectorAll('[data-en]').forEach(el => {
      const v = el.getAttribute('data-' + lang) ?? el.getAttribute('data-en');
      if (v != null) el.innerHTML = v;
    });
    document.querySelectorAll('[data-en-alt]').forEach(el => {
      el.alt = el.getAttribute('data-' + lang + '-alt') || el.getAttribute('data-en-alt');
    });
    document.querySelectorAll('.lang button').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.lang === lang)));
    window.SPLACE_LANG = lang;
    document.dispatchEvent(new CustomEvent('splace:lang', { detail: lang }));
  }
  window.SPLACE_LANGS = LANGS;

  document.addEventListener('click', e => {
    const b = e.target.closest('.lang button');
    if (b) { store(b.dataset.lang); apply(b.dataset.lang); return; }
    const shot = e.target.closest('[data-zoom]');
    if (shot) {
      e.preventDefault();
      const box = document.querySelector('.lightbox');
      box.querySelector('img').src = shot.getAttribute('data-zoom');
      box.querySelector('img').alt = shot.querySelector('img')?.alt || '';
      box.classList.add('open');
      return;
    }
    if (e.target.closest('.lightbox')) document.querySelector('.lightbox').classList.remove('open');
  });
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape') document.querySelector('.lightbox')?.classList.remove('open');
  });
  document.addEventListener('DOMContentLoaded', () => apply(initial()));
})();
