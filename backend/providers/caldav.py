import datetime
import uuid

import caldav
import icalendar
import recurring_ical_events
from caldav.elements import ical as caldav_ical
from caldav.elements.base import BaseElement
from caldav.lib.namespace import ns

# PROPFIND name for the de-facto standard calendar colour property, as served by
# Nextcloud, iCloud, Radicale and friends: "{http://apple.com/ns/ical/}calendar-color".
CALENDAR_COLOR_TAG = caldav_ical.CalendarColor.tag


class CurrentUserPrivilegeSet(BaseElement):
    """RFC 3744 property listing what the logged-in user may do to a resource.

    The caldav library has no element for it, and get_properties() needs one.
    """

    tag = ns("D", "current-user-privilege-set")


# Any of these on a calendar lets the user put a new event into it. Read-only
# calendars (Nextcloud WebCal subscriptions, the contact birthdays calendar,
# calendars shared read-only) grant none of them.
ADD_EVENT_PRIVILEGES = frozenset(ns("D", p) for p in ("bind", "write", "all"))


def can_add_events(privilege_set):
    """Whether a current-user-privilege-set value allows adding an event.

    ``privilege_set`` is the parsed XML element get_properties() returns:
    <current-user-privilege-set> holding one <privilege> per right, each with
    the right as its only child. Returns None when the server sent nothing
    usable, so callers can treat an unknown calendar as writable instead of
    hiding it.
    """
    if privilege_set is None or not hasattr(privilege_set, "iter"):
        return None
    granted = {right.tag for privilege in privilege_set for right in privilege}
    return bool(granted & ADD_EVENT_PRIVILEGES)

# Nextcloud only lists WebCal subscriptions (read-only calendars added from an
# external ICS/WebCal URL) in its CalDAV interface when the client opts in with
# this header; the server then serves them from its own cache like any other
# calendar. Nextcloud advertises the extension as the "nc-calendar-webcal-cache"
# DAV capability. Waylandar does no OPTIONS capability detection, so the header
# is sent on every request to a Nextcloud server. Other servers ignore it.
NEXTCLOUD_WEBCAL_HEADER = "X-NC-CalDAV-Webcal-Caching"
NEXTCLOUD_WEBCAL_CAPABILITY = "nc-calendar-webcal-cache"


def is_nextcloud_url(url):
    """True for a Nextcloud DAV endpoint, recognised by its "/remote.php" path."""
    return "/remote.php" in str(url or "").lower()


def make_client(url, username, password, timeout=10, nextcloud=None):
    """Build the DAVClient every CalDAV call in this module goes through.

    Headers given to DAVClient are merged into every request it makes, so the
    Nextcloud WebCal header set here covers principal and calendar discovery
    as well as the later REPORT/GET requests to the discovered calendars.
    ``nextcloud`` forces the decision; by default it is inferred from the URL.
    """
    if nextcloud is None:
        nextcloud = is_nextcloud_url(url)
    headers = {NEXTCLOUD_WEBCAL_HEADER: "On"} if nextcloud else None
    return caldav.DAVClient(
        url=url,
        username=username,
        password=password,
        timeout=timeout,
        headers=headers,
    )


def normalize_calendar_color(value):
    """Normalize a CalDAV calendar-color value to "#RRGGBB".

    Servers send a variety of shapes: "#RRGGBBAA" (Nextcloud appends an alpha
    channel), bare "RRGGBB" without the leading hash, or the "#RGB" shorthand.
    Returns None when the value is missing or not a usable hex colour, so the
    caller can keep its fallback.
    """
    if value is None:
        return None

    color = str(value).strip()
    if not color:
        return None
    if not color.startswith("#"):
        color = "#" + color

    if len(color) == 9:  # #RRGGBBAA -> drop the alpha channel
        color = color[:7]
    elif len(color) == 5:  # #RGBA -> drop the alpha nibble
        color = color[:4]
    if len(color) == 4:  # #RGB -> #RRGGBB
        color = "#" + "".join(c * 2 for c in color[1:])

    if len(color) != 7:
        return None
    try:
        int(color[1:], 16)
    except ValueError:
        return None
    return color


def setup(
    is_background=False,
    provider_key="nextcloud",
    url=None,
    username=None,
    password=None,
):
    if url and username and password:
        try:
            client = make_client(
                url,
                username,
                password,
                timeout=10,
                nextcloud=True if provider_key == "nextcloud" else None,
            )
            principal = client.principal()
            principal.calendars()
            return True
        except Exception:
            return False
    return False


