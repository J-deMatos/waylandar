import QtQuick
import ".."

// One event in the agenda list. The root is a plain Item so that the pink aura
// of an overlapping event can be painted outside the clipped card body, and so
// a card can paint taller than the room it claims in the ListView: cards that
// collide in time are stacked, each tucked under the next like a fan of paper.
Item {
    id: root

    property var eventData: null
    property bool isExpanded: false
    property string timeFormat: "12h"

    // Stacking, set by CalendarList from Attendance.annotate().
    property bool inStack: false       // part of a cluster of overlapping events
    property bool overlapsNext: false  // the next card is drawn over this one's foot
    property bool frameTop: true       // this card is the top of its stack
    property bool frameBottom: true    // this card is the bottom of its stack
    property real fanOffset: 0         // how far right this card sits in the stack
    property real fanTotal: 0          // width the whole stack gives up to the fan
    property real viewSpacing: 0       // the ListView's spacing, reclaimed when tucked

    // Choice state, derived by Attendance.
    property bool liveConflict: false  // unresolved: Attend button offered
    property bool blockLive: false     // any card in this stack is unresolved: aura on
    property bool attending: false
    property bool skipped: false

    // How loudly the card speaks: 0 for today, 1 for tomorrow, 2 for later
    // days. Today is a little bigger and sits on a brighter surface, tomorrow
    // is halfway there, and later days can be faded by the list (quiet) so the
    // next day or two carry the eye.
    property int tier: 2
    property bool quiet: false
    // The event is over. Kept in the list, dimmed, so the infinite list can be
    // scrolled back through; it offers no choices any more.
    property bool past: false
    // Whether the expanded card offers Edit (a Nextcloud event the user can
    // write to).
    property bool editable: false

    signal toggleExpand()
    signal attendRequested()
    signal editRequested()

    readonly property int auraPad: 6   // room kept at the sides for the aura
    readonly property int tuck: 18     // how much of this card the next one covers
    readonly property int rowHeight: tier === 0 ? 60 : 55
    readonly property real baseHeight: isExpanded ? Math.max(rowHeight + 55, rowHeight + 25 + expandedDetails.height) : rowHeight

    // What the ListView lays the next item out from. A tucked card gives back
    // the list spacing as well, so its successor starts exactly at baseHeight.
    height: overlapsNext ? baseHeight - viewSpacing : baseHeight
    Behavior on height { NumberAnimation { duration: 250; easing.type: Easing.OutQuart } }

    // Aura: concentric rings fading outwards around the whole stack, not around
    // each card, so nothing pink runs along the seams between stacked cards.
    // Each card paints the slice of the frame beside itself and the slices
    // abut, so the frame reads as one shape however many cards are stacked.
    // The rings are rounded rectangles taller than the slice, clipped to it:
    // corners show only on the top and bottom card. Rings rather than a fill,
    // because the card bodies are translucent.
    Item {
        id: frameSlice
        visible: root.blockLive
        x: 0
        width: root.width
        y: root.frameTop ? -root.auraPad : 0
        // Down to the next card's top when tucked, else to this card's foot.
        height: (root.frameTop ? root.auraPad : 0)
                + (root.frameBottom ? card.height : root.height + root.viewSpacing)
                + (root.frameBottom ? root.auraPad : 0)
        clip: true

        Repeater {
            model: 3

            Rectangle {
                required property int index
                readonly property real inset: 1.5 + index * 2
                readonly property real topInRoot: root.frameTop ? -inset : -1000
                readonly property real bottomInRoot: root.frameBottom ? card.height + inset : 1000

                x: root.auraPad - inset
                width: root.width - 2 * root.auraPad + 2 * inset
                y: topInRoot - frameSlice.y
                height: bottomInRoot - topInRoot
                radius: card.radius + inset
                color: "transparent"
                border.width: 2
                border.color: Qt.alpha(EventColors.conflict, [0.55, 0.28, 0.12][index])
            }
        }
    }

    Rectangle {
        id: card
        x: root.inStack ? root.auraPad + root.fanOffset : 0
        width: root.inStack ? root.width - 2 * root.auraPad - root.fanTotal : root.width
        height: root.baseHeight + (root.overlapsNext ? root.tuck : 0)
        Behavior on height { NumberAnimation { duration: 250; easing.type: Easing.OutQuart } }

        // Each tier has its own colour, not just its own size: today is a
        // wash of the theme's primary, tomorrow of its tertiary, later days
        // the plain surface. Hover deepens the same wash.
        readonly property color restColor: root.tier === 0 ? EventColors.todaySurface
                                         : root.tier === 1 ? EventColors.tomorrowSurface
                                         : Theme.surface
        color: cardMouseArea.containsMouse
               ? (root.tier === 2 ? Theme.surfaceVariant : EventColors.hover(restColor))
               : restColor
        radius: 12
        clip: true

        // A hairline so stacked, translucent cards keep a visible edge where
        // they overlap. Never pink: the aura belongs to the stack's outline.
        border.width: root.inStack ? 1 : 0
        border.color: Theme.outline

        // A skipped event stays in the list, dimmed, so the clash it lost to is
        // still visible and the choice can be reversed. Finished events dim
        // about as much; quiet (later-day) cards fade less.
        opacity: root.skipped ? 0.45 : root.past ? 0.5 : (root.quiet ? 0.72 : 1.0)
        Behavior on opacity { NumberAnimation { duration: 200 } }

        // Smoothly fades the color instead of snapping instantly
        Behavior on color { ColorAnimation { duration: 150 } }

        // Clicking the card toggles the expansion
        MouseArea {
            id: cardMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleExpand()
        }

        Item {
            id: topRow
            width: parent.width
            height: root.rowHeight
            anchors.top: parent.top

            // Left color accent bar
            Rectangle {
                id: accentBar
                width: root.tier === 0 ? 5 : 4
                height: root.tier === 0 ? 38 : 34
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                radius: 2
                color: EventColors.resolve(root.eventData ? root.eventData.calendar_color : null, Theme.tertiary)
            }

            // Text details container
            Column {
                spacing: 4
                anchors.left: accentBar.right
                anchors.leftMargin: 15
                anchors.right: attendPill.visible ? attendPill.left : parent.right
                anchors.rightMargin: attendPill.visible ? 10 : 16
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    text: root.eventData ? root.eventData.title : ""
                    font.pixelSize: Fonts.px(root.tier === 0 ? 15 : root.tier === 1 ? 14 : 13)
                    font.bold: true
                    font.family: Fonts.family
                    color: Theme.colorOnBackground
                    elide: Text.ElideRight
                    width: parent.width
                }

                Text {
                    text: {
                        let eventData = root.eventData;
                        if (!eventData) return "";
                        let isAllDay = eventData.start.length === 10;

                        let d = new Date(eventData.start);
                        if (isAllDay) {
                            let parts = eventData.start.split('-');
                            d = new Date(parts[0], parts[1] - 1, parts[2], 0, 0, 0);
                        }

                        let endD = eventData.end ? new Date(eventData.end) : d;
                        if (eventData.end && eventData.end.length === 10) {
                            let parts = eventData.end.split('-');
                            endD = new Date(parts[0], parts[1] - 1, parts[2], 23, 59, 59);
                        }

                        let loc = Qt.locale("en_US");
                        let fmt = (root.timeFormat === "24h") ? "HH:mm" : "h:mm AP";
                        let now = new Date();

                        let isOngoing = (d <= now && now <= endD);
                        let ongoingBadge = isOngoing ? "  🔴 (Ongoing)" : "";

                        if (isAllDay) {
                            return d.toLocaleDateString(loc, "ddd MMM d") + " (All Day) • " + (eventData.calendar_name || "Unknown") + ongoingBadge;
                        }

                        let timeRange = d.toLocaleTimeString(loc, fmt);
                        if (eventData.end && eventData.end !== eventData.start) {
                            timeRange += " - " + endD.toLocaleTimeString(loc, fmt);
                        }

                        return d.toLocaleDateString(loc, "ddd MMM d") + " at " + timeRange + " • " + (eventData.calendar_name || "Unknown") + ongoingBadge;
                    }
                    font.pixelSize: Fonts.px(root.tier === 0 ? 13 : root.tier === 1 ? 12 : 11)
                    font.family: Fonts.family
                    color: Theme.colorOnSurfaceVariant
                    elide: Text.ElideRight
                    width: parent.width
                }
            }

            // The choice. Pink and filled while the clash is unresolved, in the
            // theme's primary once this is the event being attended, and a quiet
            // outline on the event that lost, so the choice can be switched.
            Rectangle {
                id: attendPill
                visible: !root.past && (root.liveConflict || root.attending || root.skipped)
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                width: pillLabel.implicitWidth + 18
                height: 22
                radius: 11

                color: root.attending ? (pillMouse.containsMouse ? Theme.secondary : Theme.primary)
                     : root.liveConflict ? (pillMouse.containsMouse ? Qt.lighter(EventColors.conflict, 1.1) : EventColors.conflict)
                     : (pillMouse.containsMouse ? Qt.alpha(EventColors.conflict, 0.25) : "transparent")
                border.width: root.attending || root.liveConflict ? 0 : 1
                border.color: pillMouse.containsMouse ? EventColors.conflict : Theme.colorOnSurfaceVariant
                Behavior on color { ColorAnimation { duration: 150 } }

                Text {
                    id: pillLabel
                    anchors.centerIn: parent
                    text: root.attending ? "✓ Going" : "Attend"
                    font.pixelSize: Fonts.px(11)
                    font.bold: true
                    font.family: Fonts.family
                    color: root.attending ? Theme.colorOnPrimary
                         : root.liveConflict ? EventColors.onConflict
                         : Theme.colorOnSurface
                }

                MouseArea {
                    id: pillMouse
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.attendRequested()
                }
            }
        }

        // The expanding details container
        Item {
            id: expandedDetails
            anchors.top: topRow.bottom
            anchors.left: parent.left
            anchors.leftMargin: 35
            anchors.right: parent.right
            anchors.rightMargin: 16

            // Fades in smoothly as it drops down
            opacity: root.isExpanded ? 1.0 : 0.0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 200 } }

            height: detailCol.height + 15

            Column {
                id: detailCol
                width: parent.width
                spacing: 12

                Text {
                    text: {
                        let eventData = root.eventData;
                        if (!eventData || !eventData.reminders || eventData.reminders.length === 0) return "🔔 No reminder set.";
                        let textArr = eventData.reminders.map(r => r === 0 ? "At time of event" : r + " minutes before");
                        return "🔔 Reminder: " + textArr.join(", ") + (eventData.reminderIsDefault ? " (default)" : "");
                    }
                    font.pixelSize: Fonts.px(12)
                    font.family: Fonts.family
                    font.bold: true
                    color: Theme.tertiary
                    width: parent.width
                    wrapMode: Text.WordWrap
                }

                Text {
                    text: root.eventData && root.eventData.description ? root.eventData.description : "No additional description."
                    font.pixelSize: Fonts.px(12)
                    font.family: Fonts.family
                    color: Theme.colorOnSurfaceVariant
                    wrapMode: Text.WordWrap
                    width: parent.width
                }

                Row {
                    spacing: 8

                    // Beautiful Open in Browser Button
                    Rectangle {
                        width: 140
                        height: 32
                        radius: 6
                        color: linkMouseArea.containsMouse ? Theme.secondary : Theme.primary
                        Behavior on color { ColorAnimation { duration: 150 } }

                        Row {
                            anchors.centerIn: parent
                            spacing: 8
                            Text {
                                text: "Open in Browser"
                                font.pixelSize: Fonts.px(12)
                                font.bold: true
                                font.family: Fonts.family
                                color: Theme.colorOnPrimary
                            }
                        }

                        MouseArea {
                            id: linkMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.eventData && root.eventData.link) {
                                    Qt.openUrlExternally(root.eventData.link);
                                }
                            }
                        }
                    }

                    // Opens the event in the form beside the widget. Outlined
                    // rather than filled, so Open in Browser stays the main
                    // action.
                    Rectangle {
                        visible: root.editable
                        width: 70
                        height: 32
                        radius: 6
                        color: editMouseArea.containsMouse ? Theme.surfaceVariant : "transparent"
                        border.width: 1
                        border.color: editMouseArea.containsMouse ? Theme.primary : Theme.outline
                        Behavior on color { ColorAnimation { duration: 150 } }

                        Text {
                            anchors.centerIn: parent
                            text: "Edit"
                            font.pixelSize: Fonts.px(12)
                            font.bold: true
                            font.family: Fonts.family
                            color: Theme.primary
                        }

                        MouseArea {
                            id: editMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.editRequested()
                        }
                    }
                }
            }
        }
    }
}
