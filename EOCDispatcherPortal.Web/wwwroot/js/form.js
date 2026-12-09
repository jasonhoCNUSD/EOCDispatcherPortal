// Shows each follow-up question only when its parent answer calls for it, tells the dispatcher whether
// this will be an Initial or an Update report, and can copy the site's last report into the form.
(function () {
    var form = document.getElementById('report-form');
    var site = document.getElementById('SiteId');
    var badge = document.getElementById('report-type');
    var copyBtn = document.getElementById('copy-last');
    var last = null;

    function checkedValue(name) {
        var r = form.querySelector('input[type=radio][name="' + name + '"]:checked');
        return r ? r.value : null;
    }
    function applyBranching() {
        form.querySelectorAll('[data-depends]').forEach(function (el) {
            el.hidden = checkedValue(el.getAttribute('data-depends')) !== el.getAttribute('data-value');
        });
    }
    form.addEventListener('change', applyBranching);

    function setRadio(name, value) {
        form.querySelectorAll('input[type=radio][name="' + name + '"]').forEach(function (r) {
            r.checked = value !== null && value !== undefined && String(value) === r.value;
        });
    }
    function setText(name, value) {
        var el = form.querySelector('[name="' + name + '"]');
        if (el) el.value = value || '';
    }
    function fillFrom(e) {
        setText('Input.PeopleOnSite', e.peopleOnSite);
        setRadio('Input.MajorInjuries', e.majorInjuries);
        setText('Input.InjuryDetails', e.injuryDetails);
        setRadio('Input.Trapped', e.trapped);
        setText('Input.TrappedLocation', e.trappedLocation);
        setRadio('Input.CanRemainOnSite', e.canRemainOnSite);
        setText('Input.EvacuationLocation', e.evacuationLocation);
        setRadio('Input.MajorPropertyDamage', e.majorPropertyDamage);
        setText('Input.DispatchNotes', e.dispatchNotes);
        setText('Input.UnmetNeeds', e.unmetNeeds);
        applyBranching();
    }

    function onSiteChanged() {
        last = null;
        badge.hidden = true;
        copyBtn.hidden = true;
        if (!site.value) return;
        fetch('?handler=Latest&siteId=' + encodeURIComponent(site.value), { headers: { Accept: 'application/json' } })
            .then(function (r) { return r.json(); })
            .then(function (d) {
                if (site.value === '') return;
                last = d.last;
                badge.textContent = d.reportType;
                badge.className = 'report-type' + (d.reportType === 'Update' ? ' update' : '');
                badge.hidden = false;
                copyBtn.hidden = !last;
            })
            .catch(function () { /* the server still decides Initial or Update when saving */ });
    }
    site.addEventListener('change', onSiteChanged);
    copyBtn.addEventListener('click', function () { if (last) fillFrom(last); });

    applyBranching();
    if (site.value) onSiteChanged();
})();
