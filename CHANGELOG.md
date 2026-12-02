# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [Unreleased]

### Added
- Widget header buttons: **Month** opens the floating dashboard (month grid, calendar sidebar and agenda), and **+** opens a New Event form.
- Adding events to Nextcloud. The form takes a calendar, title, date, start/end time (or **All day**), an optional reminder and description, and writes the event over CalDAV via a new `waylandar create-event` subcommand. Times are stored as UTC so other clients read them correctly, and all-day events as plain dates (`VALUE=DATE`), and the widget resyncs as soon as the event is saved. Times can be typed short, with missing zeros filled in wherever only one reading is possible: `9`, `14` or `9:` mean on the hour, and `930` or `1430` take the last two digits as minutes (`9:5`, which could be 9:05 or 9:50, is refused). Dates may drop leading zeros (`2026-1-5`). Each field shows the full form once you leave it, and impossible times and dates such as `25:00` or `2026-2-30` are caught in the form instead of being sent to the server. Only Nextcloud is writable; the other providers stay read-only and their calendars are not offered in the form.
- Editing Nextcloud events from the widget. An expanded card has an **Edit** button next to **Open in Browser**. It opens the New Event form filled in with the event, and **Save** writes the change over CalDAV through a new `waylandar edit-event <json>` subcommand. The event is found by its UID, which CalDAV events now carry (`uid`, plus `recurrence_id` for an occurrence of a repeating event). Editing an occurrence of a repeating event changes only that occurrence, by adding or updating its override; the series is untouched. Times stay in the zone the event was stored in, so its `TZID` remains valid. The event keeps its calendar and the number of days it spans, also when **All day** is switched: an overnight event made all-day covers both days, and a three-day trip made timed ends on its third day. A reminder or description left as the form showed it is not rewritten, so several reminders or a multi-line description survive an edit of the title. The write is sent with the event's ETag, so a copy changed elsewhere since the last sync is refused instead of overwritten. Edit is offered only on events in writable calendars of enabled Nextcloud accounts. Covered by `backend/tests/test_caldav_edit_event.py`.
- A default reminder for events that have none, set with `default_reminder_minutes` in `config.json` or option `[10]` in the wizard (Exit moves to `[11]`). It is off unless set, and applies only to timed events in the widget's Upcoming Schedule, so hidden calendars and all-day events never ring. Cards show `(default)` after a reminder that comes from it. Covered by `backend/tests/test_default_reminder.py`.
- Infinite scrolling in the widget. The event list now covers a window of whole months that grows as you scroll past either end: the next or previous month is fetched on demand (its cache file first, then a fresh `waylandar <year> <month>` sync) and refreshed with every regular sync. Each month opens with a banner, past events stay in the list dimmed (and no longer count as clashes), and the view stays put while months load above or below it. **Down** / **Up** step one event and **Right** / **Left** one day; **Page Down** and **Page Up** jump to the start of the next and previous month, waiting for the month to load if needed and passing over empty months; **Home** returns to today, as does a small **↑ Today** / **↓ Today** button that appears at the bottom of the list only while today is out of view. The widget opens on today and returns there after five minutes left alone without the pointer over it. The same moves are exposed over IPC as `nextMonth`, `previousMonth` and `today`. The widget offers keyboard focus only while the pointer is over it, so the compositor's usual rule (hover or click) decides when the keys reach it. In the Month dashboard, Page Down and Page Up switch months.
- A toggle that raises the widget above ordinary windows and sends it back to the desktop, for keeping the schedule in view while working in another app. It is exposed over Quickshell IPC, so a single compositor bind drives it: `quickshell ipc -p ~/.config/waylandar/frontend/widget.qml call widget toggleOnTop` (also `setOnTop true|false` and `isOnTop`). Raised, the widget moves from the Bottom to the Top layer-shell layer on every monitor (on Hyprland, to Overlay on a monitor whose workspace has a fullscreen window, so it shows over fullscreen apps too; the New Event form and the Nextcloud account manager follow the same rule), takes keyboard focus only while the pointer is over it, and stays below the Month dashboard and New Event form. It resets to the desktop when the widget restarts.
- Overlapping events are flagged and the widget asks which one you are attending. Timed events that collide are drawn physically stacked, each tucked under the next and fanned to the right, and the stack as a whole gets a single pink aura around its outside, with nothing pink along the seams between the cards. This applies in both the widget and the dashboard agenda. Each card in an unresolved clash carries an **Attend** button; choosing one marks it **✓ Going**, dims the events it overlaps, and drops their reminders. The choice can be switched from a dimmed card or undone by clicking **✓ Going** again. Choices are keyed per event instance in `~/.cache/waylandar/attendance.json`, shared by the widget and dashboard, and pruned once the event is a day old. Only attended events are stored, so a newly synced event that lands on top of one you are attending flags the clash again instead of being silently skipped. All-day events, and timed events lasting about a day or more, never count as overlapping. New theme colours `conflict` and `colorOnConflict` (fixed pink, with fallbacks for a `Theme.qml` that predates them) control the aura and button.
- All-day events, and timed events lasting about a day or more (a conference, a trip), are drawn as spans in the widget and the dashboard agenda: a normal card at their start, then a line in their calendar's colour running down a gutter left of the cards, past every event that starts before the span ends. Concurrent spans each get their own lane. Only the cards and day headers with a line beside them step aside, and only as far as their outermost lane needs; every other card keeps the full width. Such events no longer flag every event they cover as a clash.
- A tiny "Nextcloud ↗" link in the bottom corner of the widget's event list that opens the Calendar web app of each enabled Nextcloud account in the browser. It overlays the list rather than taking a row of its own. The URL is derived from the account's CalDAV URL, so no extra configuration is needed. Nearly invisible until hovered; hidden when no Nextcloud account is enabled.
- A Nextcloud account manager in the Month dashboard. A **Manage Nextcloud** button at the bottom of the calendar sidebar opens a dialog that lists every Nextcloud account (any number, on any number of servers) and lets you add, edit (label, server, username, app password) or remove them, with a confirmation step before removing. The dialog is a window of its own size, opened above other windows while the dashboard steps aside, so the server address, username and app password can be copied from other apps one at a time; clicking elsewhere never closes it, only **Done**, Escape or a save do, and the dashboard comes back when it closes. Like the New Event form, `toggleOnTop` (Super+T) sends it to the desktop and brings it back: the widget passes the toggle on to the dashboard, which also answers `quickshell ipc -p <path to dashboard.qml> call dashboard toggleOnTop` directly. New or changed credentials are tested before anything is saved, a bare server address gets `/remote.php/dav` added, and the calendars of a newly added account start out selected. The dialog drives a new `waylandar nextcloud-account <add|update|remove>` subcommand. It reads the account as JSON from the `WAYLANDAR_ACCOUNT` environment variable, so the app password never appears in the process list. Covered by `backend/tests/test_nextcloud_account_manager.py`.
- Nextcloud WebCal subscriptions. Read-only calendars added to Nextcloud from an external ICS/WebCal URL are now discovered and displayed alongside native calendars. The CalDAV client sends `X-NC-CalDAV-Webcal-Caching: On` on every request to a Nextcloud server (recognised by its `/remote.php` URL), which makes Nextcloud list the subscriptions and serve their events from its own cache. No separate ICS fetching is involved. Covered by regression tests in `backend/tests/` (`cd backend && uv run pytest`).

