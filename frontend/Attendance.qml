pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Overlapping events, and which of them the user is attending.
//
// Detection is purely time based and done here so the widget, the dashboard
// agenda and the reminder logic all agree: two timed events overlap when one
// starts before the other ends. All-day events never count, nor do timed
// events lasting about a day or more (a conference, a trip): those are spans,
// drawn by the list as a line beside the events they cover.
//
// The only thing stored is the set of events the user chose to attend, in
// ~/.cache/waylandar/attendance.json as { eventKey: "<end of event>" }. Every
// other state is derived from it: an event that overlaps an attended one is
// "skipped", and an event that still overlaps another non-skipped event is an
// unresolved conflict. Storing nothing about skipped events means a newly
// synced event that collides with an attended one flags itself automatically,
// and un-choosing an event frees the events it was shadowing. Entries whose
// event ended more than a day ago are dropped on the next save.
Singleton {
    id: root

    // eventKey -> ISO end time of the attended event.
    property var decisions: ({})
    readonly property string filePath: Quickshell.env("HOME") + "/.cache/waylandar/attendance.json"

    // A timed event this long or longer is a span, not a clash. An hour short
    // of a day, so a 00:00-23:59 entry and a day across a DST change count.
    readonly property real spanMinMs: 23 * 3600 * 1000

    // Local midnight of a "YYYY-MM-DD" date, in ms.
    function dateOnlyTime(str) {
        let p = str.split('-');
        return new Date(p[0], p[1] - 1, p[2]).getTime();
    }

    // Providers do not expose UIDs and recurring instances share one link, so
    // the key is built from what makes an instance unique to the user: the
    // calendar, its times and title. Editing an event's time resets its choice,
    // which is right, since moving it may have been how the clash was solved.
    function keyFor(ev) {
        if (!ev) return "";
        return [ev.calendar_id || "", ev.start || "", ev.end || "", ev.title || ""].join("|");
    }

    // Returns a copy of `events` (same order) where each entry carries:
    //   key          see keyFor()
    //   conflicts    indices into the returned array of the events it overlaps
    //   clusterId    which run of chained overlaps it belongs to, or -1
    //   overlapCount size of that cluster
    //   overlapIndex its position within that cluster, in start order
    //   overlapsNext true when the next list entry is in the same cluster and
    //                section, so the two cards can be drawn stacked
    //   overlapsPrev the same, looking back
    //   blockStart,  first and last index of the run of stacked cards this
    //   blockEnd     one is drawn in (itself, when it stands alone)
    //   spanLanes    one { lane, color, head, tail, past } per span line drawn
    //                beside this card: the span's gutter lane, its calendar
    //                colour, whether it starts (head) or ends (tail) here, and
    //                whether the span is over
    // Pure: it never reads `decisions`, so a choice does not rebuild models.
    function annotate(events) {
        let n = events ? events.length : 0;
        let out = [];
        let starts = [];
        let ends = [];
        let timed = [];
        let spanning = [];

        for (let i = 0; i < n; i++) {
            let ev = Object.assign({}, events[i]);
            let isTimed = typeof ev.start === "string" && ev.start.length > 10;
            let isDate = typeof ev.start === "string" && ev.start.length === 10;
            let s = isTimed ? new Date(ev.start).getTime() : isDate ? dateOnlyTime(ev.start) : NaN;
            let e = s;
            if (isTimed && typeof ev.end === "string" && ev.end.length > 10) {
                e = new Date(ev.end).getTime();
            } else if (isDate && typeof ev.end === "string" && ev.end.length === 10) {
                // The end date is exclusive, as in iCalendar.
                e = dateOnlyTime(ev.end);
            }
            if (isNaN(s)) isTimed = isDate = false;
            if (isNaN(e) || e <= s) e = isDate ? s + 24 * 3600 * 1000 : s;
            let isSpan = isDate || (isTimed && e - s >= spanMinMs);
            if (isSpan) isTimed = false;

            starts.push(s);
            ends.push(e);
            timed.push(isTimed);
            spanning.push(isSpan);

            ev.key = keyFor(ev);
            ev.conflicts = [];
            ev.clusterId = -1;
            ev.overlapCount = 1;
            ev.overlapIndex = 0;
            ev.overlapsNext = false;
            ev.overlapsPrev = false;
            ev.blockStart = i;
            ev.blockEnd = i;
            ev.spanLanes = [];
            out.push(ev);
        }

        // Sweep in start order. The backend already sorts by start, but the
        // sort keeps the result right if a caller ever passes something else.
        let order = [];
        for (let i = 0; i < n; i++) {
            if (timed[i]) order.push(i);
        }
        order.sort(function(a, b) { return (starts[a] - starts[b]) || (a - b); });

        for (let a = 0; a < order.length; a++) {
            let i = order[a];
            for (let b = a + 1; b < order.length; b++) {
                let j = order[b];
                if (starts[j] >= ends[i]) break;
                out[i].conflicts.push(j);
                out[j].conflicts.push(i);
            }
        }

        // Clusters: runs of chained overlaps. They drive the stacked layout,
        // while `conflicts` (pairwise) drives the choice itself, so attending
        // the first of three chained events never silently skips the third.
        let cluster = [];
        let clusterEnd = -Infinity;
        let clusterId = 0;
        function closeCluster() {
            if (cluster.length > 1) {
                for (let k = 0; k < cluster.length; k++) {
                    out[cluster[k]].clusterId = clusterId;
                    out[cluster[k]].overlapCount = cluster.length;
                    out[cluster[k]].overlapIndex = k;
                }
                clusterId++;
            }
            cluster = [];
            clusterEnd = -Infinity;
        }
        for (let a = 0; a < order.length; a++) {
            let i = order[a];
            if (cluster.length > 0 && starts[i] < clusterEnd) {
                cluster.push(i);
            } else {
                closeCluster();
                cluster.push(i);
            }
            if (ends[i] > clusterEnd) clusterEnd = ends[i];
        }
        closeCluster();

        for (let i = 0; i + 1 < n; i++) {
            let cur = out[i];
            let next = out[i + 1];
            if (cur.clusterId >= 0 && cur.clusterId === next.clusterId
                    && cur.sectionTitle === next.sectionTitle) {
                cur.overlapsNext = true;
                next.overlapsPrev = true;
            }
        }

        // A block is a run of cards drawn stacked. The aura is drawn around
        // the block as a whole, so every card needs to know its extent.
        let blockStart = 0;
        for (let i = 0; i < n; i++) {
            if (!out[i].overlapsPrev) blockStart = i;
            out[i].blockStart = blockStart;
        }
        let blockEnd = n - 1;
        for (let i = n - 1; i >= 0; i--) {
            if (!out[i].overlapsNext) blockEnd = i;
            out[i].blockEnd = blockEnd;
        }

        // Spans run from their own card down to the last card that starts
        // before they end, each in the first gutter lane free by then.
        let laneEnds = [];
        for (let i = 0; i < n; i++) {
            if (!spanning[i]) continue;
            let last = i;
            for (let k = i + 1; k < n && starts[k] < ends[i]; k++) last = k;
            if (last === i) continue;
            let lane = 0;
            while (lane < laneEnds.length && laneEnds[lane] >= i) lane++;
            laneEnds[lane] = last;
            for (let k = i; k <= last; k++) {
                out[k].spanLanes.push({
                    lane: lane,
                    color: out[i].calendar_color,
                    head: k === i,
                    tail: k === last,
                    past: !!out[i].isPast
                });
            }
        }
        return out;
    }

    function isAttending(ev) {
        return !!ev && decisions[keyFor(ev)] !== undefined;
    }

    // Skipped: not attending, and overlapping an event that is attended.
    function isSkipped(evs, i) {
        let ev = evs ? evs[i] : null;
        if (!ev || !ev.conflicts || ev.conflicts.length === 0) return false;
        if (decisions[ev.key] !== undefined) return false;
        for (let c = 0; c < ev.conflicts.length; c++) {
            if (decisions[evs[ev.conflicts[c]].key] !== undefined) return true;
        }
        return false;
    }

    // Unresolved: still overlapping another event that is not skipped. An
    // attended event is unresolved too when a new event lands on top of it.
    // Events that are over (isPast, set by the widget's list) are history:
    // they neither have nor cause a clash.
    function hasLiveConflict(evs, i) {
        let ev = evs ? evs[i] : null;
        if (!ev || ev.isPast || !ev.conflicts || ev.conflicts.length === 0) return false;
        if (isSkipped(evs, i)) return false;
        for (let c = 0; c < ev.conflicts.length; c++) {
            let j = ev.conflicts[c];
            if (!evs[j].isPast && !isSkipped(evs, j)) return true;
        }
        return false;
    }

    // True when any card drawn in the same stack as `evs[i]` is unresolved.
    // The aura goes around the whole stack, so it is on for all of them or none.
    function blockHasLiveConflict(evs, i) {
        let ev = evs ? evs[i] : null;
        if (!ev) return false;
        for (let k = ev.blockStart; k <= ev.blockEnd; k++) {
            if (hasLiveConflict(evs, k)) return true;
        }
        return false;
    }

    // Attend `evs[i]`. Anything it overlaps loses its own attend mark, since
    // the user cannot be in both, and becomes skipped by derivation.
    function attend(evs, i) {
        let ev = evs[i];
        if (!ev) return;
        let next = Object.assign({}, decisions);
        for (let c = 0; c < ev.conflicts.length; c++) {
            delete next[evs[ev.conflicts[c]].key];
        }
        next[ev.key] = ev.end || ev.start || "";
        commit(next);
    }

    // Forget the choice for `ev`, which flags the conflict again.
    function clear(ev) {
        if (!ev) return;
        let next = Object.assign({}, decisions);
        delete next[keyFor(ev)];
        commit(next);
    }

    function commit(next) {
        let cutoff = Date.now() - 24 * 60 * 60 * 1000;
        for (let k in next) {
            let until = new Date(next[k]).getTime();
            if (!isNaN(until) && until < cutoff) delete next[k];
        }
        decisions = next;
        saver.save(JSON.stringify(next));
    }

    // Seeds an empty file on first run, so the poll below has something to
    // read instead of logging a missing-file warning every second.
    Process {
        running: true
        command: ["sh", "-c", "d=\"$HOME/.cache/waylandar\"; mkdir -p \"$d\"; [ -f \"$d/attendance.json\" ] || printf '{}' > \"$d/attendance.json\""]
    }

    FileView {
        id: store
        path: root.filePath

        onTextChanged: {
            let content = text();
            if (content.trim() === "") return;
            try {
                let parsed = JSON.parse(content);
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    root.decisions = parsed;
                }
            } catch (e) {}
        }
    }

    // Polled like the other cache files, so a choice made in the dashboard
    // shows up in the widget (and on every other monitor) within a second.
    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: store.reload()
    }

    // Written through a shell the same way selected_cals.json is, so it works
    // on every Quickshell version this project has run on. The payload goes in
    // as an argument, never interpolated, and the file is swapped in whole so a
    // reader polling at the wrong moment never sees half a JSON document.
    Process {
        id: saver
        property string pending: ""
        property bool dirty: false

        function save(payload) {
            pending = payload;
            dirty = true;
            flush();
        }

        function flush() {
            if (running || !dirty) return;
            dirty = false;
            command = [
                "sh", "-c",
                "d=\"$HOME/.cache/waylandar\" && mkdir -p \"$d\" && printf '%s' \"$1\" > \"$d/attendance.json.tmp\" && mv -f \"$d/attendance.json.tmp\" \"$d/attendance.json\"",
                "sh", pending
            ];
            running = true;
        }

        onExited: flush()
    }
}
