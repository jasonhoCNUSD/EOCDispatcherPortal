// Live dashboard. New reports arrive over SignalR. If the person is at the top of the page the list
// refreshes by itself; if they are scrolled down or typing triage notes, nothing moves and a bar says
// that something new is waiting. Clicking the bar refreshes and jumps to the top.
(function () {
    var rows = document.getElementById('rows');
    var bar = document.getElementById('new-bar');
    var conn = document.getElementById('conn');
    var pendingEntries = 0, pendingOther = false, lastSelfSave = 0, needsReload = false;
    var open = { history: {}, triage: {} };   // what the person had expanded, kept across refreshes

    function busy() {
        var a = document.activeElement;
        return window.scrollY > 120 || (a && a.closest && a.closest('.triage-panel')) || rows.querySelector('.triage-panel[data-dirty]');
    }
    function rememberOpen() {
        open = { history: {}, triage: {} };
        rows.querySelectorAll('.site-row').forEach(function (r) {
            var id = r.getAttribute('data-site');
            if (!r.querySelector('.earlier[hidden]') && r.querySelector('.earlier')) open.history[id] = true;
            if (!r.querySelector('.triage-panel[hidden]')) open.triage[id] = true;
        });
    }
    function restoreOpen() {
        rows.querySelectorAll('.site-row').forEach(function (r) {
            var id = r.getAttribute('data-site');
            var h = r.querySelector('.earlier');
            if (open.history[id] && h) { h.hidden = false; r.querySelector('[data-action=history]').setAttribute('aria-expanded', 'true'); }
            if (open.triage[id]) r.querySelector('.triage-panel').hidden = false;
        });
    }
    function showBar() {
        var parts = [];
        if (pendingEntries > 0) parts.push(pendingEntries + ' new submission' + (pendingEntries > 1 ? 's' : '') + ' received');
        else if (pendingOther) parts.push('Updates available');
        bar.textContent = parts.join('') + ' — click to refresh';
        bar.hidden = false;
    }
    function refresh() {
        if (needsReload) { location.reload(); return Promise.resolve(); } // an incident was renamed, closed or reopened: the page heading changed too
        rememberOpen();
        var q = new URLSearchParams(location.search);
        q.set('handler', 'Rows');
        return fetch('?' + q.toString()).then(function (r) { return r.text(); }).then(function (html) {
            rows.innerHTML = html;
            restoreOpen();
            pendingEntries = 0; pendingOther = false; bar.hidden = true;
        });
    }
    function changed(isEntry) {
        if (busy()) { if (isEntry) pendingEntries++; else pendingOther = true; showBar(); }
        else refresh();
    }
    bar.addEventListener('click', function () { refresh().then(function () { window.scrollTo({ top: 0, behavior: 'smooth' }); }); });

    // Filters apply as soon as they change.
    document.getElementById('filters').addEventListener('change', function () { this.submit(); });

    rows.addEventListener('input', function (e) {
        var p = e.target.closest('.triage-panel');
        if (p) { p.setAttribute('data-dirty', ''); var s = p.querySelector('.saved-note'); if (s) s.hidden = true; }
    });
    rows.addEventListener('click', function (e) {
        var btn = e.target.closest('[data-action]');
        if (!btn) return;
        var row = btn.closest('.site-row');
        var action = btn.getAttribute('data-action');
        if (action === 'history') {
            var h = row.querySelector('.earlier');
            h.hidden = !h.hidden;
            btn.setAttribute('aria-expanded', String(!h.hidden));
        } else if (action === 'triage') {
            var p = row.querySelector('.triage-panel');
            p.hidden = !p.hidden;
        } else if (action === 'save-triage') {
            var panel = row.querySelector('.triage-panel');
            var body = new URLSearchParams();
            body.set('siteId', panel.getAttribute('data-site'));
            ['assignedTo', 'assignedIndividual', 'notes'].forEach(function (n) { body.set(n, panel.querySelector('[name=' + n + ']').value); });
            var token = document.querySelector('input[name=__RequestVerificationToken]').value;
            btn.disabled = true;
            fetch('?handler=Triage', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded', RequestVerificationToken: token }, body: body.toString() })
                .then(function (r) {
                    if (!r.ok) throw new Error();
                    panel.removeAttribute('data-dirty'); lastSelfSave = Date.now();
                    return refresh();
                })
                .then(function () {
                    var again = rows.querySelector('.triage-panel[data-site="' + panel.getAttribute('data-site') + '"] .saved-note');
                    if (again) again.hidden = false;
                })
                .catch(function () { alert('Could not save. Please try again.'); btn.disabled = false; });
        }
    });

    var hub = new signalR.HubConnectionBuilder().withUrl('/hubs/dashboard').withAutomaticReconnect().build();
    hub.on('EntryAdded', function () { changed(true); });
    hub.on('IncidentChanged', function () { needsReload = true; changed(false); });
    hub.on('TriageChanged', function () { if (Date.now() - lastSelfSave > 3000) changed(false); });
    hub.onreconnecting(function () { conn.textContent = 'reconnecting…'; conn.className = 'conn down'; });
    hub.onreconnected(function () { conn.textContent = 'live'; conn.className = 'conn live'; changed(true); });
    hub.onclose(function () { conn.textContent = 'offline — reload the page'; conn.className = 'conn down'; });
    hub.start().then(function () { conn.textContent = 'live'; conn.className = 'conn live'; })
        .catch(function () { conn.textContent = 'offline — reload the page'; conn.className = 'conn down'; });
})();
