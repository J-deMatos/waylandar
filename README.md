# Waylandar

[![GitHub Stars](https://img.shields.io/github/stars/samjoshuadud/waylandar?style=flat-square)](https://github.com/samjoshuadud/waylandar/stargazers)

A standalone Wayland Calendar widget and dashboard built with Quickshell (QML) and Python. Fully compatible with modern Wayland compositors like **Hyprland**, **niri**, and Sway.

Officially supports configuring **multiple concurrent accounts** for all providers: **Google Calendar**, **Nextcloud Calendar (CalDAV)**, **Apple iCloud Calendar**, **ICS Feed Subscriptions**, and **Local Directories** (for parsing local `.ics` files managed by vdirsyncer, Nextcloud Client, or custom scripts).

> **Note:** This is a fork of [samjoshuadud/waylandar](https://github.com/samjoshuadud/waylandar). The original is read-only. This version can also add and edit events in Nextcloud calendars, and it reworks the widget's agenda. Google, iCloud, ICS feeds and local directories stay read-only. See [What this fork changes](#what-this-fork-changes).

![Demo](assets/demo-v1.1.gif)

## Overview

Two modes:
- **waylandar-widget** — compact desktop widget showing your upcoming agenda, sits on your desktop via wlr-layer-shell
- **waylandar-dashboard** — full-month calendar overlay, toggled on demand

Background sync polls your calendars and fires `notify-send` notifications based on the reminder times you set per-event in Google Calendar or Nextcloud (e.g. "10 minutes before"). Themes automatically via [Matugen](https://github.com/InioX/matugen) if you use it.

---

## What this fork changes

This fork is built on the original's `main` branch after v1.5.0, so it includes everything the original offers. The additions focus on Nextcloud and on the widget's event list. Each one is described in more detail further down, and in full under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md).

**Adding and editing Nextcloud events.** The original only reads calendars.
- A **+** button in the widget header opens a New Event form. It saves to any Nextcloud calendar you can write to, and it handles all-day events too. See [Hyprland](#hyprland).
- To change an event, click it and then **Edit**. For a repeating event, only the occurrence you clicked changes. If someone changed the event elsewhere since the last sync, the save is refused, so their change is never overwritten.
- A **Manage Nextcloud** button in the Month dashboard adds, edits and removes Nextcloud accounts without the terminal wizard. It tests each connection before saving. See [Option A](#option-a-nextcloud-calendar-caldav).

**Event list.**
- The list keeps scrolling into earlier and later months. Each month starts with a banner, and past events stay in the list, dimmed. Keys move between events, days and months, and a button jumps back to today. See [Scrolling through months](#scrolling-through-months).
- Overlapping events are drawn as a stack with a pink outline, and an **Attend** button lets you pick one of them. The others are dimmed and their reminders stop. See [Overlapping events](#overlapping-events).
- All-day and multi-day events are drawn as a coloured line down the side of the list, across the days they cover. They no longer count as clashing with every event during those days.
- Today and tomorrow stand out: their headers show the date, and their cards are tinted.
- A **Month** button in the header opens the dashboard. A faint "Nextcloud ↗" link in the corner opens the Nextcloud Calendar web app.

**Widget.**
- An IPC call, `toggleOnTop`, raises the widget above your windows and sends it back to the desktop. Bind it to a key such as Super+T. On Hyprland, the raised widget also shows over fullscreen windows.
- The widget's height is a share of each monitor's height (`widget_height_ratio`, 90% by default). The original used 65% of the screen, capped at 800 px. See [Widget height](#widget-height).

**Reminders.** See [Reminders](#reminders).
- Notifications are marked critical and stay on screen until you dismiss them. They show the event's time and its calendar, and a later reminder for the same event replaces the earlier one.
- Events without a reminder of their own can get a default one (`default_reminder_minutes`, off unless you set it).
- Reminders on all-day events now count from local midnight rather than midnight UTC.

**Fixes to reading calendars.**
- The original replaced every CalDAV calendar's colour (Nextcloud, iCloud, Radicale) with its fallback palette. This fork keeps the server's colours, and the dots in the month grid use them too.
- WebCal subscriptions added in Nextcloud are now shown.
- An all-day event with an absolute alarm time, such as the placeholder alarm Apple Calendar adds, made a calendar lose all its events for that month. This affected ICS feeds and local directories as well as CalDAV. It is fixed.

**Wizard, command line and tests.**
- The wizard gains `[9]` Widget Height and `[10]` Default Reminder, and Exit moves to `[11]`.
- New `waylandar` subcommands do the work behind the forms: `create-event`, `edit-event` and `nextcloud-account`.
- Backend tests live in `backend/tests/` and run with `cd backend && uv run pytest`. They need no server.

---

## Installation

These commands install this fork, from its `nextcloud-agenda` branch. To install the original instead, follow [its README](https://github.com/samjoshuadud/waylandar#installation).

### NixOS (Recommended)

**Try it without installing:**
```bash
nix run github:J-deMatos/waylandar/nextcloud-agenda#waylandar-widget
```

**Declarative (flake.nix):**
```nix
inputs.waylandar = {
  url = "github:J-deMatos/waylandar/nextcloud-agenda";
  inputs.nixpkgs.follows = "nixpkgs";
};

outputs = { self, nixpkgs, waylandar, ... }: {
  nixosConfigurations.myhostname = nixpkgs.lib.nixosSystem {
    modules = [
      ({ pkgs, ... }: {
        nixpkgs.overlays = [ waylandar.overlays.default ];
        environment.systemPackages = [ pkgs.waylandar ];
      })
    ];
  };
};
```

**Imperative:**
```bash
nix profile install github:J-deMatos/waylandar/nextcloud-agenda
```

### Arch Linux

This fork is not on the AUR, so build the package locally. The `PKGBUILD` fetches the fork's `nextcloud-agenda` branch.

Waylandar runs as its own Quickshell config (`quickshell -p …`). It uses the `quickshell` binary already on the system. It does not need a second install. Niri shells such as DankMaterialShell (`dms-shell`) already depend on `extra/quickshell`. Leave that package in place. `quickshell-git` from the AUR conflicts with it and would replace the build your shell is running.

```bash
# Skip this if `pacman -Q quickshell` already succeeds (dms-shell, ii-niri, and similar).
sudo pacman -S quickshell

git clone -b nextcloud-agenda https://github.com/J-deMatos/waylandar.git
cd waylandar
makepkg -si
```

`quickshell-git` also satisfies the dependency, because that package provides `quickshell`. Keep whichever one the shell installed.

### Manual

Requirements: `quickshell`, `uv`

```bash
git clone -b nextcloud-agenda https://github.com/J-deMatos/waylandar.git
cd waylandar
quickshell -p frontend/widget.qml
```

---

## Configuration & Setup

Waylandar includes an interactive setup wizard that allows you to easily configure multiple accounts, enable or disable syncing per account, and manage your sync preferences.

Run the wizard from your terminal:
```bash
# Nix or Arch install
waylandar

# Manual / cloned repo
cd backend && uv run python sync.py
```

### Option A: Nextcloud Calendar (CalDAV)
When prompted in the wizard, simply provide:
1. Your Nextcloud CalDAV URL (e.g. `https://your-server.com/remote.php/dav`)
2. Your Nextcloud Username
3. An App Password (create this in Nextcloud Settings → Security → Devices & sessions)

You can also skip the wizard: open the **Month** dashboard and click **Manage Nextcloud** at the bottom of the calendar sidebar. From there you can add, edit and remove Nextcloud accounts, including several on different servers. For the server you can enter just the address (e.g. `https://your-server.com`). The connection is tested before anything is saved. The account manager opens in a small window of its own while the dashboard steps aside, so you can switch to your browser or password manager and copy each field in turn; clicking elsewhere does not close it, only **Done**, Escape or a save do. Super+T (the widget's `toggleOnTop` bind below) sends it to the desktop and brings it back, like the New Event form.

### Option B: Google Calendar
Waylandar uses OAuth 2.0 and requires your own Google Cloud credentials. One-time setup:

1. Go to [Google Cloud Console](https://console.cloud.google.com/) and create a project.
2. Enable the **Google Calendar API** for that project.
3. Under **APIs & Services → Credentials**, create an **OAuth 2.0 Client ID** (type: Desktop app).
4. Download the JSON and place it at `~/.config/waylandar/credentials.json`:
   ```bash
   mkdir -p ~/.config/waylandar
   mv ~/Downloads/your-credentials-file.json ~/.config/waylandar/credentials.json
   ```
5. **Important:** In your Google Cloud Console, go to the **OAuth consent screen** and click **Publish App**. If you leave it in "Testing" mode, Google will force your login token to expire every 7 days.
6. Run `waylandar` and follow the prompts to complete the Google login via your web browser.

### Option C: Apple iCloud Calendar
When prompted in the wizard, select Apple iCloud. You will need to provide:
1. Your Apple ID Email.
2. An App-Specific Password. 

Apple requires an App-Specific Password for third-party calendar access. To generate one:
1. Log into your Apple account at [account.apple.com](https://account.apple.com).
2. Navigate to **App-Specific Passwords** and generate a new password.
3. Paste the generated password into the terminal wizard when prompted. Do not use your main Apple ID password.

### Option D: ICS Feed Subscriptions
If your calendar provider is not natively supported but offers a public or secret `.ics` or `webcal://` share link (e.g., Proton Calendar, Microsoft Outlook, Yahoo Calendar, or standard holiday feeds), you can use the ICS Link option in the setup wizard.

You can subscribe to as many ICS feeds as you want. The widget will seamlessly merge them and color-code them appropriately.

### Option E: Local Directory (.ics files)
If you prefer to sync your calendar files manually using tools like `vdirsyncer`, Nextcloud Desktop, Syncthing, or custom bash scripts, you can point Waylandar to a local directory.

Waylandar acts as a decoupled filesystem parser. It will safely recurse through the folder you provide, bypass hidden metadata folders (like `.vdirsyncer/`), and instantly sync any `.ics` files it finds directly into the widget UI. You remain fully responsible for downloading/syncing those files via your external tool of choice.

### Enabled vs. Selected
These are two separate switches:
- **Enabled / Disabled** (setup wizard, or the account toggle in the dashboard sidebar): controls whether an account is **synced** at all. Disabled accounts are not fetched.
- **Calendar checkboxes** (dashboard sidebar): only **show or hide** a calendar's events in the view. Unchecked calendars keep syncing. This is stored in `~/.cache/waylandar/selected_cals.json`, not in your config.

So an account can show `[Enabled]` in the wizard while its calendars are unchecked in the dashboard. Check them in the sidebar to show their events.

### Time Format (12-hour / 24-hour)
Waylandar defaults to 12-hour time format (`"12h"`). You can switch to 24-hour format (`"24h"`) either through the interactive setup wizard (`[8] Change Time Format`) or by setting `"time_format": "24h"` in `~/.config/waylandar/config.json`.

---

## Usage

### Hyprland

Auto-start the widget on login:
```conf
# ~/.config/hypr/hyprland.conf
exec-once = waylandar-widget
```

Bind the dashboard to a key:
```conf
bind = SUPER, C, exec, waylandar-dashboard
```

Raise the widget above your windows, and send it back to the desktop, with one key:
```conf
bind = SUPER, T, exec, quickshell ipc -p ~/.config/waylandar/frontend/widget.qml call widget toggleOnTop
```
While raised, the widget stays above ordinary windows. It only takes keyboard focus while the pointer is over it, so you can keep typing in the app underneath. On Hyprland it also shows over a fullscreen window: while the workspace on a monitor has one, the widget moves to the Overlay layer there, and back once the window leaves fullscreen. On other compositors fullscreen windows still cover it. The Month dashboard still opens above it.

The **+** button opens the New Event form in its own window just left of the widget, raising the widget with it. The form is only as big as the form itself, so your other windows stay usable while it is open, to look up whatever the event needs. Clicking elsewhere never closes it; only Cancel, its ✕ button, Escape, or a successful save do. While it is open, Super+T raises and lowers the form and the widget together. If opening the form is what raised the widget, closing it puts the widget back on the desktop. It goes back to the desktop when the widget restarts. `setOnTop true|false` and `isOnTop` are also available, for scripts.

Tick **All day** beside the date for an event without times; it covers that day, and a reminder on it counts its minutes back from the start of the day.

To change an event, click it in the list and then **Edit**. The same form opens, filled in with the event's title, date, times, reminder and description. Edit is offered only on events in Nextcloud calendars you can write to. For a repeating event, only the occurrence you clicked changes; the rest of the series stays as it is. An event keeps its calendar and how many days it spans: changing the date moves the whole event, and switching **All day** on or off keeps the same days. If the event was changed somewhere else since the last sync, the save is refused rather than overwriting that change; sync and try again.

> If you installed manually, replace `waylandar-widget` / `waylandar-dashboard` with `quickshell -p /path/to/waylandar/frontend/widget.qml`, and use that same path after `quickshell ipc -p`.

### Niri

Same launchers. Niri’s shell (DankMaterialShell, ii, and others) keeps its own Quickshell config. Waylandar starts a second process against a different path, so the bar stays up.

```kdl
// ~/.config/niri/config.kdl
spawn-at-startup "waylandar-widget"

binds {
    Mod+C { spawn "waylandar-dashboard"; }
}
```

### Widget height

The widget stretches vertically to a fraction of each monitor's height (90% by default), with the remaining space split into equal gaps above and below. On a mixed monitor setup every screen shows the widget at the same relative size; a taller screen simply lists more events. Bars and other panels are respected, so the widget never sits under them.

Change the fraction with option `[9]` in the `waylandar` wizard, or set it directly in `~/.config/waylandar/config.json`:
```json
"widget_height_ratio": 0.8
```
Values from `0.3` to `1.0` are accepted; the widget picks the change up live.

---

## Scrolling through months

The widget's list never ends: scroll past the last event and the next month loads, scroll above the first and the previous one does. Each month opens with its name as a banner, and events that are already over stay in the list, dimmed. The widget still opens on today, and returns there after five minutes left alone without the pointer over it. Whenever today is scrolled out of view, a small **↑ Today** or **↓ Today** button appears at the bottom of the list, pointing the way; click it to jump back.

With the pointer over the widget:

| Key | Moves to |
| --- | --- |
| Down / Up | the next / previous event |
| Right / Left | the next / previous day |
| Page Down | the start of the next month |
| Page Up | the start of the previous month |
| Home | today |

The widget takes keyboard focus the way your compositor focuses windows, so with focus-follows-mouse the keys work as soon as the pointer is over it, and otherwise after a click. The same moves are available over IPC, for binding to keys that work without the pointer there: `nextMonth`, `previousMonth` and `today`, called like `toggleOnTop` above.

Months other than the current one are fetched the first time you reach them, from the cache first, and refreshed with every sync. In the Month view, Page Down and Page Up switch to the next and previous month.

---

## Overlapping events

Timed events that collide are drawn stacked, one tucked under the next, and the whole stack gets a pink aura around its outside, in both the widget and the dashboard agenda. Each card in the stack carries an **Attend** button. Pick one: it turns into **✓ Going**, the events it overlaps are dimmed and stop sending reminders, and the aura goes away. Click **Attend** on a dimmed event to switch, or **✓ Going** to undo the choice.

Choices are remembered per event in `~/.cache/waylandar/attendance.json` and expire a day after the event. Only the events you attend are stored, so if a new event later lands on top of one you are attending, the clash is flagged again. All-day events never count as overlapping.

The aura colour is `conflict` in `Theme.qml` (with `colorOnConflict` for the button text). It is a fixed pink rather than a wallpaper colour; change it there, or in `theme_template.qml` if you use Matugen.

---

## Reminders

While the widget runs, it sends a desktop notification at each reminder time set on an event (e.g. "15 minutes before" in Nextcloud). Reminders are sent as critical notifications that never expire, so they stay on screen until you dismiss them, in your notification daemon's urgent style. The body shows the countdown, the event's time span and its calendar, behind a dot in the calendar's colour. A second reminder for the same event replaces the first rather than stacking up beside it.

Events without a reminder of their own, typical of subscribed feeds, can get a default one. Set it with option `[10]` in the `waylandar` wizard, or directly in `~/.config/waylandar/config.json`:
```json
"default_reminder_minutes": 10
```
`0` rings when the event starts; remove the key (or answer `off` in the wizard) to turn it off, which is the default. It applies only to timed events in the widget's Upcoming Schedule, so calendars you have hidden never ring, and all-day events are left alone. An event card's reminder line says `(default)` when the reminder comes from this setting.

---

## Fonts (Optional)

Fonts are set in `~/.config/waylandar/frontend/Theme.qml` next to the colours:

```qml
property string fontFamily: "Inter"          // body text
property string headerFontFamily: fontFamily // titles: month name, "Upcoming Schedule", "Calendars", "Agenda"
property real fontScale: 1.0                 // multiplies every text size, e.g. 1.15
```

Use family names as fontconfig reports them (`fc-list : family`); an empty string means the system default font. A `Theme.qml` without these lines keeps the previous look.

If you use Matugen, `Theme.qml` is regenerated from your wallpaper, so set these in `theme_template.qml` instead. See [Matugen Theming](#matugen-theming-optional) below.

## Matugen Theming (Optional)

On first run, Waylandar extracts a QML theme template to `~/.config/waylandar/theme_template.qml`. To keep colors in sync with your wallpaper, add this to `~/.config/matugen/config.toml`:

```toml
[templates.waylandar]
input_path = "~/.config/waylandar/theme_template.qml"
output_path = "~/.config/waylandar/frontend/Theme.qml"
```

Because Matugen regenerates `Theme.qml` from the template, the template is where Matugen users change anything that isn't a wallpaper colour. It is yours to edit and is preserved across upgrades. Delete it if you ever want the packaged version back.

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Please disclose AI-assisted PRs in the description.

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for release notes and version history.

## License

MIT — see [LICENSE](LICENSE).
