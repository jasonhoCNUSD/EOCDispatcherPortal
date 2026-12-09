// Picking a dispatcher number ticks that zone, until the person ticks zones by hand.
(function () {
    var seat = document.getElementById('Seat');
    var boxes = Array.prototype.slice.call(document.querySelectorAll('#zones input[type=checkbox]'));
    var touched = false;
    boxes.forEach(function (b) { b.addEventListener('change', function () { touched = true; }); });
    seat.addEventListener('change', function () {
        if (touched) return;
        boxes.forEach(function (b) { b.checked = b.value === seat.value; });
    });
})();
