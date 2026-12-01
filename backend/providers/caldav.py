import datetime
import uuid

import caldav
import icalendar
import recurring_ical_events
from caldav.elements import dav as caldav_dav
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

    # The expansion gives every occurrence a RECURRENCE-ID, single events
    # included, so which UIDs really repeat is read from the source instead.
    # Only those report a recurrence_id, which is what edit_event needs to
    # change one occurrence rather than the whole series.
    recurring_uids = {
        str(c.get("UID"))
        for c in master_cal.walk("VEVENT")
        if "RRULE" in c or "RDATE" in c or "RECURRENCE-ID" in c
    }

    events = recurring_ical_events.of(master_cal).between(start_date, end_date)

    for event in events:
        uid = str(event.get("UID", "") or "")
        recurrence_id = ""
        if uid in recurring_uids and event.get("RECURRENCE-ID") is not None:
            recurrence_id = event.get("RECURRENCE-ID").dt.isoformat()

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
                "uid": uid,
                "recurrence_id": recurrence_id,
            }
        )

    return output


def display_alarm(title, minutes_before):
    """A VALARM that pops up ``minutes_before`` the event starts."""
    alarm = icalendar.Alarm()
    alarm.add("action", "DISPLAY")
    alarm.add("description", title)
    alarm.add("trigger", datetime.timedelta(minutes=-minutes_before))
    return alarm


def read_span(start, end):
    """The form's start and end as values (see parse_when), checked.

    Raises ValueError with a message that can be shown as it is.
    """
    try:
        start_val = parse_when(start)
        end_val = parse_when(end)
    except (TypeError, ValueError):
        raise ValueError(f"Could not read the date or time ({start} - {end}).") from None
    if is_all_day(start_val) != is_all_day(end_val):
        raise ValueError("Start and end must both be days, or both be times.")
    if end_val <= start_val:
        raise ValueError("The event ends before it starts.")
    return start_val, end_val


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


# Marks a field edit_event should leave as it is on the server, so a
# description or a set of reminders the form cannot show in full is not
# rewritten just because the event was opened.
KEEP = object()


def parse_when(text):
    """Read a time from the form: "YYYY-MM-DD" is a whole day, anything else an
    ISO-8601 datetime, a value without an offset being local wall-clock time."""
    text = (text or "").strip()
    if len(text) == 10:
        return datetime.date.fromisoformat(text)
    value = datetime.datetime.fromisoformat(text)
    return value if value.tzinfo is not None else value.astimezone()


def is_all_day(value):
    return isinstance(value, datetime.date) and not isinstance(value, datetime.datetime)


def in_style_of(value, original):
    """Express ``value`` the way the event already stores its times.

    An event kept in a named zone stays in it, so its TZID and VTIMEZONE remain
    valid and other clients still show it in that zone; a floating time stays
    floating; anything else, including an all-day event given times, is
    written in UTC like create_event does. Whole days are left as they are.
    """
    if is_all_day(value):
        return value
    if isinstance(original, datetime.datetime):
        if original.tzinfo is None:
            return value.astimezone().replace(tzinfo=None)
        return value.astimezone(original.tzinfo)
    return value.astimezone(datetime.timezone.utc)


def same_moment(a, b):
    """Whether two DTSTART/RECURRENCE-ID values name the same occurrence."""
    if is_all_day(a) or is_all_day(b):
        return (a if is_all_day(a) else a.date()) == (b if is_all_day(b) else b.date())
    if a.tzinfo is None:
        a = a.astimezone()
    if b.tzinfo is None:
        b = b.astimezone()
    return a == b


