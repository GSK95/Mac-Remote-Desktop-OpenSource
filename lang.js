// Izbor jezika (sr/en) za ceo sajt. Pamti se između stranica.
// Kratki tekstovi: data-sr / data-en atributi. Duži blokovi: data-l="sr" / data-l="en" (sakriva ih CSS).
(function () {
  var btn = document.querySelector('.lang');
  function set(lang) {
    document.documentElement.lang = lang;
    document.querySelectorAll('[data-sr]').forEach(function (el) { el.innerHTML = el.getAttribute('data-' + lang); });
    var t = document.querySelector('meta[name="title-' + lang + '"]');
    if (t) document.title = t.content;
    if (btn) btn.textContent = lang === 'sr' ? 'EN' : 'SR';
    try { localStorage.setItem('lang', lang); } catch (e) {}
  }
  var saved = null;
  try { saved = localStorage.getItem('lang'); } catch (e) {}
  var nav = (navigator.language || '').slice(0, 2);
  var qp = (location.search.match(/[?&]lang=(sr|en)\b/) || [])[1];
  var lang = qp || saved || (['sr', 'hr', 'bs', 'me'].indexOf(nav) >= 0 ? 'sr' : 'en');
  set(lang);
  if (btn) btn.addEventListener('click', function () { set(document.documentElement.lang === 'sr' ? 'en' : 'sr'); });
  document.querySelectorAll('[data-year]').forEach(function (el) { el.textContent = new Date().getFullYear(); });
})();
