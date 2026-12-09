// The live dashboard.
//  - Tabs, status chips, sort and view are all in one form (#filters). Changing any of them updates the address
//    bar and refreshes the list in place (no page reload), and the choice is remembered on this computer.
//  - New reports arrive over SignalR. If the person is at the top of the page the list refreshes by itself; if they
//    are scrolled down or typing triage notes, nothing moves and a bar says something is waiting.
//  - Compact view shows one line per school; clicking a line drills down. Detailed shows everything.
//  - Full screen hides the header and footer so a projector shows as much as possible.
(function () {
    var VIEW_KEY = 'eoc-dash-view-v1';
    var form = document.getElementById('filters');
    var rows = document.getElementById('rows');
    var bar = document.getElementById('new-bar');
    var conn = document.getElementById('conn');

    // Coming back to the dashboard with no settings in the address: restore what this computer used last.
    if (!location.search) {
        var saved = null;
        try { saved = localStorage.getItem(VIEW_KEY); } catch (e) { /* storage unavailable */ }
        if (saved) { location.replace(location.pathname + '?' + saved); return; }
    }

    var pendingEntries = 0, pendingOther = false, lastSelfSave = 0;
    // What the person opened by hand, kept across refreshes: siteId -> true/false.
    var state = { open: {}, history: {}, triage: {} };

    function $(id) { return document.getElementById(id); }
    function query() {
        var q = new URLSearchParams();
        new FormData(form).forEach(function (v, k) { q.append(k, v); });
        return q;
    }
    function view() { return rows.getAttribute('data-view') === 'detail' ? 'detail' : 'compact'; }

    // ---- showing and hiding rows ------------------------------------------------------------------
    function applyState() {
        rows.querySelectorAll('.site-row').forEach(function (r) {
            var id = r.getAttribute('data-site');
            if (id in state.open) r.classList.add(view() === 'detail' ? 'closed' : 'open'); // a hand-made difference from the default
            var h = r.querySelector('.earlier');
            if (h && state.history[id]) { h.hidden = false; r.querySelector('[data-action=history]').setAttribute('aria-expanded', 'true'); }
            if (state.triage[id]) { var p = r.querySelector('.triage-panel'); if (p) p.hidden = false; }
            var s = r.querySelector('.row-summary');
            if (s) s.setAttribute('aria-expanded', String(isOpen(r)));
        });
    }
    function isOpen(r) { return view() === 'detail' ? !r.classList.contains('closed') : r.classList.contains('open'); }
    function toggleRow(r) {
        var id = r.getAttribute('data-site');
        var cls = view() === 'detail' ? 'closed' : 'open';
        r.classList.toggle(cls);
        if (r.classList.contains(cls)) state.open[id] = true; else delete state.open[id];
        r.querySelector('.row-summary').setAttribute('aria-expanded', String(isOpen(r)));
    }

    // ---- the header information that lives outside the list ----------------------------------------
    function updateMeta() {
        var m = $('dash-meta');
        if (!m) return;
        $('cnt-notheard').textContent = m.getAttribute('data-notheard');
        $('cnt-heard').textContent = m.getAttribute('data-heard');
        $('inc-name').textContent = m.getAttribute('data-incident') || 'No reports yet';
        $('inc-state').textContent = m.getAttribute('data-state') === 'closed' ? '· closed' : '';
        var r = $('inc-reported'), t = $('inc-total');
        if (r) r.textContent = m.getAttribute('data-reported');
        if (t) t.textContent = m.getAttribute('data-total');
    }

    // A new incident starts with the status filters cleared (so an old "Urgent only" cannot hide the first new reports).
    // The tab, sort and view carry over. Returns true when the filters were just cleared.
    var INCIDENT_KEY = 'eoc-dash-incident-v1';
    function newIncidentCheck() {
        var m = $('dash-meta');
        var id = m && m.getAttribute('data-incident-id');
        if (!id) return false;
        var last = null;
        try { last = localStorage.getItem(INCIDENT_KEY); localStorage.setItem(INCIDENT_KEY, id); } catch (e) { /* storage unavailable */ }
        if (!last || last === id) return false;
        var any = false;
        form.querySelectorAll('input[name=Status]:checked').forEach(function (c) { c.checked = false; any = true; });
        if (any) remember();
        return any;
    }

    // ---- refreshing ---------------------------------------------------------------------------------
    function busy() {
        var a = document.activeElement;
        return window.scrollY > 120 || (a && a.closest && a.closest('.triage-panel')) || rows.querySelector('.triage-panel[data-dirty]');
    }
    function refresh() {
        var q = query();
        q.set('handler', 'Rows');
        return fetch('?' + q.toString()).then(function (r) { return r.text(); }).then(function (html) {
            rows.innerHTML = html;
            applyState(); updateMeta();
            pendingEntries = 0; pendingOther = false; bar.hidden = true;
            if (newIncidentCheck()) return refresh();   // show the list again without the old filters
        });
    }
    function showBar() {
        bar.textContent = (pendingEntries > 0
            ? pendingEntries + ' new submission' + (pendingEntries > 1 ? 's' : '') + ' received'
            : 'Updates available') + ' — click to refresh';
        bar.hidden = false;
    }
    function changed(isEntry) {
        if (busy()) { if (isEntry) pendingEntries++; else pendingOther = true; showBar(); }
        else refresh();
    }
    bar.addEventListener('click', function () { refresh().then(function () { window.scrollTo({ top: 0, behavior: 'smooth' }); }); });

    // ---- tabs, chips, sort and view -------------------------------------------------------------------
    function remember() {
        var s = query().toString();
        history.replaceState(null, '', '?' + s);
        try { localStorage.setItem(VIEW_KEY, s); } catch (e) { /* storage unavailable */ }
    }
    document.addEventListener('change', function (e) {
        if (e.target.form !== form) return;
        if (e.target.name === 'View') {
            rows.setAttribute('data-view', e.target.value === 'detail' ? 'detail' : 'compact');
            state.open = {};
            rows.querySelectorAll('.site-row').forEach(function (r) { r.classList.remove('open', 'closed'); });
            applyState(); remember();
        } else { remember(); refresh(); }
    });
    form.addEventListener('submit', function (e) { e.preventDefault(); remember(); refresh(); });
    $('reset-view').addEventListener('click', function () { try { localStorage.removeItem(VIEW_KEY); } catch (e) { } });

    // ---- the watchlist: this browser's own list of sites, kept in a cookie the server reads to build the tab ----
    function getWatch() {
        var m = document.cookie.match(/(?:^|; )eoc_watch=([^;]*)/);
        return m && m[1] ? decodeURIComponent(m[1]).split(',').filter(Boolean) : [];
    }
    function setWatch(list) {
        document.cookie = 'eoc_watch=' + encodeURIComponent(list.join(',')) + '; path=/; max-age=' + 60 * 60 * 24 * 365 + '; samesite=lax';
    }

    // ---- clicks inside the list -----------------------------------------------------------------------
    rows.addEventListener('input', function (e) {
        var p = e.target.closest('.triage-panel');
        if (p) { p.setAttribute('data-dirty', ''); var s = p.querySelector('.saved-note'); if (s) s.hidden = true; }
    });
    rows.addEventListener('keydown', function (e) {
        if ((e.key === 'Enter' || e.key === ' ') && e.target.matches('.row-summary')) { e.preventDefault(); toggleRow(e.target.closest('.site-row')); }
    });
    rows.addEventListener('click', function (e) {
        var btn = e.target.closest('[data-action]');
        if (!btn) return;
        var action = btn.getAttribute('data-action');
        if (action === 'watch-clear') { if (confirm('Remove every site from your watchlist?')) { setWatch([]); refresh(); } return; }
        var row = btn.closest('.site-row');
        var id = row.getAttribute('data-site');
        if (action === 'watch') {
            var list = getWatch(), i = list.indexOf(id);
            if (i >= 0) list.splice(i, 1); else list.push(id);
            setWatch(list); refresh();
        } else if (action === 'toggle') {
            toggleRow(row);
        } else if (action === 'history') {
            var h = row.querySelector('.earlier');
            h.hidden = !h.hidden;
            state.history[id] = !h.hidden;
            btn.setAttribute('aria-expanded', String(!h.hidden));
        } else if (action === 'triage') {
            var p = row.querySelector('.triage-panel');
            p.hidden = !p.hidden;
            state.triage[id] = !p.hidden;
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
                    var again = rows.querySelector('.triage-panel[data-site="' + id + '"] .saved-note');
                    if (again) again.hidden = false;
                })
                .catch(function () { alert('Could not save. Please try again.'); btn.disabled = false; });
        }
    });

    // ---- pop-out windows --------------------------------------------------------------------------------
    document.querySelectorAll('[data-popout]').forEach(function (a) {
        a.addEventListener('click', function (e) {
            var w = window.open(a.href, 'eoc-' + a.getAttribute('data-popout'), 'popup=yes,width=560,height=780');
            if (w) { e.preventDefault(); w.focus(); } // if the browser blocked it, the link opens a normal tab instead
        });
    });

    // ---- full screen --------------------------------------------------------------------------------------
    var fs = $('fs-button');
    function setKiosk(on) {
        document.body.classList.toggle('kiosk', on);
        fs.textContent = on ? 'Exit full screen' : 'Full screen';
    }
    function toggleFullScreen() {
        if (document.body.classList.contains('kiosk')) {
            setKiosk(false);
            if (document.fullscreenElement) document.exitFullscreen();
        } else {
            setKiosk(true);
            if (document.documentElement.requestFullscreen) document.documentElement.requestFullscreen().catch(function () { /* still hides the header */ });
        }
    }
    fs.addEventListener('click', toggleFullScreen);
    document.addEventListener('fullscreenchange', function () { if (!document.fullscreenElement) setKiosk(false); });
    document.addEventListener('keydown', function (e) {
        var t = e.target;
        if ((e.key === 'f' || e.key === 'F') && !e.ctrlKey && !e.metaKey && !e.altKey && !(t.matches && t.matches('input, textarea, select'))) toggleFullScreen();
    });

    // ---- clock -----------------------------------------------------------------------------------------------
    function tick() { $('clock').textContent = new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }); }
    tick(); setInterval(tick, 15000);

    // ---- live connection --------------------------------------------------------------------------------------
    var hub = new signalR.HubConnectionBuilder().withUrl('/hubs/dashboard').withAutomaticReconnect().build();
    hub.on('EntryAdded', function () { changed(true); });
    hub.on('IncidentChanged', function () { changed(false); });
    hub.on('TriageChanged', function () { if (Date.now() - lastSelfSave > 3000) changed(false); });
    hub.onreconnecting(function () { conn.textContent = 'reconnecting…'; conn.className = 'conn down'; });
    hub.onreconnected(function () { conn.textContent = 'live'; conn.className = 'conn live'; changed(true); });
    hub.onclose(function () { conn.textContent = 'offline — reload the page'; conn.className = 'conn down'; });
    hub.start().then(function () { conn.textContent = 'live'; conn.className = 'conn live'; })
        .catch(function () { conn.textContent = 'offline — reload the page'; conn.className = 'conn down'; });

    applyState(); updateMeta();
    if (newIncidentCheck()) refresh();
})();