def apply_event_edit(
    calendar, uid, title, start, end, description=KEEP, reminder_minutes=KEEP, recurrence_id=""
):
    """Change one event inside a parsed VCALENDAR, in place.

    ``start`` and ``end`` are date or aware datetime values (see parse_when).
    With ``recurrence_id`` (as fetch reports it) only that occurrence of a
    repeating event changes: its existing override is edited, or one is added
    with the series' other properties, and the series itself is untouched.
    ``reminder_minutes`` None removes every reminder, a number replaces them
    with that one. Returns None on success, or an error message.
    """
    events = [c for c in calendar.walk("VEVENT") if str(c.get("UID", "")) == uid]
    master = next((c for c in events if "RECURRENCE-ID" not in c), None)

    if recurrence_id:
        if master is None or "DTSTART" not in master:
            return "The repeating event this occurrence belongs to is no longer on the server."
        occurrence = in_style_of(parse_when(recurrence_id), master["DTSTART"].dt)
        target = next(
            (c for c in events if "RECURRENCE-ID" in c and same_moment(c["RECURRENCE-ID"].dt, occurrence)),
            None,
        )
        if target is None:
            target = icalendar.Event.from_ical(master.to_ical())
            for name in ("RRULE", "RDATE", "EXDATE", "EXRULE", "RECURRENCE-ID"):
                target.pop(name, None)
            target.add("recurrence-id", occurrence)
            calendar.add_component(target)
    else:
        target = master
        if target is None:
            return "The event is no longer on the server."

    original_start = target["DTSTART"].dt if "DTSTART" in target else None
    now = datetime.datetime.now(datetime.timezone.utc)

    for name in ("SUMMARY", "DTSTART", "DTEND", "DURATION", "DTSTAMP", "LAST-MODIFIED"):
        target.pop(name, None)
    target.add("summary", title)
    target.add("dtstart", in_style_of(start, original_start))
    target.add("dtend", in_style_of(end, original_start))
    target.add("dtstamp", now)
    target.add("last-modified", now)

    sequence = int(target.pop("SEQUENCE", 0) or 0)
    target.add("sequence", sequence + 1)

    if description is not KEEP:
        target.pop("DESCRIPTION", None)
        if description and description.strip():
            target.add("description", description.strip())

    if reminder_minutes is not KEEP:
        target.subcomponents = [c for c in target.subcomponents if c.name != "VALARM"]
        if reminder_minutes is not None and reminder_minutes >= 0:
            target.add_component(display_alarm(title, reminder_minutes))

    return None


def edit_event(
    url,
    username,
    password,
    calendar_url,
    uid,
    title,
    start,
    end,
    description=KEEP,
    reminder_minutes=KEEP,
    recurrence_id="",
):
    """Change an event on a CalDAV calendar, found by its UID.

    start and end are as for create_event, or both "YYYY-MM-DD" for an all-day
    event, end then being the day after it ends. The rest is as for
    apply_event_edit. Returns {"ok": True} or {"ok": False, "error": ...}.
    """
    if not title or not title.strip():
        return {"ok": False, "error": "The event needs a title."}
    if not calendar_url or not uid:
        return {"ok": False, "error": "This event cannot be found on the server to edit."}

    try:
        start_val, end_val = read_span(start, end)
    except ValueError as e:
        return {"ok": False, "error": str(e)}

    from caldav.lib import error as caldav_error

    try:
        client = make_client(url, username, password, timeout=15)
        calendar = client.principal().calendar(cal_url=calendar_url)
        obj = calendar.object_by_uid(uid)
        # A search result keeps its ETag as the XML element, which the library
        # tests for truth and so never sends. As text it goes out as If-Match,
        # and a copy changed elsewhere since it was fetched is refused rather
        # than overwritten.
        etag = obj.props.get(caldav_dav.GetEtag.tag)
        if etag is not None and not isinstance(etag, str):
            obj.props[caldav_dav.GetEtag.tag] = etag.text
        ical = icalendar.Calendar.from_ical(obj.data)
        problem = apply_event_edit(
            ical,
            uid,
            title.strip(),
            start_val,
            end_val,
            description=description,
            reminder_minutes=reminder_minutes,
            recurrence_id=recurrence_id,
        )
        if problem:
            return {"ok": False, "error": problem}
        obj.data = ical.to_ical().decode("utf-8")
        # Everything is merged above, and the sequence bumped on the edited
        # component, so the library's own recurrence merge is not wanted: the
        # whole calendar object goes back as it now stands, guarded by its ETag.
        obj.save(only_this_recurrence=False, increase_seqno=False)
    except caldav_error.NotFoundError:
        return {"ok": False, "error": "The event is no longer on the server. Sync and try again."}
    except caldav_error.ETagMismatchError:
        return {"ok": False, "error": "The event was changed elsewhere in the meantime. Sync and try again."}
    except Exception as e:
        from core.errors import is_network_error

        if is_network_error(e):
            return {"ok": False, "error": f"Could not reach the server: {e!s}"}
        return {"ok": False, "error": f"The server rejected the change: {e!s}"}

    return {"ok": True}