### Changed
- Reminder notifications are critical and never expire, so they stay on screen until dismissed and use the notification daemon's urgent style. The body shows the countdown in bold ("Starts in 15 minutes", or "Starting now"), the event's time span (in the configured `time_format`), and its calendar behind a dot in the calendar's colour. A later reminder for the same event replaces the earlier one (`x-canonical-private-synchronous` hint) instead of stacking.
- The New Event form no longer covers the screen. It opens in a window of its own size beside the widget, so other windows stay usable (scrolling, clicking, copying details) while it is open, and it takes keyboard focus on demand like any window. Clicking outside no longer dismisses it; it closes only on Cancel, a new ✕ button, Escape, or a successful save, and reopening it with **+** while it is open keeps what was typed. It follows the widget's on-top state, so `toggleOnTop` (e.g. Super+T) raises and lowers both together; opening the form raises the widget, and closing it puts the widget back if the form was what raised it.
- Today's schedule stands out, and tomorrow's a little less so. The **Today** section header is larger, shows the date and sits on a stronger primary-coloured rule; its cards are a touch taller, washed with the theme's primary colour, with a thicker accent bar and larger type. **Tomorrow** gets the date too and cards washed with the tertiary colour. The two washes are new theme properties, `todaySurface` and `tomorrowSurface` (also in the Matugen template), and a `Theme.qml` without them derives the same washes from its own primary and tertiary. Later days keep the previous look with slightly smaller type and, in the widget only, are faded a little (`fadeLaterDays` on `CalendarList`; the dashboard, which also browses other months, leaves them at full strength).
- The widget now stretches to a fraction of each monitor's height (`widget_height_ratio`, default `0.9`, wizard option `[9]`) instead of a fixed `65%` capped at 800px. The gaps above and below scale with the screen, so on mixed monitor setups every screen shows the widget at the same relative size and a taller screen simply lists more events. Bars and other exclusive zones are still respected.
- The `PKGBUILD` and the install instructions fetch this fork's `nextcloud-agenda` branch instead of the original repository, so `makepkg -si`, `nix run` and a fresh clone all get the version the README describes.

