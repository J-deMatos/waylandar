import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

// Account manager for Nextcloud. It lists every configured Nextcloud account,
// any number of servers, and adds, edits or removes them through
// `waylandar nextcloud-account`; the dashboard runs that command and reports
// back through busy and errorMessage. Enabling and disabling stays with the
// sidebar checkboxes.
//
// It opens in its own window, only as big as the card, while the dashboard
// steps aside, so the server address, username and app password can be copied
// from other windows one at a time. Clicking elsewhere never closes it; only
// Done, Escape, or a save do. Like the New Event form, it takes keyboard focus
// on demand, and Super+T sends it to the desktop and brings it back.
PanelWindow {
    id: root

    // providers.nextcloud.accounts from config.json.
    property var accounts: []
    property bool busy: false
    property string errorMessage: ""

    // "list" shows the accounts, "form" adds one (editingId empty) or edits one.
    property string mode: "list"
    property string editingId: ""
    // The account whose Remove was clicked once and now asks to be confirmed.
    property string confirmRemoveId: ""

    signal saveRequested(string accountId, string name, string url, string username, string password)
    signal removeRequested(string accountId)
    signal dismissed()

    // Above other windows (fullscreen ones included, see RaisedLayer), or on
    // the desktop below them; flipped by toggleOnTop (Super+T). Every opening
    // starts raised.
    property bool raised: true

    visible: false
    color: "transparent"
    WlrLayershell.layer: raised ? RaisedLayer.forScreen(root.screen) : WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    WlrLayershell.namespace: "waylandar-nextcloud-accounts"

    // No anchors, so it is centred on the screen; no space is reserved.
    exclusionMode: ExclusionMode.Normal
    exclusiveZone: 0

    implicitWidth: 480
    implicitHeight: Math.min((screen ? screen.height : 900) - 60, content.implicitHeight + 50)

    function open() {
        showList();
        root.raised = true;
        root.visible = true;
        keyHandler.forceActiveFocus();
    }

    function toggleOnTop() {
        root.raised = !root.raised;
        return root.raised;
    }

    function close() {
        if (root.busy)
            return;
        root.visible = false;
        root.dismissed();
    }

    // Called by the dashboard after a successful save, and by Back.
    function showList() {
        root.mode = "list";
        root.editingId = "";
        root.confirmRemoveId = "";
        root.errorMessage = "";
        keyHandler.forceActiveFocus();
    }

    function showForm(account) {
        root.mode = "form";
        root.confirmRemoveId = "";
        root.errorMessage = "";
        root.editingId = account ? account.id : "";
        nameField.text = account ? (account.name || "") : "";
        urlField.text = account ? (account.url || "") : "";
        usernameField.text = account ? (account.username || "") : "";
        passwordField.text = "";
        (account ? nameField : urlField).input.forceActiveFocus();
    }

    // Escape and Back step out of the form first, then out of the manager.
    function back() {
        if (root.busy)
            return;
        if (root.mode === "form")
            showList();
        else
            close();
    }

    function submit() {
        if (root.busy)
            return;
        if (urlField.text.trim() === "" || usernameField.text.trim() === "") {
            root.errorMessage = "Enter the server address and your username.";
            return;
        }
        if (root.editingId === "" && passwordField.text.trim() === "") {
            root.errorMessage = "Enter an app password.";
            return;
        }
        root.errorMessage = "";
        root.saveRequested(root.editingId, nameField.text.trim(), urlField.text.trim(), usernameField.text.trim(), passwordField.text);
    }

    function hostOf(url) {
        let m = String(url || "").match(/^https?:\/\/([^\/]+)/i);
        return m ? m[1] : String(url || "");
    }

    // A labelled single-line text box, the same as the New Event form's.
    component Field: Column {
        id: fieldRoot
        property string label: ""
        property string placeholder: ""
        property alias text: fieldInput.text
        property alias input: fieldInput
        property alias echoMode: fieldInput.echoMode

        width: parent ? parent.width : 0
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
                Keys.onEscapePressed: root.back()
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

    // A small rounded text button; primary ones are filled.
    component Button: Rectangle {
        id: buttonRoot
        property string label: ""
        property bool primary: false
        property bool danger: false
        property bool active: true
        signal clicked()

        width: buttonText.implicitWidth + 28
        height: 32
        radius: 8
        opacity: active ? 1.0 : 0.5
        color: primary ? (buttonMouse.containsMouse ? Theme.secondary : Theme.primary)
                       : (buttonMouse.containsMouse ? Theme.surfaceVariant : Theme.surface)

        Behavior on color { ColorAnimation { duration: 150 } }

        Text {
            id: buttonText
            anchors.centerIn: parent
            text: buttonRoot.label
            font.pixelSize: Fonts.px(12)
            font.bold: true
            font.family: Fonts.family
            color: buttonRoot.primary ? Theme.colorOnPrimary : (buttonRoot.danger ? Theme.error : Theme.colorOnSurface)
        }

        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: buttonRoot.active
            cursorShape: Qt.PointingHandCursor
            onClicked: buttonRoot.clicked()
        }
    }

    // Escape outside the text boxes; the boxes handle it themselves.
    Item {
        id: keyHandler
        focus: true
        Keys.onEscapePressed: root.back()
    }

    Rectangle {
        id: card
        anchors.fill: parent
        color: Theme.background
        radius: 20
        border.color: Theme.outline
        border.width: 1

        // Clicking the card's empty areas takes the focus out of the text
        // boxes, so Escape still steps back.
        MouseArea {
            anchors.fill: parent
            onClicked: keyHandler.forceActiveFocus()
        }

        Flickable {
            anchors.fill: parent
            anchors.margins: 25
            contentWidth: width
            contentHeight: content.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: content
                width: parent.width
                spacing: 14

                Text {
                    width: parent.width - 30
                    text: root.mode === "list" ? "Nextcloud Accounts"
                          : (root.editingId === "" ? "Add Nextcloud Account" : "Edit Nextcloud Account")
                    font.pixelSize: Fonts.px(20)
                    font.bold: true
                    font.family: Fonts.headerFamily
                    color: Theme.colorOnBackground
                    elide: Text.ElideRight
                }

                // ---- List ----

                Text {
                    width: parent.width
                    visible: root.mode === "list" && root.accounts.length === 0
                    text: "No Nextcloud account yet. Add one to see its calendars here."
                    font.pixelSize: Fonts.px(12)
                    font.family: Fonts.family
                    font.italic: true
                    color: Theme.colorOnSurfaceVariant
                    wrapMode: Text.WordWrap
                }

                Repeater {
                    model: root.mode === "list" ? root.accounts : []

                    Rectangle {
                        required property var modelData

                        readonly property bool confirming: root.confirmRemoveId === modelData.id

                        width: content.width
                        height: 58
                        radius: 10
                        color: Theme.surfaceVariant
                        opacity: modelData.enabled !== false ? 1.0 : 0.6

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            anchors.right: rowButtons.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                width: parent.width
                                text: (modelData.name || ("Nextcloud - " + modelData.username))
                                      + (modelData.enabled === false ? "  (disabled)" : "")
                                font.pixelSize: Fonts.px(13)
                                font.bold: true
                                font.family: Fonts.family
                                color: Theme.colorOnBackground
                                elide: Text.ElideRight
                            }

                            Text {
                                width: parent.width
                                text: modelData.username + " · " + root.hostOf(modelData.url)
                                font.pixelSize: Fonts.px(11)
                                font.family: Fonts.family
                                color: Theme.colorOnSurfaceVariant
                                elide: Text.ElideMiddle
                            }
                        }

                        Row {
                            id: rowButtons
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Button {
                                label: confirming ? "Keep" : "Edit"
                                active: !root.busy
                                onClicked: {
                                    if (confirming)
                                        root.confirmRemoveId = "";
                                    else
                                        root.showForm(modelData);
                                }
                            }

                            Button {
                                label: confirming ? (root.busy ? "Removing..." : "Remove it") : "Remove"
                                danger: true
                                active: !root.busy
                                onClicked: {
                                    if (confirming) {
                                        root.errorMessage = "";
                                        root.removeRequested(modelData.id);
                                    } else {
                                        root.confirmRemoveId = modelData.id;
                                    }
                                }
                            }
                        }
                    }
                }

                // ---- Form ----

                Column {
                    width: parent.width
                    spacing: 14
                    visible: root.mode === "form"

                    Text {
                        width: parent.width
                        text: "Use an app password, created in Nextcloud under Settings → Security → Devices & sessions."
                        font.pixelSize: Fonts.px(11)
                        font.family: Fonts.family
                        color: Theme.colorOnSurfaceVariant
                        wrapMode: Text.WordWrap
                    }

                    Field {
                        id: urlField
                        label: "Server (address or full CalDAV URL)"
                        placeholder: "https://cloud.example.com"
                    }

                    Field {
                        id: usernameField
                        label: "Username"
                        placeholder: "alice"
                    }

                    Field {
                        id: passwordField
                        label: root.editingId === "" ? "App password" : "App password (blank keeps the current one)"
                        placeholder: root.editingId === "" ? "xxxxx-xxxxx-xxxxx-xxxxx-xxxxx" : "unchanged"
                        echoMode: TextInput.Password
                    }

                    Field {
                        id: nameField
                        label: "Label (optional)"
                        placeholder: usernameField.text.trim() !== "" ? "Nextcloud - " + usernameField.text.trim() : "Work"
                    }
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
                    height: 34

                    Button {
                        anchors.left: parent.left
                        visible: root.mode === "list"
                        label: "+ Add account"
                        active: !root.busy
                        onClicked: root.showForm(null)
                    }

                    Row {
                        anchors.right: parent.right
                        spacing: 10

                        Button {
                            label: root.mode === "list" ? "Done" : "Back"
                            active: !root.busy
                            onClicked: root.back()
                        }

                        Button {
                            visible: root.mode === "form"
                            primary: true
                            active: !root.busy
                            label: root.busy ? "Connecting..." : (root.editingId === "" ? "Add" : "Save")
                            onClicked: root.submit()
                        }
                    }
                }
            }
        }
    }
}
