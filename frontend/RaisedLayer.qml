pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The layer-shell layer for a surface raised by Super+T (toggleOnTop): the
// widget, the New Event form and the Nextcloud account manager.
//
// Top puts it above ordinary windows and leaves the Month dashboard, an Overlay
// surface, above it. A fullscreen window, though, is drawn over the whole Top
// layer, so on Hyprland, while the workspace shown on a screen has one, the
// raised surface goes to Overlay on that screen to stay in view. It returns
// to Top when the window leaves fullscreen or another workspace is shown.
// A dashboard opened after that is still drawn above it, as the newer surface
// on the same layer. Other compositors always get Top.
Singleton {
    // Checked first so that the Hyprland singleton, which connects to
    // Hyprland's socket, is never created on other compositors.
    readonly property bool onHyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")

    // Called from bindings, which then follow the screen's active workspace
    // and its fullscreen state.
    function forScreen(screen) {
        if (!onHyprland || !screen)
            return WlrLayer.Top;
        const monitor = Hyprland.monitorFor(screen);
        const workspace = monitor ? monitor.activeWorkspace : null;
        return workspace && workspace.hasFullscreen ? WlrLayer.Overlay : WlrLayer.Top;
    }
}
