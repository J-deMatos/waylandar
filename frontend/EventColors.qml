pragma Singleton
import QtQuick

// Resolves the per-calendar colour the backend providers attach to every event
// (calendar_color) and to every calendar entry (color). Providers normalise to
// "#RRGGBB"; anything missing or malformed resolves to the theme colour the
// caller passes in, so a bad value never renders as plain black.
QtObject {
    readonly property var hexPattern: /^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$/

    // Pink for events that overlap in time, and the text drawn on it. A user's
    // Theme.qml is kept across upgrades and may predate these properties, so
    // they fall back to the packaged values.
    readonly property color conflict: Theme.conflict !== undefined ? Theme.conflict : "#ff7eb6"
    readonly property color onConflict: Theme.colorOnConflict !== undefined ? Theme.colorOnConflict : "#3b0a1f"

    // Card backgrounds for today and tomorrow. A theme without them gets the
    // same washes derived from its own primary and tertiary colours.
    readonly property color todaySurface: Theme.todaySurface !== undefined ? Theme.todaySurface : Qt.alpha(Theme.primary, 0.16)
    readonly property color tomorrowSurface: Theme.tomorrowSurface !== undefined ? Theme.tomorrowSurface : Qt.alpha(Theme.tertiary, 0.11)

    // The hover shade of a card surface: a stronger wash of the same colour,
    // or a lighter one when the surface is already opaque.
    function hover(surface) {
        if (surface.a >= 0.9) return Qt.lighter(surface, 1.12);
        return Qt.alpha(surface, Math.min(1, surface.a * 1.5 + 0.04));
    }

    function resolve(color, fallback) {
        if (color === undefined || color === null)
            return fallback;
        var c = String(color).trim();
        return hexPattern.test(c) ? c : fallback;
    }
}
