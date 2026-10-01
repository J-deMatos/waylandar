pragma Singleton
import QtQuick

// Resolves the per-calendar colour the backend providers attach to every event
// (calendar_color) and to every calendar entry (color). Providers normalise to
// "#RRGGBB"; anything missing or malformed resolves to the theme colour the
// caller passes in, so a bad value never renders as plain black.
QtObject {
    readonly property var hexPattern: /^#(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$/

    function resolve(color, fallback) {
        if (color === undefined || color === null)
            return fallback;
        var c = String(color).trim();
        return hexPattern.test(c) ? c : fallback;
    }
}
