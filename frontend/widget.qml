import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "components" as Components

ShellRoot {
    id: shellRoot
    property var allRawEvents: []
    property var allRawCalendars: []
    property var currentTime: new Date()
    
    property int calendarCount: {
        let count = 0;
        if (Object.keys(selectedCalendarIds).length > 0) {
            for (let i=0; i<allRawCalendars.length; i++) {
                if (selectedCalendarIds[allRawCalendars[i].id]) count++;
            }
        } else {
            for (let i=0; i<allRawCalendars.length; i++) {
                if (allRawCalendars[i].selected) count++;
            }
        }
        return count > 0 ? count : allRawCalendars.length;
    }

    property var calendarEvents: {
        let filtered = [];
        let now = currentTime;
        let todayStr = now.toDateString();
        let tomorrow = new Date(now);
        tomorrow.setDate(tomorrow.getDate() + 1);
        let tomorrowStr = tomorrow.toDateString();

        for (let i = 0; i < allRawEvents.length; i++) {
            if (!allRawEvents[i].notified_for) {
                allRawEvents[i].notified_for = [];
            }
            let ev = Object.assign({}, allRawEvents[i]);
            ev.notified_for = allRawEvents[i].notified_for;
            
            if (ev.calendar_id && Object.keys(selectedCalendarIds).length > 0 && !selectedCalendarIds[ev.calendar_id]) {
                continue;
            }
            
            if (ev.account_id && enabledAccountIds[ev.account_id] !== true) {
                continue;
            }
            
            let isAllDay = ev.start.length === 10;
            let d = new Date(ev.start);
            
            if (isAllDay) {
                let parts = ev.start.split('-');
                d = new Date(parts[0], parts[1] - 1, parts[2], 0, 0, 0);
            }
            
            let endD = ev.end ? new Date(ev.end) : d;
            if (ev.end && ev.end.length === 10) {
                let parts = ev.end.split('-');
                endD = new Date(parts[0], parts[1] - 1, parts[2], 23, 59, 59);
            }
            
            if (d < now && endD < now) {
                continue;
            }
            
            let dStr = d.toDateString();
            if (dStr === todayStr) {
                ev.sectionTitle = "Today";
            } else if (dStr === tomorrowStr) {
                ev.sectionTitle = "Tomorrow";
            } else {
                ev.sectionTitle = d.toLocaleDateString(Qt.locale("en_US"), "dddd, MMM d");
            }

            applyDefaultReminder(ev);
            filtered.push(ev);
        }
        return filtered;
    }

    property string authError: ""
    property var selectedCalendarIds: ({})
    property var enabledAccountIds: ({})

    // Adding events is Nextcloud-only, so the dialog is offered the calendars
    // belonging to enabled Nextcloud accounts and nothing else; of those, only
    // the ones the server lets the user write to (no WebCal subscriptions or
    // birthday calendar). Caches from before the flag existed count as writable.
    property var nextcloudAccountIds: ({})
    // One {name, url} per enabled Nextcloud account, pointing at the Calendar
    // app on that server. Shown as a small footer link under the list.
    property var nextcloudWebLinks: []

    // "https://host/remote.php/dav" -> "https://host/index.php/apps/calendar/"
    // The index.php form works whether or not the server has pretty URLs on.
    function nextcloudCalendarUrl(davUrl) {
        let m = String(davUrl || "").match(/^(https?:\/\/[^\/]+)(\/.*?)?\/remote\.php(\/|$)/i);
        if (m) {
            return m[1] + (m[2] || "") + "/index.php/apps/calendar/";
        }
        let origin = String(davUrl || "").match(/^(https?:\/\/[^\/]+)/i);
        return origin ? origin[1] + "/index.php/apps/calendar/" : "";
    }
    property var nextcloudCalendars: {
        let out = [];
        for (let i = 0; i < allRawCalendars.length; i++) {
            let cal = allRawCalendars[i];
            if (cal.account_id && nextcloudAccountIds[cal.account_id] && cal.writable !== false) {
                out.push(cal);
            }
        }
        return out;
    }
    // The same calendars by id. Their events, when the server gave them a
    // UID, get an Edit button.
    readonly property var editableCalendarIds: {
        let out = {};
        for (let i = 0; i < nextcloudCalendars.length; i++) out[nextcloudCalendars[i].id] = true;
        return out;
    }
    property int syncInterval: 60
    property int minutesUntilSync: 60

    property string displayMode: "all"
    property int targetScreenIndex: 0
    property string targetScreenName: ""
    property string timeFormat: "12h"

    // Fraction of each screen's height the widget occupies. The gap above and
    // below is derived from it per screen, so monitors of different sizes show
    // the widget at the same relative height (and a different number of events).
    property real widgetHeightRatio: 0.9

    // Minutes before start at which an event with no reminder of its own
    // rings, or -1 for never. Set by default_reminder_minutes in config.json;
    // off unless set, since ICS feeds are often full of events nobody wants
    // to be reminded of.
    property int defaultReminderMinutes: -1

    // Gives a listed event the default reminder when it has none. Called on
    // the copies the widget lists, so only events in the Upcoming Schedule
    // (calendars shown, accounts enabled) ever get it. All-day events are
    // left alone: minutes before midnight would ring the evening before.
    function applyDefaultReminder(ev) {
        if (defaultReminderMinutes < 0 || ev.start.length === 10) return;
        if (ev.reminders && ev.reminders.length > 0) return;
        ev.reminders = [defaultReminderMinutes];
        ev.reminderIsDefault = true;
    }

    // When true the widget is raised from the desktop to the Top layer, above
    // ordinary windows, so it stays readable while working in another app; on
    // Hyprland it goes to Overlay over a fullscreen window (see RaisedLayer). It
    // takes keyboard focus only while the pointer is over it (see the window's
    // keyboardFocus), so typing keeps going to that app. Flipped from outside
    // through the IpcHandler below, e.g. from a compositor bind:
    //   quickshell ipc -p <path to widget.qml> call widget toggleOnTop
    property bool onTop: false

    // True while the widget is raised only because the New Event form was
    // opened; closing the form then puts it back. Any explicit toggle (Super+T)
    // hands control back to the user and clears it.
    property bool raisedForForm: false

    function raiseForForm() {
        if (!onTop) {
            onTop = true;
            raisedForForm = true;
        }
    }

    function showForm(screen, rightOffset) {
        addEventDialog.screen = screen;
        addEventDialog.rightOffset = rightOffset;
        addEventDialog.busy = false;
        addEventDialog.visible = true;
    }

    function openAddDialog(screen, rightOffset) {
        raiseForForm();
        // Already open on a new event: keep what was typed, it is only
        // raised. Open on an edit, or saving, it is left alone too.
        if (addEventDialog.visible && (addEventDialog.editing === null || saveEventProcess.running))
            return;
        showForm(screen, rightOffset);
        addEventDialog.resetFields();
    }

    // The same form, filled in with an event from the list. Asking to edit
    // the event already open keeps what was typed; another event replaces it.
    function openEditDialog(screen, rightOffset, ev) {
        raiseForForm();
        if (addEventDialog.visible && (saveEventProcess.running
                || (addEventDialog.editing !== null && Attendance.keyFor(addEventDialog.editing) === Attendance.keyFor(ev))))
            return;
        showForm(screen, rightOffset);
        addEventDialog.loadEvent(ev);
    }

    function closeAddDialog() {
        addEventDialog.visible = false;
        if (raisedForForm)
            onTop = false;
        raisedForForm = false;
    }

    IpcHandler {
        target: "widget"

        // The New Event form, when open, follows the widget (see raised).
        // The Month dashboard's Nextcloud account manager runs in its own
        // process, so the toggle is passed on to it; it ignores it while
        // closed, and the call fails quietly when no dashboard is running.
        function toggleOnTop(): bool {
            Quickshell.execDetached(["quickshell", "ipc", "-p", Quickshell.shellPath("dashboard.qml"), "call", "dashboard", "toggleOnTop"]);
            shellRoot.raisedForForm = false;
            shellRoot.onTop = !shellRoot.onTop;
            return shellRoot.onTop;
        }

        function setOnTop(on: bool): void {
            shellRoot.raisedForForm = false;
            shellRoot.onTop = on;
        }

        function isOnTop(): bool {
            return shellRoot.onTop;
        }

        // The same moves as Page Down, Page Up and Home in the list, for
        // binding to keys that work without focusing the widget.
        function nextMonth(): void {
            shellRoot.monthJumpRequested(1);
        }

        function previousMonth(): void {
            shellRoot.monthJumpRequested(-1);
        }

        function today(): void {
            shellRoot.todayRequested();
        }
    }

    // ── Infinite scrolling ──────────────────────────────────────────────────
    // The list covers a window of whole months, firstMonth to lastMonth, that
    // grows when the reader scrolls or pages past either end. The regular sync
    // keeps delivering the current month; every other month is fetched on
    // demand by monthFetcher and kept in extraMonths. Month indices are
    // year * 12 + month, months counted from 0.
    function monthIndexOf(d) {
        return d.getFullYear() * 12 + d.getMonth();
    }

    function monthStartOf(m) {
        return new Date(Math.floor(m / 12), m % 12, 1);
    }

    readonly property int currentMonth: monthIndexOf(currentTime)
    readonly property real todayStart: new Date(currentTime.getFullYear(), currentTime.getMonth(), currentTime.getDate()).getTime()
    property int firstMonth: monthIndexOf(new Date())
    property int lastMonth: monthIndexOf(new Date())
    property var extraMonths: ({})

    signal monthJumpRequested(int delta)
    signal todayRequested()

    readonly property var loadedMonths: {
        let out = {};
        for (let m in extraMonths) out[m] = true;
        out[currentMonth] = true;
        return out;
    }
    readonly property bool loadingBefore: {
        for (let m = firstMonth; m < currentMonth; m++) {
            if (extraMonths[m] === undefined) return true;
        }
        return false;
    }
    readonly property bool loadingAfter: {
        for (let m = currentMonth + 1; m <= lastMonth; m++) {
            if (extraMonths[m] === undefined) return true;
        }
        return false;
    }

    // Every event in the window, past ones included and marked, so the list
    // can be scrolled back as well as forward. Same calendar and account
    // filters as calendarEvents; an event fetched with more than one month is
    // listed once.
    property var timelineEvents: {
        let now = currentTime;
        let loc = Qt.locale("en_US");
        let tomorrowStart = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1).getTime();
        let windowStart = monthStartOf(firstMonth).getTime();
        let windowEnd = monthStartOf(lastMonth + 1).getTime();
        let filterCalendars = Object.keys(selectedCalendarIds).length > 0;

        let sources = [allRawEvents];
        for (let m = firstMonth; m <= lastMonth; m++) {
            if (extraMonths[m]) sources.push(extraMonths[m]);
        }

        let seen = {};
        let out = [];
        for (let s = 0; s < sources.length; s++) {
            let src = sources[s];
            for (let i = 0; i < src.length; i++) {
                let raw = src[i];
                if (!raw || typeof raw.start !== "string") continue;
                if (raw.calendar_id && filterCalendars && !selectedCalendarIds[raw.calendar_id]) continue;
                if (raw.account_id && enabledAccountIds[raw.account_id] !== true) continue;

                let key = Attendance.keyFor(raw);
                if (seen[key]) continue;

                let isAllDay = raw.start.length === 10;
                let d = new Date(raw.start);
                if (isAllDay) {
                    let parts = raw.start.split('-');
                    d = new Date(parts[0], parts[1] - 1, parts[2], 0, 0, 0);
                }
                let t = d.getTime();
                if (isNaN(t) || t < windowStart || t >= windowEnd) continue;

                let endD = raw.end ? new Date(raw.end) : d;
                if (raw.end && raw.end.length === 10) {
                    let parts = raw.end.split('-');
                    endD = new Date(parts[0], parts[1] - 1, parts[2], 23, 59, 59);
                }

                seen[key] = true;
                let ev = Object.assign({}, raw);
                applyDefaultReminder(ev);
                ev.editable = !!raw.uid && editableCalendarIds[raw.calendar_id] === true;
                let day = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
                ev.startTime = t;
                ev.dayTime = day;
                ev.monthIndex = monthIndexOf(d);
                ev.isPast = endD < now;
                if (day === todayStart) {
                    ev.sectionTitle = "Today";
                } else if (day === tomorrowStart) {
                    ev.sectionTitle = "Tomorrow";
                } else {
                    ev.sectionTitle = d.toLocaleDateString(loc, d.getFullYear() === now.getFullYear() ? "dddd, MMM d" : "dddd, MMM d, yyyy");
                }
                out.push(ev);
            }
        }

        // By start; all-day events first within their day.
        out.sort(function(a, b) {
            return (a.startTime - b.startTime) || ((b.start.length === 10) - (a.start.length === 10));
        });
        return out;
    }

    // The list asks for more months as the reader nears either end.
    function wantMonths(first, last) {
        first = Math.max(first, currentMonth - 120);
        last = Math.min(last, currentMonth + 120);
        let changed = false;
        if (first < firstMonth) { firstMonth = first; changed = true; }
        if (last > lastMonth) { lastMonth = last; changed = true; }
        if (changed) ensureMonthsLoaded();
    }

    // Queues every month of the window that has no events yet. The current
    // month is left to the regular sync while one is running.
    function ensureMonthsLoaded() {
        for (let m = firstMonth; m <= lastMonth; m++) {
            if (extraMonths[m] !== undefined || monthFetcher.inFlight[m]) continue;
            if (m === currentMonth && pythonScript.running) continue;
            monthFetcher.enqueue(m, true);
        }
    }

    // The regular sync covers the backend's current month, which it takes in
    // UTC. Its result fills that month here, and every other month already
    // loaded for scrolling is refreshed along with it.
    function adoptMainSync(parsed) {
        let events = Array.isArray(parsed) ? parsed : parsed.events;
        if (!parsed.error && Array.isArray(events)) {
            let now = new Date();
            let m = now.getUTCFullYear() * 12 + now.getUTCMonth();
            for (let k in extraMonths) {
                if (Number(k) !== m) monthFetcher.enqueue(Number(k), false);
            }
            let next = Object.assign({}, extraMonths);
            next[m] = events;
            extraMonths = next;
        }
        ensureMonthsLoaded();
    }

    function receiveMonth(job, text) {
        let events = null;
        try {
            let parsed = JSON.parse(text);
            if (Array.isArray(parsed)) {
                events = parsed;
            } else if (parsed && !parsed.error && Array.isArray(parsed.events)) {
                events = parsed.events;
            }
        } catch (e) {}

        if (events !== null) {
            let next = Object.assign({}, extraMonths);
            next[job.month] = events;
            extraMonths = next;
        } else if (job.phase === "sync" && extraMonths[job.month] === undefined) {
            // Nothing usable came back: count the month as empty rather than
            // keep the list waiting on it.
            let next = Object.assign({}, extraMonths);
            next[job.month] = [];
            extraMonths = next;
        }
    }

    onCurrentMonthChanged: {
        if (currentMonth > lastMonth) lastMonth = currentMonth;
        if (currentMonth < firstMonth) firstMonth = currentMonth;
        ensureMonthsLoaded();
    }

    // Fetches months outside the regular sync, one at a time: the cached copy
    // first, so a month seen before appears at once, then a fresh sync, which
    // also rewrites cache_<year>_<month>.json, the file the dashboard reads.
    Process {
        id: monthFetcher
        property var queue: []
        property var job: null
        property var inFlight: ({})
        property bool outputDone: false

        function enqueue(month, withCache) {
            for (let i = 0; i < queue.length; i++) {
                if (queue[i].month === month && queue[i].phase === "sync") return;
            }
            if (withCache) queue.push({ month: month, phase: "cache" });
            queue.push({ month: month, phase: "sync" });
            inFlight[month] = true;
            pump();
        }

        function pump() {
            if (running || queue.length === 0) return;
            job = queue.shift();
            outputDone = false;
            let y = String(Math.floor(job.month / 12));
            let m = String(job.month % 12 + 1);
            if (job.phase === "cache") {
                command = ["sh", "-c", "cat \"$HOME/.cache/waylandar/cache_$1_$2.json\" 2>/dev/null || true", "sh", y, m];
            } else {
                command = ["sh", "-c", "if [ -f backend/sync.py ]; then cd backend && uv run python sync.py \"$1\" \"$2\" --background; elif command -v waylandar >/dev/null 2>&1; then waylandar \"$1\" \"$2\" --background; else echo '{\"error\": \"Backend not found\"}'; fi", "waylandar", y, m];
            }
            running = true;
        }

        // Output and exit can arrive in either order; the next job starts
        // only once both are in.
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                let done = monthFetcher.job;
                monthFetcher.outputDone = true;
                if (done) {
                    if (done.phase === "sync") delete monthFetcher.inFlight[done.month];
                    shellRoot.receiveMonth(done, text);
                }
                if (!monthFetcher.running) monthFetcher.pump();
            }
        }

        onExited: {
            if (outputDone) pump();
        }
    }

    property var displayScreens: {
        let screens = Quickshell.screens;
        if (!screens || screens.length === 0) return [];
        if (displayMode === "primary") {
            return [screens[0]];
        } else if (displayMode === "specific") {
            if (targetScreenName && targetScreenName.trim() !== "") {
                for (let i = 0; i < screens.length; i++) {
                    if (screens[i].name === targetScreenName) {
                        return [screens[i]];
                    }
                }
            }
            let idx = targetScreenIndex;
            if (idx >= 0 && idx < screens.length) {
                return [screens[idx]];
            }
            return [screens[0]];
        }
        return screens;
    }

    FileView {
        id: selectedCalsFile
        path: Quickshell.env("HOME") + "/.cache/waylandar/selected_cals.json"
        
        onTextChanged: {
            let fileContent = selectedCalsFile.text();
            if (fileContent.trim() !== "") {
                try {
                    selectedCalendarIds = JSON.parse(fileContent);
                } catch(e) {}
            }
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: {
            selectedCalsFile.reload();
        }
    }

    FileView {
        id: configFileWatcher
        path: Quickshell.env("HOME") + "/.config/waylandar/config.json"
        
        onTextChanged: {
            let content = text();
            if (content) {
                try {
                    let cfg = JSON.parse(content);
                    if (cfg.sync_interval !== undefined && cfg.sync_interval !== syncInterval) {
                        syncInterval = cfg.sync_interval;
                    }
                    if (cfg.display_mode !== undefined) {
                        displayMode = cfg.display_mode;
                    }
                    if (cfg.target_screen_index !== undefined) {
                        targetScreenIndex = cfg.target_screen_index;
                    }
                    if (cfg.target_screen_name !== undefined) {
                        targetScreenName = cfg.target_screen_name;
                    }
                    if (cfg.time_format !== undefined) {
                        timeFormat = cfg.time_format === "24h" ? "24h" : "12h";
                    }
                    if (cfg.widget_height_ratio !== undefined) {
                        let r = Number(cfg.widget_height_ratio);
                        if (!isNaN(r)) {
                            widgetHeightRatio = Math.max(0.3, Math.min(1.0, r));
                        }
                    }
                    // Read every time rather than only when present, so
                    // deleting the key (or setting it to null) turns it off.
                    let dr = cfg.default_reminder_minutes;
                    defaultReminderMinutes = typeof dr === "number" && dr >= 0 ? Math.floor(dr) : -1;

                    let enabled = {};
                    let providers = cfg.providers || {};
                    for (let p in providers) {
                        let providerEnabled = providers[p].enabled !== false;
                        if (providerEnabled) {
                            enabled[p] = true;
                        }
                        
                        let accounts = providers[p].accounts || [];
                        for (let i = 0; i < accounts.length; i++) {
                            if (accounts[i].enabled !== false && providerEnabled) {
                                enabled[accounts[i].id] = true;
                            }
                        }
                    }
                    enabledAccountIds = enabled;

                    let ncIds = {};
                    let ncLinks = [];
                    let ncAccounts = (providers.nextcloud || {}).accounts || [];
                    for (let i = 0; i < ncAccounts.length; i++) {
                        if (ncAccounts[i].enabled !== false) {
                            ncIds[ncAccounts[i].id] = true;
                            let url = nextcloudCalendarUrl(ncAccounts[i].url);
                            if (url !== "") {
                                ncLinks.push({ name: ncAccounts[i].name || ncAccounts[i].username || "Nextcloud", url: url });
                            }
                        }
                    }
                    nextcloudAccountIds = ncIds;
                    nextcloudWebLinks = ncLinks;
                } catch(e) {}
            }
            if (!pythonScript.running) {
                minutesUntilSync = syncInterval;
                countdownTimer.restart(); 
                pythonScript.running = true;
            }
        }
    }

    function loadSyncData(parsedData) {
        if (parsedData.error) {
            authError = parsedData.error;
            allRawEvents = [];
            allRawCalendars = [];
            return;
        } else if (parsedData.errors && parsedData.errors.length > 0) {
            authError = parsedData.errors.join("\n");
        } else {
            authError = "";
        }
        allRawEvents = Array.isArray(parsedData) ? parsedData : (parsedData.events || []);
        allRawCalendars = Array.isArray(parsedData) ? [] : (parsedData.calendars || []);
        
        let sel = Object.assign({}, selectedCalendarIds);
        let hasSelected = false;
        for (let i = 0; i < allRawCalendars.length; i++) {
            if (sel[allRawCalendars[i].id]) {
                hasSelected = true;
                break;
            }
        }
        
        if (!hasSelected && allRawCalendars.length > 0) {
            for (let i = 0; i < allRawCalendars.length; i++) {
                if (allRawCalendars[i].selected !== false) {
                    sel[allRawCalendars[i].id] = true;
                }
            }
            selectedCalendarIds = sel;
        }
    }

    FileView {
        id: cacheLoader
        path: Quickshell.env("HOME") + "/.cache/waylandar/cache_current_current.json"
        
        onTextChanged: {
            let content = text();
            if (content.trim() !== "") {
                try {
                    let parsedData = JSON.parse(content);
                    loadSyncData(parsedData);
                } catch (e) {}
            }
        }
    }

    Timer {
        id: configReloadTimer
        interval: 1000
        running: true
        repeat: true
        onTriggered: {
            configFileWatcher.reload();
            if (typeof cacheLoader !== "undefined") {
                cacheLoader.reload();
            }
        }
    }

    Process {

        id: pythonScript
        command: ["sh", "-c", "if [ -f backend/sync.py ]; then cd backend && uv run python sync.py --background; elif command -v waylandar >/dev/null 2>&1; then waylandar --background; else echo '{\"error\": \"Backend not found\"}'; fi"]
        running: true
        
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                try {
                    let parsedData = JSON.parse(text);
                    loadSyncData(parsedData);
                    shellRoot.adoptMainSync(parsedData);
                } catch(e) {
                    console.log("Failed to parse JSON.");
                }
            }
        }
    }

    Process {
        id: dashboardProcess
        command: ["sh", "-c", "if [ -f frontend/dashboard.qml ]; then exec quickshell -p frontend/dashboard.qml; elif command -v waylandar-dashboard >/dev/null 2>&1; then exec waylandar-dashboard; else exec quickshell -p \"$HOME/.config/waylandar/frontend/dashboard.qml\"; fi"]
    }

    // Saves the form: a new event, or changes to one already there.
    Process {
        id: saveEventProcess

        // The payload is passed as positional arguments rather than
        // interpolated into the shell string, so a title containing quotes or
        // an apostrophe cannot break the command.
        function createEvent(accountId, calendarUrl, title, startIso, endIso, description, reminderMinutes) {
            command = [
                "sh", "-c",
                "if [ -f backend/sync.py ]; then cd backend && exec uv run python sync.py create-event \"$@\"; elif command -v waylandar >/dev/null 2>&1; then exec waylandar create-event \"$@\"; else echo '{\"ok\": false, \"error\": \"Backend not found.\"}'; fi",
                "waylandar",
                accountId, calendarUrl, title, startIso, endIso,
                description, reminderMinutes >= 0 ? String(reminderMinutes) : ""
            ];
            running = true;
        }

        // An edit goes as one JSON argument, since fields left out of it are
        // kept as they are on the server (see AddEventDialog.submit).
        function editEvent(changes) {
            command = [
                "sh", "-c",
                "if [ -f backend/sync.py ]; then cd backend && exec uv run python sync.py edit-event \"$1\"; elif command -v waylandar >/dev/null 2>&1; then exec waylandar edit-event \"$1\"; else echo '{\"ok\": false, \"error\": \"Backend not found.\"}'; fi",
                "waylandar",
                JSON.stringify(changes)
            ];
            running = true;
        }

        stdout: StdioCollector { id: saveEventOut; waitForEnd: true }
        stderr: StdioCollector { id: saveEventErr; waitForEnd: true }

        onExited: {
            addEventDialog.busy = false;

            let saved = false;
            try {
                let res = JSON.parse(saveEventOut.text);
                saved = res.ok === true;
                if (!saved) {
                    addEventDialog.errorMessage = res.error || "The event could not be saved.";
                }
            } catch (e) {
                let detail = saveEventErr.text.trim();
                addEventDialog.errorMessage = detail !== "" ? detail : "The backend did not report back. Check it runs with: waylandar --background";
            }

            if (saved) {
                shellRoot.closeAddDialog();
                // Pull the new event in straight away rather than waiting for
                // the next scheduled sync.
                if (!pythonScript.running) {
                    shellRoot.minutesUntilSync = shellRoot.syncInterval;
                    countdownTimer.restart();
                    pythonScript.running = true;
                }
            }
        }
    }

    Components.AddEventDialog {
        id: addEventDialog
        calendars: shellRoot.nextcloudCalendars
        raised: shellRoot.onTop

        onSubmitted: (accountId, calendarUrl, title, startIso, endIso, description, reminderMinutes) => {
            if (saveEventProcess.running)
                return;
            addEventDialog.busy = true;
            addEventDialog.errorMessage = "";
            saveEventProcess.createEvent(accountId, calendarUrl, title, startIso, endIso, description, reminderMinutes);
        }

        onEditSubmitted: (changes) => {
            if (saveEventProcess.running)
                return;
            addEventDialog.busy = true;
            addEventDialog.errorMessage = "";
            saveEventProcess.editEvent(changes);
        }

        onDismissed: {
            if (!saveEventProcess.running) {
                shellRoot.closeAddDialog();
            }
        }
    }

    Process {
        id: notifyProcess
        property var queue: []
        command: []
        
        onExited: {
            if (queue.length > 0) {
                let nextCmd = queue.shift();
                command = nextCmd;
                running = true;
            }
        }
        
        // Reminders go out critical and without an expiry, so they stay on
        // screen until dismissed and the notification daemon draws them in its
        // urgent style. The tag lets a later reminder for the same event
        // replace the earlier one instead of stacking up next to it.
        function sendNotification(title, body, tag) {
            let cmd = ["notify-send", "-a", "Waylandar", "-i", "calendar", "-u", "critical", "-t", "0"];
            if (tag) {
                cmd.push("-h", "string:x-canonical-private-synchronous:" + tag);
            }
            cmd.push(title, body);
            if (running) {
                queue.push(cmd);
            } else {
                command = cmd;
                running = true;
            }
        }

        function escapeMarkup(s) {
            return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        }

        // Pango markup, which the body (unlike the title) may carry: the
        // countdown in bold, the time span, and the calendar behind a dot in
        // its own colour, as on the event's card.
        function reminderBody(event, eventStart, diffMins) {
            let loc = Qt.locale("en_US");
            let fmt = (shellRoot.timeFormat === "24h") ? "HH:mm" : "h:mm AP";
            let when = diffMins <= 0 ? "Starting now" : "Starts in " + diffMins + (diffMins === 1 ? " minute" : " minutes");
            let span = event.start.length === 10 ? "All day" : eventStart.toLocaleTimeString(loc, fmt);
            if (event.end && event.end.length > 10) {
                let eventEnd = new Date(event.end);
                if (eventEnd.getTime() > eventStart.getTime()) {
                    span += " – " + eventEnd.toLocaleTimeString(loc, fmt);
                }
            }
            let body = "<b>" + when + "</b>  ·  " + span;
            if (event.calendar_name) {
                let color = EventColors.resolve(event.calendar_color, "");
                let dot = color !== "" ? "<span foreground=\"" + color + "\">●</span> " : "";
                body += "\n" + dot + escapeMarkup(event.calendar_name);
            }
            return body;
        }
    }

    Timer {
        id: countdownTimer
        interval: 60000
        running: true
        repeat: true
        onTriggered: {
            let now = new Date();
            shellRoot.currentTime = now;
            // An event the user chose not to attend (it lost to an overlapping
            // one) keeps its place in the list but does not ring.
            let annotated = Attendance.annotate(calendarEvents);
            for (let i = 0; i < calendarEvents.length; i++) {
                let event = calendarEvents[i];
                if (Attendance.isSkipped(annotated, i)) {
                    continue;
                }
                // An all-day start ("2026-10-15") is local midnight; Date()
                // alone would read it as midnight UTC.
                let eventStart = new Date(event.start);
                if (event.start.length === 10) {
                    let parts = event.start.split('-');
                    eventStart = new Date(parts[0], parts[1] - 1, parts[2]);
                }
                let diffMins = Math.floor((eventStart.getTime() - now.getTime()) / 60000);
                
                if (event.reminders && event.reminders.includes(diffMins) && !event.notified_for.includes(diffMins)) {
                    notifyProcess.sendNotification("󰃭 " + event.title,
                        notifyProcess.reminderBody(event, eventStart, diffMins),
                        "waylandar-" + Qt.md5(Attendance.keyFor(event)));
                    event.notified_for.push(diffMins);
                }
            }

            if (minutesUntilSync > 0) {
                minutesUntilSync--;
            }
            
            if (minutesUntilSync <= 0) {
                minutesUntilSync = syncInterval;
                if (!pythonScript.running) {
                    pythonScript.running = true;
                }
            }
        }
    }

    Variants {
        model: shellRoot.displayScreens

        PanelWindow {
            required property var modelData
            screen: modelData

            id: calendarWindow
            // Top, or Overlay over a fullscreen window, as RaisedLayer
            // explains. The New Event form shares this layer.
            WlrLayershell.layer: shellRoot.onTop ? RaisedLayer.forScreen(modelData) : WlrLayer.Bottom

            // Keyboard focus (for Page Up, Page Down and Home in the list) is
            // offered only while the pointer is over the widget. The compositor
            // then focuses it by its usual rule, on hover or on click, and
            // takes focus back when the pointer leaves. Offering it all the
            // time would let it grab focus whenever it is mapped.
            WlrLayershell.keyboardFocus: windowHover.hovered ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

            // Anchoring top and bottom lets the compositor size the window to
            // this screen, minus the gaps. Reserve no space of our own but keep
            // respecting bars and other panels' exclusive zones.
            exclusionMode: ExclusionMode.Normal
            exclusiveZone: 0

            property real screenHeight: modelData ? modelData.height : Screen.height
            property real screenWidth: modelData ? modelData.width : Screen.width
            // Same relative height on every monitor: the gap scales with the
            // screen, with a floor so small displays keep some breathing room.
            property real verticalGap: Math.max(20, Math.round(screenHeight * (1 - shellRoot.widgetHeightRatio) / 2))

            anchors {
                top: true
                bottom: true
                right: true
            }
            margins {
                top: calendarWindow.verticalGap
                bottom: calendarWindow.verticalGap
                right: 20
            }

            implicitWidth: Math.max(360, Math.min(480, screenWidth * 0.22))
            color: "transparent"
            
            Rectangle {
                anchors.fill: parent
                color: Theme.background
                radius: 20
                border.color: Theme.outline
                border.width: 1

                HoverHandler {
                    id: windowHover
                }

                Column {
                    anchors.fill: parent
                    anchors.margins: 30
                    spacing: 20

                    Components.WidgetHeader {
                        id: widgetHeader
                        calendarCount: shellRoot.calendarCount
                        minutesUntilSync: shellRoot.minutesUntilSync
                        isSyncing: pythonScript.running
                        
                        onSyncRequested: {
                            if (!pythonScript.running) {
                                shellRoot.minutesUntilSync = shellRoot.syncInterval;
                                countdownTimer.restart();
                                pythonScript.running = true; 
                            }
                        }

                        // The form opens on this screen, just left of the
                        // widget, and raises the widget with it.
                        onAddRequested: {
                            shellRoot.openAddDialog(calendarWindow.modelData, 20 + calendarWindow.width + 16);
                        }

                        onDashboardRequested: {
                            if (!dashboardProcess.running) {
                                dashboardProcess.running = true;
                            }
                        }
                    }

                    Rectangle {
                        id: headerDivider
                        width: parent.width
                        height: 1
                        color: Theme.outline
                    }

                    Item {
                        width: parent.width
                        // Fill whatever the header and divider leave, so the
                        // list ends exactly at the bottom padding.
                        height: parent.height - widgetHeader.height - headerDivider.height - 2 * parent.spacing

                        Components.CalendarList {
                            id: calendarList
                            anchors.fill: parent
                            events: shellRoot.timelineEvents
                            fadeLaterDays: true
                            errorMessage: authError
                            isSyncing: pythonScript.running
                            timeFormat: shellRoot.timeFormat

                            infinite: true
                            firstMonth: shellRoot.firstMonth
                            lastMonth: shellRoot.lastMonth
                            currentMonth: shellRoot.currentMonth
                            todayStart: shellRoot.todayStart
                            loadedMonths: shellRoot.loadedMonths
                            loadingBefore: shellRoot.loadingBefore
                            loadingAfter: shellRoot.loadingAfter
                            pointerInside: windowHover.hovered
                            onMonthsWanted: (first, last) => shellRoot.wantMonths(first, last)
                            // Opens beside the widget, like the New Event form.
                            onEditRequested: (ev) => shellRoot.openEditDialog(calendarWindow.modelData, 20 + calendarWindow.width + 16, ev)
                            
                            opacity: pythonScript.running ? 0.3 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 250 } }
                        }

                        Connections {
                            target: shellRoot
                            function onMonthJumpRequested(delta) { calendarList.jumpMonths(delta); }
                            function onTodayRequested() { calendarList.goToday(); }
                        }

                        Components.LoadingSpinner {
                            active: pythonScript.running
                        }

                        // Back to today, shown only while today is scrolled
                        // out of view.
                        Components.TodayButton {
                            list: calendarList
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 6
                        }

                        // Tiny link in the corner of the list, taking no space of
                        // its own: opens the Nextcloud Calendar web app for each
                        // enabled account. Nearly invisible until hovered.
                        Row {
                            id: nextcloudFooter
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            spacing: 10
                            visible: shellRoot.nextcloudWebLinks.length > 0

                            Repeater {
                                model: shellRoot.nextcloudWebLinks

                                Text {
                                    required property var modelData
                                    text: shellRoot.nextcloudWebLinks.length > 1
                                          ? modelData.name + " ↗"
                                          : "Nextcloud ↗"
                                    font.pixelSize: Fonts.px(9)
                                    font.family: Fonts.family
                                    color: Theme.colorOnSurfaceVariant
                                    opacity: footerMouse.containsMouse ? 0.9 : 0.3
                                    Behavior on opacity { NumberAnimation { duration: 150 } }

                                    MouseArea {
                                        id: footerMouse
                                        anchors.fill: parent
                                        anchors.margins: -4
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Qt.openUrlExternally(modelData.url)
                                    }
                                }
                            }
                        }
                    }

                }
            }
        }
    }
}