### Fixed
- A CalDAV, ICS or local calendar could lose every event of a month to one all-day event whose alarm had an absolute (DATE-TIME) trigger: reading its reminder raised, and the calendar's events for that month were dropped without an error. Apple Calendar adds such an alarm, an `ACTION:NONE` placeholder with trigger `19760401T005545Z`, to events it saves. `ACTION:NONE` alarms are now ignored, and an absolute trigger on an all-day event counts from local midnight. Covered by `backend/tests/test_caldav_alarms.py`.
- Reminders on all-day events rang at the wrong time: the widget read an all-day start such as `2026-10-15` as midnight UTC instead of local midnight, so the reminder was off by the UTC offset. The notification for one now says "All day" instead of "12:00 AM".
- The New Event form no longer gets stuck on the calendar choice. Once WebCal subscriptions were discovered, every calendar was listed in full at the top of the form, and with a dozen or more the list filled the whole window, pushing Title, Date and the buttons out of view. The choice is now a single line, like the other fields, that unfolds a short list (scrolling past six and a half rows) and folds again when a calendar is picked, a field is focused, or Escape is pressed. With more than one Nextcloud account, each calendar shows its account's name, so the two **Personal** calendars can be told apart. The form also offers only calendars the server lets you add events to: CalDAV calendars now carry a `writable` flag from the server's `current-user-privilege-set` (fetched in the same PROPFIND as the colour), so WebCal subscriptions, the contact birthdays calendar and read-only shares, where a save would be refused, are left out. A server that reports no privileges keeps its calendars offered. Covered by `backend/tests/test_caldav_nextcloud_webcal.py`.
- The widget's event list overran its bottom padding by 21px because its height was computed from a stale constant; it now fills exactly the space the header and divider leave.
- Arch installs no longer require `quickshell-git`. The package depends on `quickshell`, which `extra/quickshell` and AUR `quickshell-git` both satisfy, so a niri shell that already has Quickshell does not have to be replaced.
- CalDAV calendar colors (Nextcloud, iCloud, Radicale) are now preserved instead of being replaced by the generic fallback palette. The `calendar-color` PROPFIND was passed as a raw tag string, which raises inside `caldav.get_properties()` and was swallowed by the surrounding `except`, so every calendar silently fell back. Values are now normalized to `#RRGGBB`, dropping the alpha channel Nextcloud appends (`#RRGGBBAA`), and the fallback palette is used only when the property is absent or not a valid hex color.
- Month grid event dots in the dashboard use their calendar's color instead of a fixed `Theme.primary`. A day showing events from several calendars takes the color of its earliest event.

## [1.5.0] - 2026-10-16

### Added
- Configurable time format: support for 24-hour time format alongside the default 12-hour format via `config.json` (`"time_format": "24h"`) and the interactive setup wizard.
- `overlays.default` flake output so NixOS users can build waylandar against their own nixpkgs (`nixpkgs.overlays = [ waylandar.overlays.default ];` then `pkgs.waylandar`). The README install snippet now uses it together with `inputs.nixpkgs.follows`.
- Configurable fonts: `fontFamily`, `headerFontFamily` and `fontScale` properties in `Theme.qml` (and the Matugen template). Components read them through a new `Fonts` singleton that falls back to the previous fixed values (`Inter`, scale 1) when a user's `Theme.qml` predates these properties.

### Fixed
- Widget and dashboard rendering nothing (`EGL not available`) after a system update on NixOS. The pinned quickshell was built against an older glibc than the system's graphics drivers and could not load them. Installing through the overlay keeps both in sync, and the updated `flake.lock` fixes `nix run` and `nix profile` installs.
- `theme_template.qml` is no longer overwritten on every launch. It is now seeded only when missing, so Matugen users can edit the template (the only place their settings survive, since `Theme.qml` is regenerated from it) without losing their changes. Delete the file to get the packaged version back.
- Fixed reminder text in `CalendarCard.qml` overflowing its parent container when multiple reminders are set. Text now wraps correctly within the card bounds.


