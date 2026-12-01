import QtQuick
import ".."

ListView {
    id: list
    property var events: []

    // The same events, each told which others it overlaps. Rebuilt only when
    // the events change; attendance choices are read live by the delegates.
    // In infinite mode the array also carries, as `sections`, the month banner
    // and past state of every day, so section headers read them from the same
    // array the view is laid out from and never lag behind it.
    property var annotatedEvents: withSectionInfo(Attendance.annotate(events))

    // The model is handed over explicitly rather than bound, so `swapping`
    // brackets the hand-over exactly. The view moves contentY while it swaps
    // models, and that movement must not be mistaken for the reader scrolling.
    // An assignment the view treats as no change (identical events, as most
    // minute refreshes are) simply clears the flag again.
    property bool swapping: false

    function adoptModel() {
        swapping = true;
        model = annotatedEvents;
        swapping = false;
        restoreView();
    }

    onAnnotatedEventsChanged: adoptModel()

    spacing: 12
    clip: true

    // No highlight and no arrow-key stepping: the current item is never shown,
    // and stepping it would scroll the view behind the reader's back.
    highlightFollowsCurrentItem: false
    keyNavigationEnabled: false

    // Overlapping cards are fanned to the right by this much each, capped so
    // a crowded hour does not squeeze its cards too narrow.
    readonly property int fanStep: 10
    readonly property int fanMax: 30

    // All-day events, and timed ones lasting a day or more, are drawn as a
    // line in a gutter left of the cards, from their own card down past the
    // events they cover, in their calendar's colour. Each concurrent span gets
    // a lane. Only cards with a line beside them give up room for the gutter,
    // and only as much as their outermost lane needs; the rest keep the full
    // width.
    readonly property int spanLaneStep: 8
    readonly property int spanLineWidth: 3

    // Room for the given lanes, or none without any.
    function gutterFor(lanes, skipHeads) {
        let widest = -1;
        for (let k = 0; lanes && k < lanes.length; k++) {
            if (skipHeads && lanes[k].head) continue;
            widest = Math.max(widest, lanes[k].lane);
        }
        return widest < 0 ? 0 : (widest + 1) * spanLaneStep + 4;
    }

    // A day header steps aside for the lines that run through it: those
    // beside its first card that started on an earlier card.
    function sectionGutter(title) {
        for (let i = 0; annotatedEvents && i < annotatedEvents.length; i++) {
            if (annotatedEvents[i].sectionTitle === title) return gutterFor(annotatedEvents[i].spanLanes, true);
        }
        return 0;
    }

    // Later days can be faded so today and tomorrow carry the eye. The widget
    // turns this on; the dashboard, which also browses other months, does not.
    property bool fadeLaterDays: false

    // 0 for today, 1 for tomorrow, 2 for any other day. Cards and section
    // headers are sized and lit by it.
    function tierFor(sectionTitle) {
        if (sectionTitle === "Today") return 0;
        if (sectionTitle === "Tomorrow") return 1;
        return 2;
    }

    // The expanded card, by event key rather than index, so it stays the same
    // card when months are added above it.
    property string expandedKey: ""
    property string errorMessage: ""
    property bool isSyncing: false
    property string timeFormat: "12h"

    // The Edit button of an expanded card. Offered only on events the owner
    // marked `editable`, so a list that never does (the dashboard) has none.
    signal editRequested(var event)

    // ── Infinite scrolling ──────────────────────────────────────────────────
    // Turned on by the widget. The owner supplies the events of a window of
    // whole months, firstMonth to lastMonth, each carrying monthIndex,
    // dayTime, startTime and isPast, and grows the window when monthsWanted
    // asks. The list keeps what the reader is looking at in place while months
    // are added above or below, opens each month with a banner, and pages
    // between month starts with Page Up and Page Down; Home goes to today, the
    // arrow keys step by event (Up, Down) and by day (Left, Right).
    // A month index is year * 12 + month, months counted from 0.
    property bool infinite: false
    property int firstMonth: 0
    property int lastMonth: 0
    property int currentMonth: 0
    property real todayStart: 0
    property var loadedMonths: ({})
    property bool loadingBefore: false
    property bool loadingAfter: false
    property bool pointerInside: false
    signal monthsWanted(int first, int last)

    // Left scrolled away for this long, without the pointer over it, the list
    // goes back to today, so a glance at the widget shows the day ahead.
    property int idleReturnMs: 5 * 60 * 1000

    readonly property int bannerHeight: 40
    // How far past the loaded months the list may reach on its own, and how
    // many empty months in a row it fetches before waiting for the reader.
    readonly property int reachMonths: 120
    readonly property int emptyRunLimit: 3

    // What the reader is looking at: the first card whose top is in view, and
    // how far below the top of the view it sits. Restored after every model
    // change, which otherwise sends a ListView back to its first item.
    property string anchorKey: ""
    property real anchorTime: 0
    property real anchorOffset: 0
    property bool positioning: false
    property real lastContentY: 0
    property bool userScrolledUp: false
    property real lastInteraction: 0

    // A month jump waiting for that month to load, and which way it was going.
    property int pendingMonth: -1
    property int pendingDirection: 1

    // Where today is relative to the view: 0 while it is in view, -1 when the
    // reader has scrolled past it (today is above), 1 when they are looking at
    // the past (today is below). Drives the "Today" button over the list.
    property int todayDirection: 0

    focus: infinite

    function monthStartTime(m) {
        return new Date(Math.floor(m / 12), m % 12, 1).getTime();
    }

    function monthLabel(m) {
        return new Date(Math.floor(m / 12), m % 12, 1).toLocaleDateString(Qt.locale("en_US"), "MMMM yyyy");
    }

    function withSectionInfo(evs) {
        if (!infinite) return evs;
        let sections = {};
        let counts = {};
        for (let i = 0; i < evs.length; i++) {
            let ev = evs[i];
            counts[ev.monthIndex] = (counts[ev.monthIndex] || 0) + 1;
            if (sections[ev.sectionTitle] !== undefined) continue;
            let opensMonth = i === 0 || evs[i - 1].monthIndex !== ev.monthIndex;
            sections[ev.sectionTitle] = {
                banner: opensMonth ? monthLabel(ev.monthIndex) : "",
                past: ev.dayTime < todayStart
            };
        }
        evs.sections = sections;
        evs.monthCounts = counts;
        return evs;
    }

    function sectionMeta(title) {
        let sections = annotatedEvents ? annotatedEvents.sections : undefined;
        return (sections && sections[title]) || { banner: "", past: false };
    }

    // Header height above item i when it opens a day, from the array itself.
    function sectionHeightAt(i) {
        let ev = annotatedEvents[i];
        let h = tierFor(ev.sectionTitle) === 0 ? 44 : 35;
        if (infinite && (i === 0 || annotatedEvents[i - 1].monthIndex !== ev.monthIndex)) h += bannerHeight;
        return h;
    }

    function opensSection(i) {
        return i === 0 || annotatedEvents[i - 1].sectionTitle !== annotatedEvents[i].sectionTitle;
    }

    function indexOfKey(key) {
        for (let i = 0; i < annotatedEvents.length; i++) {
            if (annotatedEvents[i].key === key) return i;
        }
        return -1;
    }

    // The first card whose top edge is in view.
    function topIndex() {
        for (let dy = 0; dy < Math.max(height, 1); dy += 6) {
            let i = indexAt(width / 2, contentY + dy);
            if (i < 0) continue;
            let it = itemAtIndex(i);
            if (it && it.y < contentY - 2 && i + 1 < count) return i + 1;
            return i;
        }
        return -1;
    }

    // The last card whose top edge is in view.
    function lastVisibleIndex() {
        for (let dy = Math.max(height, 1) - 1; dy >= 0; dy -= 6) {
            let i = indexAt(width / 2, contentY + dy);
            if (i >= 0) return i;
        }
        return -1;
    }

    function recordAnchor() {
        let i = topIndex();
        let it = i >= 0 ? itemAtIndex(i) : null;
        if (!it) return false;
        anchorKey = annotatedEvents[i].key;
        anchorTime = annotatedEvents[i].startTime || 0;
        anchorOffset = it.y - contentY;
        updateTodayDirection(i);
        return true;
    }

    // Today counts as in view while any of its cards are, or while the top
    // card is still on today's day, so scrolling within today never shows the
    // button. With nothing on today, the first day after it stands in.
    function updateTodayDirection(top) {
        let dir = 0;
        let t = todayIndex();
        if (infinite && t >= 0 && top >= 0) {
            if (t < top && annotatedEvents[top].dayTime > annotatedEvents[t].dayTime) {
                dir = -1;
            } else if (t > lastVisibleIndex()) {
                dir = 1;
            }
        }
        if (dir !== todayDirection) todayDirection = dir;
    }

    // Puts item i `offset` pixels below the top of the view.
    function placeIndex(i, offset) {
        positioning = true;
        positionViewAtIndex(i, ListView.Beginning);
        let it = itemAtIndex(i);
        if (it) {
            let maxY = Math.max(originY, originY + contentHeight - height);
            contentY = Math.max(originY, Math.min(it.y - offset, maxY));
        }
        lastContentY = contentY;
        positioning = false;
        // Items can still be on their way right after a jump; try once more.
        if (!recordAnchor()) Qt.callLater(recordAnchor);
        return it !== null;
    }

    // Puts item i at the top with its day header, and month banner, above it.
    function placeAtSection(i) {
        return placeIndex(i, opensSection(i) ? sectionHeightAt(i) : 6);
    }

    function restoreView() {
        if (!infinite) return;
        if (count === 0) {
            todayDirection = 0;
            return;
        }
        if (pendingMonth >= 0 && loadedMonths[pendingMonth]) {
            resolvePending();
            return;
        }
        if (anchorKey === "") {
            goToday();
            return;
        }
        let i = indexOfKey(anchorKey);
        if (i < 0) {
            // The event went away, or was edited: hold the same moment instead.
            for (let k = 0; k < annotatedEvents.length; k++) {
                if (annotatedEvents[k].startTime >= anchorTime) { i = k; break; }
            }
            if (i < 0) i = count - 1;
        }
        if (!placeIndex(i, anchorOffset)) Qt.callLater(restoreView);
    }

    // Today's place in the list: its first event, or failing that the first
    // event after it, or the last event. Deliberately by date only: a long
    // event that began weeks ago and is still running must not pull "today"
    // back to the day it started.
    function todayIndex() {
        for (let k = 0; k < annotatedEvents.length; k++) {
            if (annotatedEvents[k].dayTime >= todayStart) return k;
        }
        return annotatedEvents.length - 1;
    }

    function goToday() {
        if (!infinite) return;
        pendingMonth = -1;
        if (count === 0) return;
        placeAtSection(todayIndex());
    }

    // The month of the card at the top of the view.
    function topMonth() {
        let i = topIndex();
        return i >= 0 ? annotatedEvents[i].monthIndex : currentMonth;
    }

    function jumpMonths(delta) {
        if (!infinite) return;
        lastInteraction = Date.now();
        jumpToMonth(topMonth() + delta, delta < 0 ? -1 : 1);
    }

    // Shows the start of month m. A month with no events is passed over in
    // the direction of travel, so paging never stalls on an empty month.
    function jumpToMonth(m, direction) {
        let counts = annotatedEvents.monthCounts || {};
        for (let guard = 0; guard < 24; guard++) {
            if (loadedMonths[m] && !counts[m] && m > currentMonth - reachMonths && m < currentMonth + reachMonths) {
                m += direction;
                continue;
            }
            break;
        }
        let first = Math.min(firstMonth, m);
        let last = Math.max(lastMonth, m + 1);
        if (first !== firstMonth || last !== lastMonth) monthsWanted(first, last);
        if (!loadedMonths[m]) {
            pendingMonth = m;
            pendingDirection = direction;
            return;
        }
        pendingMonth = -1;
        let start = monthStartTime(m);
        for (let k = 0; k < annotatedEvents.length; k++) {
            if (annotatedEvents[k].dayTime >= start) {
                placeAtSection(k);
                return;
            }
        }
        if (count > 0) placeAtSection(count - 1);
    }

    function resolvePending() {
        if (pendingMonth < 0 || !loadedMonths[pendingMonth]) return;
        let m = pendingMonth;
        pendingMonth = -1;
        jumpToMonth(m, pendingDirection);
    }

    // Consecutive loaded months without events, from `from` in steps of `step`.
    function emptyRun(from, step) {
        let counts = annotatedEvents.monthCounts || {};
        let n = 0;
        for (let m = from; n < emptyRunLimit && loadedMonths[m] && !counts[m]; m += step) n++;
        return n;
    }

    // Asks for another month when the reader nears either end. Upwards only
    // once they have scrolled up themselves, so opening the widget does not
    // fetch the past nobody asked for.
    function checkEdges() {
        if (!infinite || positioning) return;
        let nearEnd = contentY + height >= originY + contentHeight - height * 0.75;
        let nearTop = contentY <= originY + height * 0.25;
        if (nearEnd && !loadingAfter && lastMonth < currentMonth + reachMonths
                && emptyRun(lastMonth, -1) < emptyRunLimit) {
            monthsWanted(firstMonth, lastMonth + 1);
        }
        if (nearTop && userScrolledUp && !loadingBefore && firstMonth > currentMonth - reachMonths
                && emptyRun(firstMonth, 1) < emptyRunLimit) {
            monthsWanted(firstMonth - 1, lastMonth);
        }
    }

    // Events already there when the list is created arrive before the view can
    // lay them out, so the first placement waits for completion.
    Component.onCompleted: {
        swapping = true;
        model = annotatedEvents;
        swapping = false;
        if (infinite) Qt.callLater(restoreView);
    }
    onLoadedMonthsChanged: if (pendingMonth >= 0) Qt.callLater(resolvePending)

    // Never read `model` here, nor the view's items: the view moves contentY
    // while it is swapping models, and touching the half-swapped model from
    // this handler crashes Qt. `swapping` is true for exactly that window.
    onContentYChanged: {
        if (!infinite || positioning || swapping) return;
        if (contentY < lastContentY - 1) userScrolledUp = true;
        lastContentY = contentY;
        lastInteraction = Date.now();
        recordAnchor();
        edgeTimer.restart();
    }
    onContentHeightChanged: if (infinite) edgeTimer.restart()
    onHeightChanged: if (infinite) edgeTimer.restart()
    onLoadingAfterChanged: if (infinite) edgeTimer.restart()
    onLoadingBeforeChanged: if (infinite) edgeTimer.restart()

    // Up and Down step one event; Left and Right one day. At the end of what
    // is loaded they ask for the next month, and the following press goes on.
    function stepEvents(delta) {
        lastInteraction = Date.now();
        let top = topIndex();
        if (top < 0) return;
        let i = top + delta;
        if (i < 0) {
            userScrolledUp = true;
            monthsWanted(firstMonth - 1, lastMonth);
        } else if (i >= count) {
            monthsWanted(firstMonth, lastMonth + 1);
        } else {
            placeAtSection(i);
        }
        edgeTimer.restart();
    }

    function stepDays(delta) {
        lastInteraction = Date.now();
        let top = topIndex();
        if (top < 0) return;
        let day = annotatedEvents[top].dayTime;
        if (delta > 0) {
            let k = top + 1;
            while (k < count && annotatedEvents[k].dayTime <= day) k++;
            if (k < count) placeAtSection(k);
            else monthsWanted(firstMonth, lastMonth + 1);
        } else {
            let k = top - 1;
            while (k >= 0 && annotatedEvents[k].dayTime >= day) k--;
            if (k < 0) {
                userScrolledUp = true;
                monthsWanted(firstMonth - 1, lastMonth);
            } else {
                let prevDay = annotatedEvents[k].dayTime;
                while (k > 0 && annotatedEvents[k - 1].dayTime === prevDay) k--;
                placeAtSection(k);
            }
        }
        edgeTimer.restart();
    }

    Keys.enabled: infinite
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Down) {
            stepEvents(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Up) {
            stepEvents(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Right) {
            stepDays(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Left) {
            stepDays(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_PageDown) {
            jumpMonths(1);
            event.accepted = true;
        } else if (event.key === Qt.Key_PageUp) {
            jumpMonths(-1);
            event.accepted = true;
        } else if (event.key === Qt.Key_Home) {
            lastInteraction = Date.now();
            goToday();
            event.accepted = true;
        }
    }

    Timer {
        id: edgeTimer
        interval: 150
        onTriggered: list.checkEdges()
    }

    Timer {
        interval: 60000
        repeat: true
        running: list.infinite
        onTriggered: {
            if (list.pointerInside || Date.now() - list.lastInteraction < list.idleReturnMs) return;
            list.goToday();
        }
    }

    delegate: Item {
        id: row
        width: ListView.view.width
        height: card.height

        // Later cards in a stack paint over the foot of earlier ones, whatever
        // order the view happened to create them in.
        z: index

        readonly property var ev: modelData
        readonly property real gutter: list.gutterFor(ev.spanLanes, false)
        // The room between this card and the one before, day header included,
        // which a span line passing through has to bridge.
        readonly property real gapAbove: list.spacing + (list.opensSection(index) ? list.sectionHeightAt(index) : 0)

        Repeater {
            model: row.ev.spanLanes

            Item {
                id: span
                required property var modelData
                readonly property real lineX: modelData.lane * list.spanLaneStep
                readonly property real midY: card.rowHeight / 2
                readonly property real lineTop: modelData.head ? midY : -row.gapAbove
                readonly property real lineBottom: modelData.tail ? card.rowHeight - 10 : row.height
                readonly property color lineColor: EventColors.resolve(modelData.color, Theme.tertiary)
                opacity: modelData.past ? 0.4 : (card.quiet ? 0.7 : 0.9)

                Rectangle {
                    x: span.lineX
                    y: span.lineTop
                    width: list.spanLineWidth
                    height: Math.max(0, span.lineBottom - span.lineTop)
                    color: span.lineColor
                }

                // Where the span starts, the line leaves its card sideways.
                Rectangle {
                    visible: span.modelData.head
                    x: span.lineX
                    y: span.midY - list.spanLineWidth / 2
                    width: row.gutter - span.lineX
                    height: list.spanLineWidth
                    color: span.lineColor
                }

                // A round cap where it ends.
                Rectangle {
                    visible: span.modelData.tail
                    x: span.lineX
                    y: span.lineBottom - width / 2
                    width: list.spanLineWidth
                    height: width
                    radius: width / 2
                    color: span.lineColor
                }
            }
        }

        CalendarCard {
            id: card
            x: row.gutter
            width: row.width - row.gutter
            eventData: row.ev
            timeFormat: list.timeFormat
            viewSpacing: list.spacing

            inStack: row.ev.overlapCount > 1
            overlapsNext: row.ev.overlapsNext
            frameTop: !row.ev.overlapsPrev
            frameBottom: !row.ev.overlapsNext
            fanOffset: inStack ? row.ev.overlapIndex * Math.min(list.fanStep, list.fanMax / (row.ev.overlapCount - 1)) : 0
            fanTotal: inStack ? (row.ev.overlapCount - 1) * Math.min(list.fanStep, list.fanMax / (row.ev.overlapCount - 1)) : 0

            tier: list.tierFor(row.ev.sectionTitle)
            quiet: list.fadeLaterDays && tier === 2
            past: !!row.ev.isPast

            attending: Attendance.isAttending(row.ev)
            skipped: Attendance.isSkipped(list.annotatedEvents, index)
            liveConflict: Attendance.hasLiveConflict(list.annotatedEvents, index)
            blockLive: Attendance.blockHasLiveConflict(list.annotatedEvents, index)

            // Pass down the expansion state
            isExpanded: list.expandedKey !== "" && list.expandedKey === row.ev.key

            onToggleExpand: {
                list.lastInteraction = Date.now();
                list.expandedKey = list.expandedKey === row.ev.key ? "" : row.ev.key;
            }

            editable: row.ev.editable === true
            onEditRequested: {
                list.lastInteraction = Date.now();
                list.editRequested(row.ev);
            }

            onAttendRequested: {
                list.lastInteraction = Date.now();
                if (attending) {
                    Attendance.clear(row.ev);
                } else {
                    Attendance.attend(list.annotatedEvents, index);
                }
            }
        }
    }

    Text {
        visible: events.length === 0 && !isSyncing && errorMessage === ""
        text: "Your schedule is clear!"
        font.pixelSize: Fonts.px(14)
        font.family: Fonts.family
        font.italic: true
        color: Theme.colorOnSurfaceVariant
        anchors.centerIn: parent
    }

    header: Column {
        width: ListView.view.width

        Item {
            width: parent.width
            height: visible ? 30 : 0
            visible: list.infinite && list.loadingBefore

            Text {
                anchors.centerIn: parent
                text: "Loading " + list.monthLabel(list.firstMonth) + "…"
                font.pixelSize: Fonts.px(11)
                font.family: Fonts.family
                font.italic: true
                color: Theme.colorOnSurfaceVariant
            }
        }

        Item {
            width: parent.width
            height: visible ? implicitHeight : 0
            visible: errorMessage !== "" && events.length > 0 && !isSyncing
            implicitHeight: warningText.implicitHeight + 20
        
            Rectangle {
                anchors.fill: parent
                anchors.bottomMargin: 8
                color: Theme.surface
                border.color: Theme.error
                border.width: 1
                radius: 12
            
                Text {
                    id: warningIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "⚠️"
                    font.pixelSize: Fonts.px(14)
                }
            
                Text {
                    id: warningText
                    anchors.left: warningIcon.right
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Sync Alert:\n" + errorMessage
                    font.pixelSize: Fonts.px(11)
                    font.family: Fonts.family
                    color: Theme.colorOnSurface
                    wrapMode: Text.WrapAnywhere
                }
            }
        }
    }

    footer: Item {
        width: ListView.view.width
        height: list.infinite ? 48 : 0

        Text {
            anchors.centerIn: parent
            visible: list.infinite && list.loadingAfter
            text: "Loading " + list.monthLabel(list.lastMonth) + "…"
            font.pixelSize: Fonts.px(11)
            font.family: Fonts.family
            font.italic: true
            color: Theme.colorOnSurfaceVariant
        }
    }

    Flickable {
        anchors.fill: parent
        anchors.margins: 10
        visible: errorMessage !== "" && events.length === 0 && !isSyncing
        contentWidth: width
        contentHeight: errorText.implicitHeight
        clip: true
        
        Text {
            id: errorText
            width: parent.width
            text: errorMessage
            font.pixelSize: Fonts.px(12)
            font.family: Fonts.family
            color: Theme.colorOnBackground
            wrapMode: Text.WrapAnywhere
            horizontalAlignment: Text.AlignHCenter
        }
    }

    section.property: "sectionTitle"
    section.criteria: ViewSection.FullString
    section.delegate: Item {
        width: ListView.view.width
        readonly property int tier: list.tierFor(section)
        readonly property bool quiet: list.fadeLaterDays && tier === 2
        readonly property var meta: list.sectionMeta(section)
        readonly property real gutter: list.sectionGutter(section)
        readonly property int dayHeight: tier === 0 ? 44 : 35
        height: dayHeight + (meta.banner !== "" ? list.bannerHeight : 0)

        // The month's name where a new month starts, so a long scroll keeps
        // its bearings.
        Item {
            visible: meta.banner !== ""
            width: parent.width
            height: list.bannerHeight
            opacity: meta.past ? 0.6 : 1.0

            Text {
                id: bannerLabel
                anchors.left: parent.left
                anchors.leftMargin: gutter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 6
                text: meta.banner
                font.pixelSize: Fonts.px(16)
                font.bold: true
                font.family: Fonts.headerFamily
                color: Theme.colorOnBackground
            }

            Rectangle {
                anchors.left: bannerLabel.right
                anchors.leftMargin: 10
                anchors.right: parent.right
                anchors.verticalCenter: bannerLabel.verticalCenter
                height: 1
                color: Theme.outline
            }
        }

        Item {
            width: parent.width
            height: dayHeight
            anchors.bottom: parent.bottom
            opacity: meta.past ? 0.55 : (quiet ? 0.75 : 1.0)

            Row {
                x: gutter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: tier === 0 ? 10 : 8
                spacing: 8

                Text {
                    id: sectionLabel
                    text: section
                    font.pixelSize: Fonts.px(tier === 0 ? 17 : tier === 1 ? 14 : 13)
                    font.bold: true
                    font.family: tier === 0 ? Fonts.headerFamily : Fonts.family
                    color: Theme.primary
                }

                // "Today" and "Tomorrow" also say which date that is.
                Text {
                    anchors.baseline: sectionLabel.baseline
                    visible: tier < 2
                    text: {
                        let d = new Date();
                        if (tier === 1) d.setDate(d.getDate() + 1);
                        return d.toLocaleDateString(Qt.locale("en_US"), "ddd, MMM d");
                    }
                    font.pixelSize: Fonts.px(tier === 0 ? 12 : 11)
                    font.family: Fonts.family
                    color: Theme.colorOnSurfaceVariant
                }
            }

            // The rule under the header takes the day's colour as well.
            Rectangle {
                anchors.bottom: parent.bottom
                x: gutter
                width: parent.width - gutter
                height: tier === 0 ? 2 : 1
                color: tier === 0 ? Qt.alpha(Theme.primary, 0.45)
                     : tier === 1 ? Qt.alpha(Theme.tertiary, 0.5)
                     : Theme.outlineVariant
            }
        }
    }
}
