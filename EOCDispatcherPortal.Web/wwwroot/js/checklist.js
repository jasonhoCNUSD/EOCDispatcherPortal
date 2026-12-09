// A private checklist for the dispatcher: which schools they have reported on, plus a notes box.
// Kept in this browser's localStorage, so it survives a refresh, an accidental tab or browser close, and a
// restart of the PC. It is only emptied by the Clear list button, or when it is more than MAX_AGE_HOURS old
// (so yesterday's ticks never mislead the next shift). Nothing here is ever sent to the server.
(function () {
    var KEY = 'eoc-checklist-v1';
    var MAX_AGE_HOURS = 24;
    var panel = document.getElementById('checklist');
    var toggle = document.getElementById('checklist-toggle');
    var count = document.getElementById('checklist-count');
    var notes = document.getElementById('checklist-notes');
    var boxes = Array.prototype.slice.call(panel.querySelectorAll('input[type=checkbox]'));

    var state = { open: false, done: {}, notes: '', updated: Date.now() };
    try {
        var stored = JSON.parse(localStorage.getItem(KEY) || '{}');
        if (stored.updated && Date.now() - stored.updated < MAX_AGE_HOURS * 3600 * 1000) state = Object.assign(state, stored);
    } catch (e) { /* start empty */ }

    function save() { state.updated = Date.now(); try { localStorage.setItem(KEY, JSON.stringify(state)); } catch (e) { /* storage unavailable: still works until refresh */ } }
    function render() {
        panel.hidden = !state.open;
        toggle.setAttribute('aria-expanded', String(state.open));
        var n = boxes.filter(function (b) { return b.checked; }).length;
        count.textContent = '(' + n + '/' + boxes.length + ')';
        document.querySelector('.form-layout').classList.toggle('with-checklist', state.open);
    }

    // The school that was just saved is ticked for the dispatcher.
    var justSaved = panel.getAttribute('data-saved-site');
    if (justSaved) state.done[justSaved] = true;

    boxes.forEach(function (b) {
        b.checked = !!state.done[b.getAttribute('data-site')];
        b.addEventListener('change', function () {
            if (b.checked) state.done[b.getAttribute('data-site')] = true; else delete state.done[b.getAttribute('data-site')];
            save(); render();
        });
    });
    notes.value = state.notes || '';
    notes.addEventListener('input', function () { state.notes = notes.value; save(); });
    toggle.addEventListener('click', function () { state.open = !state.open; save(); render(); });
    document.getElementById('checklist-clear').addEventListener('click', function () {
        if (!confirm('Clear the whole list, including your notes?')) return;
        state.done = {}; state.notes = ''; notes.value = '';
        boxes.forEach(function (b) { b.checked = false; });
        save(); render();
    });

    save(); render();
})();