## [1.4.0] - 2026-07-01

### Added
- Centralized network error helper (`core/errors.py`) to properly classify offline connection failures.
- Warning banner component at the top of the agenda list to alert users of offline/sync failures.
- Hover tooltips for the sidebar sync status button to display detailed per-account errors.
- Matugen-compatible error color token `Theme.error` across QML template and frontend theme fallbacks.

### Changed
- Refactored sync daemon to implement granular, per-account/feed recovery from previous caches on connection drops, preventing widgets from going blank.
- Updated CalDAV, Google, and ICS providers to propagate structured connection errors instead of masking them as auth failures.
- Aligned dashboard cache/sync error handling to keep displaying cached events.
- Updated dashboard and widget window dimensions to use relative, screen-responsive scaling with compact bounds.

### Fixed
- Fixed text collision and overlap in `WidgetHeader.qml` on narrow screens by enforcing text truncation (`elide`) and responsive width bounds.
- Fixed QML `TypeError` and `ReferenceError` warnings in `CalendarList.qml` by referencing properties directly and introducing a decoupled `isSyncing` flag.
- Fixed dashboard toggle race conditions where rapid clicks were overwritten by background file reads through an optimistic `localOverrides` state map.
- Fixed sidebar tooltip layering issues by adding `z` depth ordering to `headerLayout` in `CalendarSidebar.qml`.
- Fixed temporary sync error flickering and stale error messages during month navigation by suppressing error containers while syncing and clearing auth errors on month changes.

## [1.3.0] - 2026-06-24

### Added
- Added support for multiple concurrent accounts across all calendar providers (Google, CalDAV, Apple iCloud, ICS feeds, and Local Directories).
- Implemented a self-healing configuration schema migration that seamlessly updates older single-account configuration files (v1.2.0 and earlier) on startup.
- Upgraded the sync daemon to process account network sync tasks in parallel using a thread pool, significantly reducing total latency.
- Implemented zero-latency local caching of events, enabling the QML widget and dashboard to load instantly from cache on startup while updating in the background.
- Redesigned the terminal-based setup wizard (`sync.py`) to feature an interactive main dashboard with submenus for managing each provider type, allowing users to add, remove, and toggle specific accounts or feeds.
- Grouped calendar listings in the dashboard sidebar by account/provider with collapsible arrow sections.
- Added a non-blocking undo toast with a 4-second delay when toggling provider or account visibility from the interface, preserving toggle state changes safely and avoiding database synchronization race conditions.
- Integrated a compact sync status indicator ("Synced", "Syncing...", or "Error") in the dashboard sidebar header, allowing manual sync trigger on click with Matugen theme-aware hover animations.

### Changed
- Refactored backend provider modules to utilize unique UUID mappings for granular account and calendar management.

### Fixed
- Prevented system exit failures from background threads when authenticating with Google Calendar, raising an internal RuntimeError instead of calling sys.exit to keep other calendars syncing.
- Resolved timezone rendering offsets where all-day events parsed as UTC midnight shifted by one day depending on local timezone settings.
- Added Latin-1 character decoding fallback for non-standard or legacy ICS feed formats.
- Enforced a default connection timeout of 10 seconds for CalDAV networking requests to prevent background sync daemon hangs.
- Added robust cleanup filtering in the QML interface to immediately purge deleted account configurations from the active view state.
- Enabled immediate clock-reactive QML layout and date updates on day boundaries.

## [1.2.0] - 2026-06-22

### Added
- Added native support for Apple iCloud Calendar via CalDAV. iCloud can now be selected directly from the interactive setup wizard.
- Added support for subscribing to arbitrary read-only ICS feeds (e.g., Proton Calendar, Outlook, public holidays).
- Added support for multiple concurrent ICS feed subscriptions, unifying events from multiple sources.
- Added native support for Local Directories. Users can now point Waylandar to a local folder containing `.ics` files, and it will safely parse and sync those events to the widget. Perfect for `vdirsyncer`, Nextcloud Client, or custom script integrations.
- Introduced ANSI color formatting and structural improvements to the terminal setup wizard (`sync.py`), significantly enhancing readability and organization.

### Changed
- Dismantled the monolithic `sync.py` entrypoint into a highly decoupled `core/` package architecture (daemon, cli, config), eliminating the God File anti-pattern.
- Completely removed `vdirsyncer` terminology from the user interface and documentation to clarify that the backend acts as a pure, decoupled filesystem parser and does not execute network sync tools itself.

