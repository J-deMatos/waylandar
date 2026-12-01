pragma Singleton
import QtQuick

QtObject {
    // Fonts. Family names as fontconfig knows them (fc-list : family); an empty
    // string uses the system default font. headerFontFamily is used for titles
    // (month name, "Upcoming Schedule", "Calendars", "Agenda"), fontFamily for
    // everything else. fontScale multiplies every text size.
    property string fontFamily: "Inter"
    property string headerFontFamily: fontFamily
    property real fontScale: 1.0

    property color background: Qt.alpha("{{colors.background.default.hex}}", 0.90)
    property color colorOnBackground: "{{colors.on_background.default.hex}}"
    
    property color surface: Qt.alpha("{{colors.surface.default.hex}}", 0.10)
    property color surfaceVariant: Qt.alpha("{{colors.surface_variant.default.hex}}", 0.20)
    property color colorOnSurface: "{{colors.on_surface.default.hex}}"
    property color colorOnSurfaceVariant: "{{colors.on_surface_variant.default.hex}}"
    
    property color primary: "{{colors.primary.default.hex}}"
    property color colorOnPrimary: "{{colors.on_primary.default.hex}}"
    
    property color secondary: "{{colors.secondary.default.hex}}"
    property color tertiary: "{{colors.tertiary.default.hex}}"
    
    property color outline: Qt.alpha("{{colors.outline.default.hex}}", 0.20)
    property color outlineVariant: Qt.alpha("{{colors.outline_variant.default.hex}}", 0.10)
    property color error: "{{colors.error.default.hex}}"
    property color errorContainer: "{{colors.error_container.default.hex}}"
    property color colorOnErrorContainer: "{{colors.on_error_container.default.hex}}"

    // Overlapping events: the aura around a stack of cards that collide in
    // time, and the text on the Attend button inside it. A fixed pink rather than a wallpaper
    // colour, so the warning reads the same on every theme.
    property color conflict: "#ff7eb6"
    property color colorOnConflict: "#3b0a1f"

    // Card backgrounds by day. Today is washed with the primary colour and
    // tomorrow with the tertiary, so the next two days read differently at a
    // glance; later days sit on the plain surface.
    property color todaySurface: Qt.alpha("{{colors.primary.default.hex}}", 0.16)
    property color tomorrowSurface: Qt.alpha("{{colors.tertiary.default.hex}}", 0.11)
}
