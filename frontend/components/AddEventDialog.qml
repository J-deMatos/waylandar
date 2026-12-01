import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

// New-event form, in its own window beside the widget. The same form edits an
// event from the list (see loadEvent). It is only as big as
// the form, so every other window stays usable while it is open: what goes into
// the event often has to be looked up in one of them. Clicking elsewhere never
// closes it; only Cancel, the close button, Escape, or a successful save do. It takes
// keyboard focus on demand, like any window: click it (or, with focus following
// the mouse, point at it) to type.
PanelWindow {
    id: root

    // Nextcloud calendars only. The other providers have no write path yet.
    property var calendars: []
    property string errorMessage: ""
    property bool busy: false

    // Follows the widget: above other windows while the widget is raised
    // (fullscreen ones included, see RaisedLayer), on the desktop with it
    // otherwise, so Super+T moves both together.
    property bool raised: true
    // Distance from the right edge of the screen, set by the widget so the
    // form sits just left of it.
    property real rightOffset: 20

    signal submitted(string accountId, string calendarUrl, string title, string startIso, string endIso, string description, int reminderMinutes)
    // The edit as edit-event takes it: see submit().
    signal editSubmitted(var changes)
    signal dismissed()

    // The event being edited, or null for a new one. Its calendar is fixed:
    // moving an event between calendars is not offered.
    property var editing: null
    // Whole days instead of times: the time fields give way, and the event is
    // stored as dates.
    property bool allDay: false
    // How many days after the first day the event's last day is: 0 for an
    // event within one day, 1 for an overnight one or a two-day trip. An edited
    // event keeps it when the date is changed or All day is switched, so an
    // overnight event stays overnight and a three-day trip three days. The
    // form has no end date of its own, so a new event starts at 0.
    property int extraDays: 0
    // The reminder and description as the form showed them on opening. Left
    // unchanged they are not sent, so what the form cannot show in full
    // (several reminders, a long description) stays as it is.
    property string loadedReminder: ""
    property string loadedDescription: ""

    // The calendar the event goes into, kept by id so a sync that reorders or
    // trims the list while the form is open does not move the choice. Empty,
    // or gone from the list, means the first calendar.
    property string selectedCalendarId: ""
    readonly property var selectedCalendar: {
        let wanted = editing !== null ? editing.calendar_id : selectedCalendarId;
        for (let i = 0; i < calendars.length; i++) {
            if (calendars[i].id === wanted)
                return calendars[i];
        }
        if (editing !== null) {
            return { id: editing.calendar_id, name: editing.calendar_name || "", color: editing.calendar_color,
                     account_id: editing.account_id, account_name: "" };
        }
        return calendars.length > 0 ? calendars[0] : null;
    }
    // Whether the list of calendars under the picker is unfolded.
    property bool pickerOpen: false
    // Every Nextcloud account has a "Personal" calendar, so with more than one
    // account each calendar is shown with its account's name.
    readonly property bool severalAccounts: {
        for (let i = 1; i < calendars.length; i++) {
            if (calendars[i].account_id !== calendars[0].account_id)
                return true;
        }
        return false;
    }

    visible: false
    color: "transparent"
    WlrLayershell.layer: raised ? RaisedLayer.forScreen(root.screen) : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    WlrLayershell.namespace: "waylandar-new-event"

    // Anchored to the right edge only, so it is centred vertically; no space
    // is reserved, and bars and panels are still respected.
    anchors {
        right: true
    }
    margins {
        right: root.rightOffset
    }
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0

    implicitWidth: 440
    implicitHeight: Math.min(660, (screen ? screen.height : 900) - 40)

    // Called by the widget every time the dialog is opened, so a previous
    // attempt's text never reappears.
    function resetFields() {
        let now = new Date();
        let start = new Date(now.getTime());
        start.setMinutes(0, 0, 0);
        start.setHours(start.getHours() + 1);
        let end = new Date(start.getTime() + 60 * 60 * 1000);

        root.editing = null;
        root.allDay = false;
        root.extraDays = 0;
        titleField.text = "";
        descriptionField.text = "";
        reminderField.text = "";
        dateField.text = Qt.formatDate(start, "yyyy-MM-dd");
        startField.text = Qt.formatTime(start, "hh:mm");
        endField.text = Qt.formatTime(end, "hh:mm");
        root.errorMessage = "";
        root.selectedCalendarId = "";
        root.pickerOpen = false;
        titleField.forceActiveFocus();
    }

    // Fills the form with an event from the list, to edit it. A default
    // reminder the widget added is not the event's own, so it is not shown.
    function loadEvent(ev) {
        let e = Object.assign({}, ev);
        let startDay = dayOf(e.start);
        let endDay = e.end ? dayOf(e.end) : startDay;
        let allDay = e.start.length === 10;
        // An all-day event's end is the day after its last day.
        let days = Math.round((endDay.getTime() - startDay.getTime()) / 86400000);

        root.editing = e;
        root.allDay = allDay;
        root.extraDays = Math.max(0, allDay ? days - 1 : days);
        titleField.text = e.title || "";
        dateField.text = Qt.formatDate(startDay, "yyyy-MM-dd");
        if (allDay) {
            // Ready for unticking All day.
            startField.text = "09:00";
            endField.text = "10:00";
        } else {
            let start = new Date(e.start);
            startField.text = Qt.formatTime(start, "hh:mm");
            endField.text = Qt.formatTime(e.end ? new Date(e.end) : start, "hh:mm");
        }
        reminderField.text = e.reminderIsDefault ? "" : (e.reminders || []).join(", ");
        descriptionField.text = e.description || "";
        root.loadedReminder = reminderField.text;
        root.loadedDescription = descriptionField.text;
        root.errorMessage = "";
        root.selectedCalendarId = "";
        root.pickerOpen = false;
        titleField.forceActiveFocus();
    }

    // Local midnight of an event's start or end: "YYYY-MM-DD" for all-day
    // events, an ISO time otherwise.
    function dayOf(iso) {
        if (iso.length === 10) {
            let p = iso.split("-");
            return new Date(p[0], p[1] - 1, p[2]);
        }
        let d = new Date(iso);
        return new Date(d.getFullYear(), d.getMonth(), d.getDate());
    }

    function addDays(dateStr, days) {
        if (days === 0)
            return dateStr;
        let p = dateStr.split("-");
        return Qt.formatDate(new Date(p[0], p[1] - 1, Number(p[2]) + days), "yyyy-MM-dd");
    }

    // Minutes from the reminder field: -1 for none, or null (with the error
    // shown) when it is not a number.
    function readReminder() {
        let text = reminderField.text.trim();
        if (text === "")
            return -1;
        let parsed = parseInt(text, 10);
        if (isNaN(parsed) || parsed < 0) {
            root.errorMessage = "Reminder must be a number of minutes, or empty.";
            return null;
        }
        return parsed;
    }

    function close() {
        root.dismissed();
    }

    // Escape folds the calendar list first, so it does not throw away what
    // was typed when all that was meant was to put the list away.
    function foldOrClose() {
        if (root.pickerOpen)
            root.pickerOpen = false;
        else
            root.close();
    }

    function submit() {
        if (root.busy)
            return;

        let title = titleField.text.trim();
        if (title === "") {
            root.errorMessage = "Give the event a title.";
            return;
        }
        if (root.editing === null && root.calendars.length === 0) {
            root.errorMessage = "No Nextcloud calendar that events can be added to.";
            return;
        }
        let dateStr = normalizeDate(dateField.text);
        if (dateStr === "") {
            root.errorMessage = "Date must look like 2026-10-02 (or 2026-10-2).";
            return;
        }

        // All day: whole days, the end being the day after the last one, as
        // iCalendar has it.
        let startIso = dateStr;
        let endIso = addDays(dateStr, root.extraDays + 1);
        if (!root.allDay) {
            let startTime = normalizeTime(startField.text);
            let endTime = normalizeTime(endField.text);
            if (startTime === "" || endTime === "") {
                root.errorMessage = "Times must look like 14:30, 1430 or 14.";
                return;
            }
            startIso += "T" + startTime;
            endIso = addDays(dateStr, root.extraDays) + "T" + endTime;
            if (new Date(endIso).getTime() <= new Date(startIso).getTime()) {
                root.errorMessage = "The event ends before it starts.";
                return;
            }
        }

        let cal = root.selectedCalendar;
        if (!cal) {
            root.errorMessage = "Pick a calendar.";
            return;
        }

        if (root.editing !== null) {
            let changes = {
                account_id: root.editing.account_id,
                calendar_url: root.editing.calendar_id,
                uid: root.editing.uid,
                recurrence_id: root.editing.recurrence_id || "",
                title: title,
                start: startIso,
                end: endIso
            };
            if (reminderField.text !== root.loadedReminder) {
                let minutes = readReminder();
                if (minutes === null)
                    return;
                changes.reminder_minutes = minutes >= 0 ? minutes : null;
            }
            if (descriptionField.text !== root.loadedDescription)
                changes.description = descriptionField.text.trim();
            root.errorMessage = "";
            root.editSubmitted(changes);
            return;
        }

        let reminder = readReminder();
        if (reminder === null)
            return;

        root.errorMessage = "";
        root.submitted(cal.account_id, cal.id, title, startIso, endIso, descriptionField.text.trim(), reminder);
    }

    // A time as typed, as "HH:MM", or "" when it is not one. Missing zeros are
    // filled in wherever only one reading is possible: the hour alone means on
    // the hour ("9", "14", "9:"), and without a colon the last two digits are
    // the minutes ("930", "1430"). Minutes always take two digits, so "9:5",
    // which could be 9:05 or 9:50, is refused rather than guessed.
    function normalizeTime(value) {
        let t = String(value).trim();
        let m = t.match(/^(\d{1,2})(?::(\d{2})?)?$/) || t.match(/^(\d{1,2})(\d{2})$/);
        if (!m)
            return "";
        let h = parseInt(m[1], 10);
        let min = m[2] ? parseInt(m[2], 10) : 0;
        if (h > 23 || min > 59)
            return "";
        return (h < 10 ? "0" : "") + h + ":" + (min < 10 ? "0" : "") + min;
    }

    // A date as typed, as "yyyy-MM-dd", or "" when it is not a real day. The
    // month and day may drop their leading zero ("2026-1-5").
    function normalizeDate(value) {
        let m = String(value).trim().match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
        if (!m)
            return "";
        let y = Number(m[1]), mo = Number(m[2]), d = Number(m[3]);
        let date = new Date(y, mo - 1, d);
        if (date.getFullYear() !== y || date.getMonth() !== mo - 1 || date.getDate() !== d)
            return "";
        return Qt.formatDate(date, "yyyy-MM-dd");
    }

    // A labelled single-line text box, styled like the rest of the widget
    // rather than pulled in from QtQuick.Controls.
    component Field: Column {
        id: fieldRoot
        property string label: ""
        property string placeholder: ""
        property alias text: fieldInput.text
        property alias input: fieldInput
        property int boxWidth: 0
        // Rewrites what was typed in its full form when the field is left
        // (normalizeTime, normalizeDate), so the reading is visible before
        // saving. Text it cannot read is left for submit() to flag.
        property var normalize: null

        width: boxWidth > 0 ? boxWidth : (parent ? parent.width : 0)
        spacing: 5

        Text {
            text: fieldRoot.label
            font.pixelSize: Fonts.px(11)
            font.family: Fonts.family
            color: Theme.colorOnSurfaceVariant
        }

        Rectangle {
            width: parent.width
            height: 34
            radius: 8
            color: Theme.surface
            border.width: 1
            border.color: fieldInput.activeFocus ? Theme.primary : Theme.outline

            Behavior on border.color { ColorAnimation { duration: 120 } }

            TextInput {
                id: fieldInput
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                verticalAlignment: TextInput.AlignVCenter
                font.pixelSize: Fonts.px(13)
                font.family: Fonts.family
                color: Theme.colorOnBackground
                selectionColor: Theme.primary
                selectedTextColor: Theme.colorOnPrimary
                selectByMouse: true
                activeFocusOnTab: true
                clip: true
                onAccepted: root.submit()
                onEditingFinished: {
                    if (!fieldRoot.normalize)
                        return;
                    let tidy = fieldRoot.normalize(text);
                    if (tidy !== "" && tidy !== text)
                        text = tidy;
                }
                Keys.onEscapePressed: root.foldOrClose()
                // Moving on to a field means the calendar is chosen.
                onActiveFocusChanged: if (activeFocus) root.pickerOpen = false
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: fieldRoot.placeholder
                font.pixelSize: Fonts.px(13)
                font.family: Fonts.family
                font.italic: true
                color: Theme.colorOnSurfaceVariant
                visible: fieldInput.text === ""
            }
        }
    }

    // One calendar on one line: its colour, its name and, when asked, its
    // account. Used by the picker and by each row of its list.
    component CalendarLabel: Item {
        id: labelRoot
        property var calendar: null
        property bool showAccount: false
        property bool emphasised: false

        Rectangle {
            id: labelSwatch
            width: 12
            height: 12
            radius: 3
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            color: EventColors.resolve(labelRoot.calendar ? labelRoot.calendar.color : null, Theme.primary)
        }

        Text {
            id: labelAccount
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width * 0.4)
            visible: labelRoot.showAccount
            text: labelRoot.calendar ? (labelRoot.calendar.account_name || "") : ""
            font.pixelSize: Fonts.px(11)
            font.family: Fonts.family
            color: Theme.colorOnSurfaceVariant
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideRight
        }

        Text {
            anchors.left: labelSwatch.right
            anchors.leftMargin: 10
            anchors.right: labelAccount.visible ? labelAccount.left : parent.right
            anchors.rightMargin: labelAccount.visible ? 10 : 0
            anchors.verticalCenter: parent.verticalCenter
            text: labelRoot.calendar ? labelRoot.calendar.name : ""
            font.pixelSize: Fonts.px(12)
            font.bold: labelRoot.emphasised
            font.family: Fonts.family
            color: Theme.colorOnBackground
            elide: Text.ElideRight
        }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        color: Theme.background
        radius: 20
        border.color: Theme.outline
        border.width: 1

        // Keeps clicks on the form's empty areas from reaching anything else.
        MouseArea {
            anchors.fill: parent
        }

        // Escape closes the form, like Cancel, wherever the focus is in it
        // (folding the calendar list first, if it is open).
        Keys.onEscapePressed: root.foldOrClose()

        Flickable {
            anchors.fill: parent
            anchors.margins: 25
            contentWidth: width
            contentHeight: formColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: formColumn
                width: parent.width
                spacing: 14

                Text {
                    text: root.editing !== null ? "Edit Event" : "New Event"
                    font.pixelSize: Fonts.px(20)
                    font.bold: true
                    font.family: Fonts.headerFamily
                    color: Theme.colorOnBackground
                }

                Text {
                    width: parent.width
                    text: root.editing === null ? "Added to Nextcloud. Other providers are read-only for now."
                        : root.editing.recurrence_id ? "Only this occurrence changes; the rest of the series stays as it is."
                        : "Changes are saved to Nextcloud."
                    font.pixelSize: Fonts.px(11)
                    font.family: Fonts.family
                    color: Theme.colorOnSurfaceVariant
                    wrapMode: Text.WordWrap
                }

                // Which calendar the event goes into. Folded to one line, like
                // the fields below, so they stay in view however many
                // calendars there are; clicking it unfolds the list beneath.
                Column {
                    width: parent.width
                    spacing: 5

                    Text {
                        text: "Calendar"
                        font.pixelSize: Fonts.px(11)
                        font.family: Fonts.family
                        color: Theme.colorOnSurfaceVariant
                    }

                    Text {
                        width: parent.width
                        text: "No Nextcloud calendar that events can be added to. Subscriptions and the birthdays calendar are read-only."
                        font.pixelSize: Fonts.px(12)
                        font.family: Fonts.family
                        font.italic: true
                        color: Theme.error
                        visible: root.calendars.length === 0 && root.editing === null
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        id: calendarPicker
                        visible: root.calendars.length > 0 || root.editing !== null
                        width: parent.width
                        height: 34
                        radius: 8
                        color: pickerMouse.containsMouse ? Theme.surfaceVariant : Theme.surface
                        border.width: 1
                        border.color: root.pickerOpen ? Theme.primary : Theme.outline

                        Behavior on color { ColorAnimation { duration: 150 } }
                        Behavior on border.color { ColorAnimation { duration: 120 } }

                        CalendarLabel {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: chevron.visible ? 32 : 10
                            calendar: root.selectedCalendar
                            showAccount: root.severalAccounts
                        }

                        Text {
                            id: chevron
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.calendars.length > 1 && root.editing === null
                            text: "▾"
                            rotation: root.pickerOpen ? 180 : 0
                            font.pixelSize: Fonts.px(13)
                            font.family: Fonts.family
                            color: Theme.colorOnSurfaceVariant

                            Behavior on rotation { NumberAnimation { duration: 150 } }
                        }

                        // A single calendar leaves nothing to choose, and an
                        // edited event keeps its own.
                        MouseArea {
                            id: pickerMouse
                            anchors.fill: parent
                            enabled: root.calendars.length > 1 && root.editing === null
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pickerOpen = !root.pickerOpen
                        }
                    }

                    Rectangle {
                        visible: root.pickerOpen && root.calendars.length > 1
                        width: parent.width
                        // At most six and a half rows; the half row shows
                        // there is more to scroll to.
                        height: Math.min(root.calendars.length, 6.5) * 30 + 8
                        radius: 8
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.outline

                        ListView {
                            anchors.fill: parent
                            anchors.margins: 4
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: root.calendars

                            delegate: Rectangle {
                                id: calendarRow
                                required property var modelData

                                width: ListView.view ? ListView.view.width : 0
                                height: 30
                                radius: 6
                                color: rowMouse.containsMouse ? Theme.surfaceVariant : "transparent"

                                CalendarLabel {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    calendar: calendarRow.modelData
                                    showAccount: root.severalAccounts
                                    emphasised: root.selectedCalendar !== null && calendarRow.modelData.id === root.selectedCalendar.id
                                }

                                MouseArea {
                                    id: rowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.selectedCalendarId = calendarRow.modelData.id;
                                        root.pickerOpen = false;
                                    }
                                }
                            }
                        }
                    }
                }

                Field {
                    id: titleField
                    label: "Title"
                    placeholder: "Team standup"
                }

                Row {
                    width: parent.width
                    spacing: 14

                    Field {
                        id: dateField
                        label: root.allDay && root.extraDays > 0 ? "Starts (for " + (root.extraDays + 1) + " days)" : "Date"
                        placeholder: "2026-10-02"
                        normalize: root.normalizeDate
                        boxWidth: (parent.width - 14) / 2
                    }

                    // All day, beside the date it applies to. A box rather
                    // than a switch, like the rest of the form's plain fields.
                    Item {
                        width: (parent.width - 14) / 2
                        height: dateField.height

                        Rectangle {
                            id: allDayToggle
                            anchors.left: parent.left
                            anchors.bottom: parent.bottom
                            width: allDayRow.implicitWidth + 24
                            height: 34
                            radius: 8
                            color: allDayMouse.containsMouse ? Theme.surfaceVariant : Theme.surface
                            border.width: 1
                            border.color: activeFocus ? Theme.primary : Theme.outline
                            activeFocusOnTab: true

                            Behavior on color { ColorAnimation { duration: 150 } }
                            Behavior on border.color { ColorAnimation { duration: 120 } }

                            Keys.onSpacePressed: root.allDay = !root.allDay
                            Keys.onReturnPressed: root.submit()
                            Keys.onEnterPressed: root.submit()
                            onActiveFocusChanged: if (activeFocus) root.pickerOpen = false

                            Row {
                                id: allDayRow
                                anchors.centerIn: parent
                                spacing: 8

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 16
                                    height: 16
                                    radius: 4
                                    color: root.allDay ? Theme.primary : "transparent"
                                    border.width: root.allDay ? 0 : 1.5
                                    border.color: Theme.colorOnSurfaceVariant

                                    Text {
                                        anchors.centerIn: parent
                                        visible: root.allDay
                                        text: "✓"
                                        font.pixelSize: Fonts.px(11)
                                        font.bold: true
                                        font.family: Fonts.family
                                        color: Theme.colorOnPrimary
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "All day"
                                    font.pixelSize: Fonts.px(12)
                                    font.family: Fonts.family
                                    color: Theme.colorOnBackground
                                }
                            }

                            MouseArea {
                                id: allDayMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.allDay = !root.allDay
                            }
                        }
                    }
                }

                Row {
                    width: parent.width
                    spacing: 14
                    visible: !root.allDay

                    Field {
                        id: startField
                        label: "Starts"
                        placeholder: "14:00"
                        boxWidth: (parent.width - 14) / 2
                        normalize: root.normalizeTime
                    }

                    Field {
                        id: endField
                        label: root.extraDays === 1 ? "Ends (next day)"
                             : root.extraDays > 1 ? "Ends (" + root.extraDays + " days later)"
                             : "Ends"
                        placeholder: "15:00"
                        boxWidth: (parent.width - 14) / 2
                        normalize: root.normalizeTime
                    }
                }

                Field {
                    id: reminderField
                    label: root.allDay ? "Reminder (minutes before the day starts, blank for none)"
                                       : "Reminder (minutes before, blank for none)"
                    placeholder: "15"
                }

                Field {
                    id: descriptionField
                    label: "Description (optional)"
                    placeholder: "Anything worth remembering"
                }

                Text {
                    width: parent.width
                    text: root.errorMessage
                    font.pixelSize: Fonts.px(12)
                    font.family: Fonts.family
                    color: Theme.error
                    wrapMode: Text.WordWrap
                    visible: root.errorMessage !== ""
                }

                Item {
                    width: parent.width
                    height: 36

                    Rectangle {
                        id: cancelButton
                        anchors.right: saveButton.left
                        anchors.rightMargin: 10
                        width: 86
                        height: 34
                        radius: 8
                        color: cancelMouse.containsMouse ? Theme.surfaceVariant : Theme.surface

                        Behavior on color { ColorAnimation { duration: 150 } }

                        Text {
                            anchors.centerIn: parent
                            text: "Cancel"
                            font.pixelSize: Fonts.px(12)
                            font.bold: true
                            font.family: Fonts.family
                            color: Theme.colorOnSurface
                        }

                        MouseArea {
                            id: cancelMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.close()
                        }
                    }

                    Rectangle {
                        id: saveButton
                        anchors.right: parent.right
                        width: 120
                        height: 34
                        radius: 8
                        opacity: root.busy || (root.calendars.length === 0 && root.editing === null) ? 0.5 : 1.0
                        color: saveMouse.containsMouse ? Theme.secondary : Theme.primary

                        Behavior on color { ColorAnimation { duration: 150 } }

                        Text {
                            anchors.centerIn: parent
                            text: root.busy ? "Saving..." : root.editing !== null ? "Save" : "Add Event"
                            font.pixelSize: Fonts.px(12)
                            font.bold: true
                            font.family: Fonts.family
                            color: Theme.colorOnPrimary
                        }

                        MouseArea {
                            id: saveMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !root.busy && (root.calendars.length > 0 || root.editing !== null)
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.submit()
                        }
                    }
                }
            }
        }

        // Close, in the corner, so the form can be put away without
        // scrolling down to Cancel. What was typed is dropped, as with Cancel.
        Rectangle {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 14
            width: 26
            height: 26
            radius: 13
            color: closeMouse.containsMouse ? Theme.surfaceVariant : "transparent"
            Behavior on color { ColorAnimation { duration: 150 } }

            Text {
                anchors.centerIn: parent
                text: "✕"
                font.pixelSize: Fonts.px(13)
                font.family: Fonts.family
                color: closeMouse.containsMouse ? Theme.colorOnSurface : Theme.colorOnSurfaceVariant
            }

            MouseArea {
                id: closeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.close()
            }
        }
    }
}
