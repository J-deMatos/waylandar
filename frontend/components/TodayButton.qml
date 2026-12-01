import QtQuick
import ".."

// A small pill that takes an infinite CalendarList back to today. It shows only
// while today is out of view, with an arrow pointing the way, so it costs
// nothing while the list is already on today. It sits over the list rather than
// in it, so it stays put while the list scrolls.
Rectangle {
    id: root

    property var list: null
    readonly property int direction: list ? list.todayDirection : 0

    // Keeps the arrow while fading out, when direction is already 0.
    property int shownDirection: 1
    onDirectionChanged: if (direction !== 0) shownDirection = direction

    width: label.implicitWidth + 20
    height: 24
    radius: 12
    color: Qt.alpha(Theme.background, 0.95)
    border.width: 1
    border.color: mouse.containsMouse ? Theme.primary : Theme.outline
    Behavior on border.color { ColorAnimation { duration: 150 } }

    opacity: direction !== 0 ? (mouse.containsMouse ? 1.0 : 0.85) : 0.0
    visible: opacity > 0
    Behavior on opacity { NumberAnimation { duration: 200 } }

    Text {
        id: label
        anchors.centerIn: parent
        text: (root.shownDirection < 0 ? "↑" : "↓") + "  Today"
        font.pixelSize: Fonts.px(11)
        font.bold: true
        font.family: Fonts.family
        color: mouse.containsMouse ? Theme.primary : Theme.colorOnSurfaceVariant
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.margins: -4
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (!root.list) return;
            root.list.lastInteraction = Date.now();
            root.list.goToday();
        }
    }
}