def fetch(account_id, account_name, url, username, password, year=None, month=None):
    try:
        client = make_client(url, username, password, timeout=10)
        principal = client.principal()
    except Exception as e:
        from core.errors import is_network_error

        if is_network_error(e):
            return {
                "events": [],
                "calendars": [],
                "offline": True,
                "error": f"CalDAV connection failed for {account_name}: offline ({e!s})",
            }
        return {
            "events": [],
            "calendars": [],
            "error": f"CalDAV connection failed for {account_name}: {e!s}",
        }

    from core.utils import get_month_range

    start_date, end_date = get_month_range(year, month)

    try:
        calendars = principal.calendars()
    except Exception as e:
        from core.errors import is_network_error

        if is_network_error(e):
            return {
                "events": [],
                "calendars": [],
                "offline": True,
                "error": f"Failed to list calendars: offline ({e!s})",
            }
        return {
            "events": [],
            "calendars": [],
            "error": f"Failed to list calendars: {e!s}",
        }

    if not calendars:
        return {"events": [], "calendars": []}

    from concurrent.futures import ThreadPoolExecutor

    fallback_colors = [
        "#4285F4",
        "#0F9D58",
        "#F4B400",
        "#DB4437",
        "#673AB7",
        "#00BCD4",
        "#FF9800",
        "#9C27B0",
    ]

    def fetch_cal_data(item):
        i, cal = item
        cal_id = str(cal.url)
        cal_name = cal.name if hasattr(cal, "name") and cal.name else f"Calendar {i + 1}"

        cal_color = fallback_colors[i % len(fallback_colors)]
        writable = None
        try:
            # get_properties() needs BaseElement instances; a raw tag string raises
            # AttributeError inside the library and would silently lose the colour.
            # The privileges ride along in the same PROPFIND.
            props = cal.get_properties([caldav_ical.CalendarColor(), CurrentUserPrivilegeSet()])
            server_color = normalize_calendar_color(props.get(CALENDAR_COLOR_TAG)) if props else None
            if server_color:
                cal_color = server_color
            if props:
                writable = can_add_events(props.get(CurrentUserPrivilegeSet.tag))
        except Exception:
            pass

        meta = {
            "id": cal_id,
            "name": cal_name,
            "color": cal_color,
            "selected": True,
            "account_id": account_id,
            "account_name": account_name,
            # False only when the server says so: the New Event form leaves
            # these out, since saving to them would be refused.
            "writable": writable is not False,
        }

        events = []
        try:
            results = cal.date_search(start=start_date, end=end_date, expand=False)
            events = parse_caldav_events(
                results,
                start_date,
                end_date,
                nc_url=url,
                cal_id=cal_id,
                cal_name=cal_name,
                cal_color=cal_color,
                account_id=account_id,
            )
        except Exception:
            pass

        return meta, events

    all_events = []
    all_cals_meta = []

    with ThreadPoolExecutor(max_workers=min(len(calendars), 10)) as executor:
        results = list(executor.map(fetch_cal_data, enumerate(calendars)))

    for meta, events in results:
        all_cals_meta.append(meta)
        all_events.extend(events)

    all_events.sort(key=lambda x: x["start"])

    return {"events": all_events, "calendars": all_cals_meta}


