// A private checklist for the dispatcher: which schools they have reported on, a note per school, and
// general notes. It lives in this browser's localStorage, so it survives a refresh, an accidental close and a
// restart of the PC. It is only emptied by the Clear list button, or when it is more than MAX_AGE_HOURS old
// (so yesterday's ticks never mislead the next shift). Nothing here is ever sent to the server.
// The same script runs on the form page (docked panel) and in the pop-out window; the two stay in sync
// through the browser's "storage" event.
(function () {
    var KEY = 'eoc-checklist-v1';
    var MAX_AGE_HOURS = 24;
    var popup = document.body.hasAttribute('data-popup');
    var panel = document.getElementById('checklist');
    var toggle = document.getElementById('checklist-toggle');
    var count = document.getElementById('checklist-count');
    var notes = document.getElementById('checklist-notes');
    var layout = document.querySelector('.form-layout');
    var boxes = Array.prototype.slice.call(panel.querySelectorAll('input[type=checkbox]'));
    var schoolNotes = Array.prototype.slice.call(panel.querySelectorAll('input.school-note'));
    var popupWindow = null;

    function empty() { return { open: false, done: {}, schoolNotes: {}, notes: '', updated: Date.now() }; }
    function load() {
        var s = empty();
        try {
            var stored = JSON.parse(localStorage.getItem(KEY) || '{}');
            if (stored.updated && Date.now() - stored.updated < MAX_AGE_HOURS * 3600 * 1000) s = Object.assign(s, stored);
        } catch (e) { /* start empty */ }
        s.done = s.done || {}; s.schoolNotes = s.schoolNotes || {};
        return s;
    }
    // Every change re-reads the latest saved list first, so two windows never overwrite each other's edits.
    function change(fn) {
        var s = load();
        fn(s);
        s.updated = Date.now();
        try { localStorage.setItem(KEY, JSON.stringify(s)); } catch (e) { /* storage unavailable: works until refresh */ }
        paint(s);
    }
    function paint(s) {
        boxes.forEach(function (b) { b.checked = !!s.done[b.getAttribute('data-site')]; });
        schoolNotes.forEach(function (i) { if (i !== document.activeElement) i.value = s.schoolNotes[i.getAttribute('data-site')] || ''; });
        if (notes !== document.activeElement) notes.value = s.notes || '';
        if (!popup) {
            panel.hidden = !s.open;
            if (toggle) toggle.setAttribute('aria-expanded', String(s.open));
            if (layout) layout.classList.toggle('with-checklist', s.open);
        }
        if (count) count.textContent = '(' + boxes.filter(function (b) { return b.checked; }).length + '/' + boxes.length + ')';
    }

    // The school that was just saved is ticked for the dispatcher.
    var justSaved = panel.getAttribute('data-saved-site');
    if (justSaved) change(function (s) { s.done[justSaved] = true; }); else paint(load());

    boxes.forEach(function (b) {
        b.addEventListener('change', function () {
            change(function (s) { if (b.checked) s.done[b.getAttribute('data-site')] = true; else delete s.done[b.getAttribute('data-site')]; });
        });
    });
    schoolNotes.forEach(function (i) {
        i.addEventListener('input', function () {
            change(function (s) { var v = i.value; if (v) s.schoolNotes[i.getAttribute('data-site')] = v; else delete s.schoolNotes[i.getAttribute('data-site')]; });
        });
    });
    notes.addEventListener('input', function () { change(function (s) { s.notes = notes.value; }); });

    if (toggle) toggle.addEventListener('click', function () {
        if (popupWindow && !popupWindow.closed) { popupWindow.focus(); return; }
        change(function (s) { s.open = !s.open; });
    });
    var popOut = document.getElementById('checklist-popout');
    if (popOut) popOut.addEventListener('click', function () {
        popupWindow = window.open('/Checklist', 'eoc-checklist', 'popup=yes,width=400,height=760');
        if (popupWindow) change(function (s) { s.open = false; }); // the docked panel steps aside while the window is open
    });
    document.getElementById('checklist-clear').addEventListener('click', function () {
        if (!confirm('Clear the whole list, including your notes?')) return;
        change(function (s) { s.done = {}; s.schoolNotes = {}; s.notes = ''; });
        schoolNotes.forEach(function (i) { i.value = ''; });
        notes.value = '';
    });

    // Changes made in the other window arrive here.
    window.addEventListener('storage', function (e) { if (e.key === KEY || e.key === null) paint(load()); });
})();
