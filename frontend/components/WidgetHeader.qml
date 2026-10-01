import QtQuick
import Quickshell
import ".."

Item {
    id: root
    width: parent.width
    height: 45
    
    property int calendarCount
    property int minutesUntilSync
    property bool isSyncing
    
    signal syncRequested()
    signal addRequested()
    signal dashboardRequested()

    Column {
        anchors.left: parent.left
        anchors.right: countdownText.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 4
        
        Text {
            width: parent.width
            text: "Upcoming Schedule"
            font.pixelSize: Fonts.px(18)
            font.bold: true
            font.family: Fonts.headerFamily
            color: Theme.colorOnBackground
            elide: Text.ElideRight
        }
        
        Text {
            width: parent.width
            text: root.calendarCount > 0 ? root.calendarCount + " Active Calendars" : ""
            font.pixelSize: Fonts.px(12)
            font.family: Fonts.family
            color: Theme.tertiary
            visible: root.calendarCount > 0
            elide: Text.ElideRight
        }
    }

    Text {
        id: countdownText
        anchors.right: addButton.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: root.isSyncing ? "" : "Syncs in " + root.minutesUntilSync + "m"
        font.pixelSize: Fonts.px(12)
        font.family: Fonts.family
        font.italic: true
        color: Theme.colorOnSurfaceVariant
        elide: Text.ElideRight
        visible: root.width > 280
    }

    Rectangle {
        id: addButton
        anchors.right: monthButton.left
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 26
        height: 26
        radius: 6
        color: addMouseArea.containsMouse ? Theme.surfaceVariant : Theme.surface

        Behavior on color { ColorAnimation { duration: 150 } }

        Text {
            anchors.centerIn: parent
            text: "+"
            font.pixelSize: Fonts.px(16)
            font.bold: true
            font.family: Fonts.family
            color: Theme.primary
        }

        MouseArea {
            id: addMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.addRequested()
        }
    }

    Rectangle {
        id: monthButton
        anchors.right: syncButton.left
        anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        width: 52
        height: 26
        radius: 6
        color: monthMouseArea.containsMouse ? Theme.surfaceVariant : Theme.surface

        Behavior on color { ColorAnimation { duration: 150 } }

        Text {
            anchors.centerIn: parent
            text: "Month"
            font.pixelSize: Fonts.px(12)
            font.bold: true
            font.family: Fonts.family
            color: Theme.primary
        }

        MouseArea {
            id: monthMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.dashboardRequested()
        }
    }

    Rectangle {
        id: syncButton
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 50
        height: 26
        radius: 6
        color: syncMouseArea.containsMouse ? Theme.surfaceVariant : Theme.surface
        
        Behavior on color { ColorAnimation { duration: 150 } }

        Text {
            anchors.centerIn: parent
            text: "Sync"
            font.pixelSize: Fonts.px(12)
            font.bold: true
            font.family: Fonts.family
            color: root.isSyncing ? Theme.colorOnSurfaceVariant : Theme.primary
        }

        MouseArea {
            id: syncMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.syncRequested()
        }
    }
}