def parse_caldav_events(
    caldav_events_or_ics_strings,
    start_date,
    end_date,
    nc_url="",
    cal_id="",
    cal_name="",
    cal_color="",
    account_id="",
):
    output = []
    master_cal = icalendar.Calendar()

    # Generate fallback calendar link from the CalDAV URL
    fallback_link = ""
    if nc_url:
        if "icloud.com" in nc_url:
            fallback_link = "https://www.icloud.com/calendar/"
        elif "/remote.php" in nc_url:
            fallback_link = nc_url.split("/remote.php")[0] + "/apps/calendar/"
        else:
            fallback_link = nc_url

    for ev in caldav_events_or_ics_strings:
        if isinstance(ev, str):
            ics_data = ev
        else:
            ics_data = ev.data

        try:
            cal = icalendar.Calendar.from_ical(ics_data)
            for component in cal.walk():
                if component.name == "VEVENT":
                    master_cal.add_component(component)
        except Exception:
            pass

    events = recurring_ical_events.of(master_cal).between(start_date, end_date)

    for event in events:
        summary = str(event.get("SUMMARY", "Busy"))
        description = str(event.get("DESCRIPTION", ""))

        # Use event URL if exists, otherwise fallback to the Nextcloud Calendar web UI
        url = str(event.get("URL", ""))
        if not url or url == "None":
            url = fallback_link

        dtstart = event.get("DTSTART")
        dtend = event.get("DTEND")

        if not dtstart:
            continue

        start_val = dtstart.dt
        start_iso = start_val.isoformat()

        if dtend:
            end_val = dtend.dt
            end_iso = end_val.isoformat()
        else:
            end_iso = start_iso

        reminders_list = []

        for component in event.walk():
            if component.name == "VALARM":
                # ACTION:NONE (RFC 9074) is a placeholder that never fires;
                # Apple Calendar writes one with TRIGGER 19760401T005545Z.
                if str(component.get("ACTION", "")).upper() == "NONE":
                    continue
                trigger = component.get("TRIGGER")
                if trigger:
                    td = trigger.dt
                    if isinstance(td, datetime.timedelta):
                        minutes_before = int(td.total_seconds() / -60)
                        if minutes_before >= 0:
                            reminders_list.append(minutes_before)
                    elif isinstance(td, datetime.datetime):
                        # Calculate difference from event start time
                        # Ensure both are offset-aware or offset-naive before subtracting
                        s_val = start_val
                        if not isinstance(s_val, datetime.datetime):
                            # An all-day event starts at local midnight; a bare
                            # date has no tzinfo and would raise below, which
                            # dropped the whole calendar for that month.
                            s_val = datetime.datetime.combine(s_val, datetime.time()).astimezone()
                        if s_val.tzinfo is not None and td.tzinfo is None:
                            td = td.replace(tzinfo=datetime.timezone.utc)
                        elif s_val.tzinfo is None and td.tzinfo is not None:
                            s_val = s_val.replace(tzinfo=datetime.timezone.utc)

                        diff = s_val - td
                        minutes_before = int(diff.total_seconds() / 60)
                        if minutes_before >= 0:
                            reminders_list.append(minutes_before)

        output.append(
            {
                "title": summary,
                "description": description,
                "start": start_iso,
                "end": end_iso,
                "link": url,
                "reminders": sorted(reminders_list),
                "calendar_id": cal_id,
                "calendar_name": cal_name,
                "calendar_color": cal_color,
                "account_id": account_id,
            }
        )

    return output


def create_event(
    url,
    username,
    password,
    calendar_url,
    title,
    start,
    end,
    description="",
    reminder_minutes=None,
):
    """Create a single VEVENT on one CalDAV calendar.

    start and end are ISO-8601 strings; a value without an offset is read as
    local wall-clock time. Returns {"ok": True} or {"ok": False, "error": ...}
    so the caller can report the failure verbatim.
    """
    if not title or not title.strip():
        return {"ok": False, "error": "The event needs a title."}
    if not calendar_url:
        return {"ok": False, "error": "No calendar was selected."}

    try:
        start_dt = datetime.datetime.fromisoformat(start)
        end_dt = datetime.datetime.fromisoformat(end)
    except (TypeError, ValueError):
        return {"ok": False, "error": f"Could not read the date or time ({start} - {end})."}

    if end_dt <= start_dt:
        return {"ok": False, "error": "The event ends before it starts."}

    # A naive value is the local wall-clock time the user typed: attach the
    # system offset, then store UTC. Writing the local zone instead would emit
    # TZID=<abbreviation> with no VTIMEZONE component, which other clients
    # cannot resolve; a UTC timestamp is unambiguous and renders correctly
    # everywhere.
    if start_dt.tzinfo is None:
        start_dt = start_dt.astimezone()
    if end_dt.tzinfo is None:
        end_dt = end_dt.astimezone()
    start_dt = start_dt.astimezone(datetime.timezone.utc)
    end_dt = end_dt.astimezone(datetime.timezone.utc)

    event = icalendar.Event()
    event.add("uid", str(uuid.uuid4()))
    event.add("dtstamp", datetime.datetime.now(datetime.timezone.utc))
    event.add("summary", title.strip())
    event.add("dtstart", start_dt)
    event.add("dtend", end_dt)
    if description and description.strip():
        event.add("description", description.strip())

    if reminder_minutes is not None and reminder_minutes >= 0:
        alarm = icalendar.Alarm()
        alarm.add("action", "DISPLAY")
        alarm.add("description", title.strip())
        alarm.add("trigger", datetime.timedelta(minutes=-reminder_minutes))
        event.add_component(alarm)

    container = icalendar.Calendar()
    container.add("prodid", "-//Waylandar//CalDAV//EN")
    container.add("version", "2.0")
    container.add_component(event)

    try:
        client = make_client(url, username, password, timeout=15)
        calendar = client.principal().calendar(cal_url=calendar_url)
        calendar.add_event(container.to_ical().decode("utf-8"))
    except Exception as e:
        from core.errors import is_network_error

        if is_network_error(e):
            return {"ok": False, "error": f"Could not reach the server: {e!s}"}
        return {"ok": False, "error": f"The server rejected the event: {e!s}"}

    return {"ok": True}
