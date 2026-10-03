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
            
            filtered.push(ev);
        }
        return filtered;
    }

    property string authError: ""
    property var selectedCalendarIds: ({})
    property var enabledAccountIds: ({})

    // Adding events is Nextcloud-only, so the dialog is offered the calendars
    // belonging to enabled Nextcloud accounts and nothing else.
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
            if (cal.account_id && nextcloudAccountIds[cal.account_id]) {
                out.push(cal);
            }
        }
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

    Process {
        id: createEventProcess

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

        stdout: StdioCollector { id: createEventOut; waitForEnd: true }
        stderr: StdioCollector { id: createEventErr; waitForEnd: true }

        onExited: {
            addEventDialog.busy = false;

            let saved = false;
            try {
                let res = JSON.parse(createEventOut.text);
                saved = res.ok === true;
                if (!saved) {
                    addEventDialog.errorMessage = res.error || "The event could not be saved.";
                }
            } catch (e) {
                let detail = createEventErr.text.trim();
                addEventDialog.errorMessage = detail !== "" ? detail : "The backend did not report back. Check it runs with: waylandar --background";
            }

            if (saved) {
                addEventDialog.visible = false;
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

        onSubmitted: (accountId, calendarUrl, title, startIso, endIso, description, reminderMinutes) => {
            if (createEventProcess.running)
                return;
            addEventDialog.busy = true;
            addEventDialog.errorMessage = "";
            createEventProcess.createEvent(accountId, calendarUrl, title, startIso, endIso, description, reminderMinutes);
        }

        onDismissed: {
            if (!createEventProcess.running) {
                addEventDialog.visible = false;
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
        
        function sendNotification(title, body) {
            let cmd = ["notify-send", "-a", "Waylandar", "-i", "calendar", title, body];
            if (running) {
                queue.push(cmd);
            } else {
                command = cmd;
                running = true;
            }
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
            for (let i = 0; i < calendarEvents.length; i++) {
                let event = calendarEvents[i];
                let eventStart = new Date(event.start);
                let diffMins = Math.floor((eventStart.getTime() - now.getTime()) / 60000);
                
                if (event.reminders && event.reminders.includes(diffMins) && !event.notified_for.includes(diffMins)) {
                    let fmt = (shellRoot.timeFormat === "24h") ? "HH:mm" : "h:mm AP";
                    let timeStr = eventStart.toLocaleTimeString(Qt.locale("en_US"), fmt);
                    notifyProcess.sendNotification("󰃭 " + event.title, "Starts in " + diffMins + " minutes at " + timeStr);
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
            WlrLayershell.layer: WlrLayer.Bottom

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

                        onAddRequested: {
                            addEventDialog.busy = false;
                            addEventDialog.visible = true;
                            addEventDialog.resetFields();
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
                            events: calendarEvents
                            errorMessage: authError
                            isSyncing: pythonScript.running
                            timeFormat: shellRoot.timeFormat
                            
                            opacity: pythonScript.running ? 0.3 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 250 } }
                        }

                        Components.LoadingSpinner {
                            active: pythonScript.running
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

