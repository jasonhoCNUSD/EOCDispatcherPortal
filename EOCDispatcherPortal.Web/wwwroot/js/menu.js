// The header menu: opens on click, closes on a click elsewhere or Escape.
(function () {
    var button = document.getElementById('menu-button');
    var panel = document.getElementById('menu-panel');
    if (!button || !panel) return;
    function set(open) { panel.hidden = !open; button.setAttribute('aria-expanded', String(open)); }
    button.addEventListener('click', function (e) { e.stopPropagation(); set(panel.hidden); });
    document.addEventListener('click', function (e) { if (!panel.contains(e.target)) set(false); });
    document.addEventListener('keydown', function (e) { if (e.key === 'Escape') { set(false); button.focus(); } });
})();
