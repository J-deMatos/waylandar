import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

// New-event form. The widget itself sits on the Bottom layer without keyboard
// focus, so the form cannot live inside it: this is its own Overlay window that
// takes focus on demand, the same way the dashboard does.
PanelWindow {
    id: root

    // Nextcloud calendars only. The other providers have no write path yet.
    property var calendars: []
    property string errorMessage: ""
    property bool busy: false

    signal submitted(string accountId, string calendarUrl, string title, string startIso, string endIso, string description, int reminderMinutes)
    signal dismissed()

    property int selectedIndex: 0

    visible: false
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Called by the widget every time the dialog is opened, so a previous
    // attempt's text never reappears.
    function resetFields() {
        let now = new Date();
        let start = new Date(now.getTime());
        start.setMinutes(0, 0, 0);
        start.setHours(start.getHours() + 1);
        let end = new Date(start.getTime() + 60 * 60 * 1000);

        titleField.text = "";
        descriptionField.text = "";
        reminderField.text = "";
        dateField.text = Qt.formatDate(start, "yyyy-MM-dd");
        startField.text = Qt.formatTime(start, "hh:mm");
        endField.text = Qt.formatTime(end, "hh:mm");
        root.errorMessage = "";
        root.selectedIndex = 0;
        titleField.forceActiveFocus();
    }

    function close() {
        root.dismissed();
    }

    function submit() {
        if (root.busy)
            return;

        let title = titleField.text.trim();
        if (title === "") {
            root.errorMessage = "Give the event a title.";
            return;
        }
        if (root.calendars.length === 0) {
            root.errorMessage = "No Nextcloud calendar available to add to.";
            return;
        }
        if (!/^\d{4}-\d{2}-\d{2}$/.test(dateField.text.trim())) {
            root.errorMessage = "Date must look like 2026-10-02.";
            return;
        }
        if (!/^\d{1,2}:\d{2}$/.test(startField.text.trim()) || !/^\d{1,2}:\d{2}$/.test(endField.text.trim())) {
            root.errorMessage = "Times must look like 14:30.";
            return;
        }

        let dateStr = dateField.text.trim();
        let startIso = dateStr + "T" + padTime(startField.text.trim());
        let endIso = dateStr + "T" + padTime(endField.text.trim());

        if (new Date(endIso).getTime() <= new Date(startIso).getTime()) {
            root.errorMessage = "The event ends before it starts.";
            return;
        }

        let cal = root.calendars[root.selectedIndex];
        if (!cal) {
            root.errorMessage = "Pick a calendar.";
            return;
        }

        let reminder = -1;
        let reminderText = reminderField.text.trim();
        if (reminderText !== "") {
            let parsed = parseInt(reminderText, 10);
            if (isNaN(parsed) || parsed < 0) {
                root.errorMessage = "Reminder must be a number of minutes, or empty.";
                return;
            }
            reminder = parsed;
        }

        root.errorMessage = "";
        root.submitted(cal.account_id, cal.id, title, startIso, endIso, descriptionField.text.trim(), reminder);
    }

    function padTime(value) {
        let parts = value.split(":");
        let h = parts[0].length < 2 ? "0" + parts[0] : parts[0];
        return h + ":" + parts[1];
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
                Keys.onEscapePressed: root.close()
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

    // Click-outside dismisses, matching the dashboard's behaviour.
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        id: card
        width: Math.min(440, parent.width - 40)
        height: Math.min(660, parent.height - 40)
        anchors.centerIn: parent
        color: Theme.background
        radius: 20
        border.color: Theme.outline
        border.width: 1

        // Swallow clicks so they do not reach the dismiss handler behind.
        MouseArea {
            anchors.fill: parent
        }

        Keys.onEscapePressed: root.close()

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
                    text: "New Event"
                    font.pixelSize: Fonts.px(20)
                    font.bold: true
                    font.family: Fonts.headerFamily
                    color: Theme.colorOnBackground
                }

                Text {
                    width: parent.width
                    text: "Added to Nextcloud. Other providers are read-only for now."
                    font.pixelSize: Fonts.px(11)
                    font.family: Fonts.family
                    color: Theme.colorOnSurfaceVariant
                    wrapMode: Text.WordWrap
                }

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
                        text: "No Nextcloud account is configured."
                        font.pixelSize: Fonts.px(12)
                        font.family: Fonts.family
                        font.italic: true
                        color: Theme.error
                        visible: root.calendars.length === 0
                        wrapMode: Text.WordWrap
                    }

                    Repeater {
                        model: root.calendars

                        Rectangle {
                            required property var modelData
                            required property int index

                            width: formColumn.width
                            height: 30
                            radius: 8
                            color: root.selectedIndex === index ? Theme.surfaceVariant : "transparent"

                            Rectangle {
                                id: swatch
                                width: 12
                                height: 12
                                radius: 3
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                color: EventColors.resolve(modelData.color, Theme.primary)
                            }

                            Text {
                                anchors.left: swatch.right
                                anchors.leftMargin: 10
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.name
                                font.pixelSize: Fonts.px(12)
                                font.bold: root.selectedIndex === index
                                font.family: Fonts.family
                                color: Theme.colorOnBackground
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectedIndex = index
                            }
                        }
                    }
                }

                Field {
                    id: titleField
                    label: "Title"
                    placeholder: "Team standup"
                }

                Field {
                    id: dateField
                    label: "Date"
                    placeholder: "2026-10-02"
                }

                Row {
                    width: parent.width
                    spacing: 14

                    Field {
                        id: startField
                        label: "Starts"
                        placeholder: "14:00"
                        boxWidth: (parent.width - 14) / 2
                    }

                    Field {
                        id: endField
                        label: "Ends"
                        placeholder: "15:00"
                        boxWidth: (parent.width - 14) / 2
                    }
                }

                Field {
                    id: reminderField
                    label: "Reminder (minutes before, blank for none)"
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
                        opacity: root.busy || root.calendars.length === 0 ? 0.5 : 1.0
                        color: saveMouse.containsMouse ? Theme.secondary : Theme.primary

                        Behavior on color { ColorAnimation { duration: 150 } }

                        Text {
                            anchors.centerIn: parent
                            text: root.busy ? "Saving..." : "Add Event"
                            font.pixelSize: Fonts.px(12)
                            font.bold: true
                            font.family: Fonts.family
                            color: Theme.colorOnPrimary
                        }

                        MouseArea {
                            id: saveMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !root.busy && root.calendars.length > 0
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.submit()
                        }
                    }
                }
            }
        }
    }
}