### Fixed
- Added an automatic fallback to the frontend state loader. When users switch calendar providers entirely (which changes all internal calendar IDs), the widget now automatically checks all new calendars by default instead of showing an empty UI.
- Fixed a major UX bug causing notification spam for ICS feeds and Local Directories by removing the hardcoded 10-minute fallback alarm on read-only events.
- Fixed a QML rendering bug where Apple iCloud passed 8-character RGBA colors (e.g. `#FF2D55FF`) which broke widget color coding. Alpha channels are now safely stripped to standard 6-character hex.
- Fixed the UI text formatting for 0-minute alarms, properly rendering them as "At time of event" instead of "0 minutes before".
- Hardened backwards compatibility for `v1.0.0` users so their legacy `credentials.json` silently and seamlessly maps to the new `config.json` architecture without them needing to re-authenticate.
- Hardened the Local Directory parser against Denial of Service (DoS) by enforcing a 50MB file size limit and validating that targets are regular files (preventing infinite reads from named pipes like `/dev/zero`).
- Hardened `os.walk` to prevent infinite recursion and daemon crashes if a user creates a circular symlink inside their calendar folder.
- Added a `Latin-1` decoding fallback to safely parse legacy `.ics` files exported from older enterprise software (like legacy MS Outlook) that don't adhere to modern `UTF-8` standards.
- Sped up directory parsing and prevented the loading of "ghost" deleted events by automatically bypassing hidden metadata cache folders (e.g., `.vdirsyncer`, `.sync`, `.git`).
- Added validation in the CLI wizard to prevent users from adding the exact same local directory twice, which previously resulted in duplicate events flooding the UI.
- Fixed an issue where the sub-calendar name and assigned colors were omitted when fetching CalDAV calendars, causing all events to appear as "Unknown" and grey in the UI.
- Fixed a bug where clicking "Open in Browser" on an iCloud event attempted to open an invalid URL path. It now accurately points to the iCloud web calendar.
- Replaced the Apple logo character in the provider sidebar badge with a universally safe `i` character to prevent missing font glyphs on standard Linux distributions.
- Fixed a linting issue in `sync.py` due to an unused `datetime` import and an empty f-string block.

## [1.1.2] - 2026-06-21

### Changed
- Completely refactored the QML frontend architecture. Extracted massive monolithic codeblocks in `widget.qml` and `dashboard.qml` into modular, reusable components (`WidgetHeader`, `CalendarGridPane`, `AgendaListPane`, `LoadingSpinner`) for significantly cleaner and more maintainable code.

### Fixed
- Fixed an annoying visual bug in the desktop widget where expanding an event card would cause the entire widget window to dynamically resize and jump. The widget now uses a stable, fixed vertical height.

## [1.1.1] - 2026-06-21

### Fixed
- Fixed a bug where selecting "Re-auth Google" from the terminal wizard would skip the browser login if an old token already existed. The wizard now forcefully clears the old session to allow switching Google accounts.
- Fixed an issue where cancelling the Google re-auth flow with `Ctrl+C` would fail to restore the backup token, causing users to be logged out. The backup is now reliably restored even if the terminal is forcefully interrupted.

## [1.1.0] - 2026-06-21

### Added
- CalDAV support for Nextcloud and other CalDAV-compatible servers. The setup wizard now supports configuring and switching between Google Calendar and CalDAV providers.
- Configurable background sync interval (previously fixed at 60 minutes). Minimum interval is 5 minutes.

### Changed
- **Breaking:** `waylandar-auth` has been renamed to `waylandar`, reflecting its expanded role in provider setup and configuration rather than just authentication. Update any scripts or aliases that reference the old command name.

### Fixed
- Resolved a `ModuleNotFoundError` for the `cryptography` and `google` modules on Arch Linux and NixOS, caused by the widget picking up local `pyenv`/`conda` environments instead of system packages. The widget now resolves dependencies from the system Python environment exclusively.

## [1.0.0] - Initial Release

### Added
- Google Calendar integration via OAuth 2.0.
- Two UI modes: compact desktop widget (`waylandar-widget`) and full-month overlay (`waylandar-dashboard`).
- Background sync with desktop notifications via `notify-send` for upcoming events.
- Matugen theming support, generating colors dynamically from the active wallpaper.
- Native packaging for NixOS and Arch Linux.
