// Keeps a pop-out window (Not heard from / Heard from) up to date. Anything that changes on the
// dashboard is announced over SignalR, and this window simply asks the server for its list again.
(function () {
    var content = document.getElementById('popout-content');
    function refresh() {
        fetch('?handler=Content').then(function (r) { return r.text(); }).then(function (html) { content.innerHTML = html; });
    }
    var hub = new signalR.HubConnectionBuilder().withUrl('/hubs/dashboard').withAutomaticReconnect().build();
    ['EntryAdded', 'TriageChanged', 'IncidentChanged'].forEach(function (name) { hub.on(name, refresh); });
    hub.onreconnected(refresh);
    hub.start().catch(function () { /* the list stays as it was; reopening the window reloads it */ });
})();
