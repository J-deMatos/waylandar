"""Tests for editing an existing event (``edit_event`` and ``edit-event``).

The in-place edit is checked on parsed calendars; the round trip through the
real ``caldav`` library runs against the in-memory Nextcloud look-alike from
the WebCal tests, taught here to serve a stored event and accept a PUT.
"""

import datetime
import json
import textwrap
from xml.sax.saxutils import escape

import icalendar
import pytest
import recurring_ical_events

from core import cli
from providers import caldav as provider
from tests.test_caldav_nextcloud_webcal import BASE_URL, NATIVE, FakeNextcloud, FakeResponse

BERLIN = textwrap.dedent(
    """\
    BEGIN:VTIMEZONE
    TZID:Europe/Berlin
    BEGIN:DAYLIGHT
    TZOFFSETFROM:+0100
    TZOFFSETTO:+0200
    TZNAME:CEST
    DTSTART:19700329T020000
    RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU
    END:DAYLIGHT
    BEGIN:STANDARD
    TZOFFSETFROM:+0200
    TZOFFSETTO:+0100
    TZNAME:CET
    DTSTART:19701025T030000
    RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU
    END:STANDARD
    END:VTIMEZONE
    """
)


def vcalendar(*events, timezone=""):
    return "BEGIN:VCALENDAR\nVERSION:2.0\nPRODID:-//Test//EN\n" + timezone + "".join(events) + "END:VCALENDAR\n"


SINGLE = vcalendar(
    textwrap.dedent(
        """\
        BEGIN:VEVENT
        UID:single-1
        DTSTAMP:20261001T080000Z
        DTSTART:20261010T090000Z
        DTEND:20261010T100000Z
        SUMMARY:Team meeting
        DESCRIPTION:Line one\\nLine two
        SEQUENCE:2
        BEGIN:VALARM
        ACTION:DISPLAY
        DESCRIPTION:Team meeting
        TRIGGER:-PT10M
        END:VALARM
        BEGIN:VALARM
        ACTION:DISPLAY
        DESCRIPTION:Team meeting
        TRIGGER:-PT60M
        END:VALARM
        END:VEVENT
        """
    )
)

WEEKLY = vcalendar(
    textwrap.dedent(
        """\
        BEGIN:VEVENT
        UID:weekly-1
        DTSTAMP:20261001T080000Z
        DTSTART;TZID=Europe/Berlin:20261001T090000
        DTEND;TZID=Europe/Berlin:20261001T100000
        RRULE:FREQ=WEEKLY;COUNT=4
        SUMMARY:Weekly sync
        END:VEVENT
        """
    ),
    timezone=BERLIN,
)

HOLIDAY = vcalendar(
    textwrap.dedent(
        """\
        BEGIN:VEVENT
        UID:holiday-1
        DTSTAMP:20261001T080000Z
        DTSTART;VALUE=DATE:20261015
        DTEND;VALUE=DATE:20261017
        SUMMARY:Trip
        END:VEVENT
        """
    )
)


def utc(*args):
    return datetime.datetime(*args, tzinfo=datetime.timezone.utc)


def vevents(cal, uid):
    return [c for c in cal.walk("VEVENT") if str(c.get("UID")) == uid]


# --- apply_event_edit ----------------------------------------------------------------


def test_edit_changes_title_and_times_and_bumps_sequence():
    cal = icalendar.Calendar.from_ical(SINGLE)
    assert provider.apply_event_edit(cal, "single-1", "Standup", utc(2026, 10, 11, 8), utc(2026, 10, 11, 8, 30)) is None

    (ev,) = vevents(cal, "single-1")
    assert str(ev["SUMMARY"]) == "Standup"
    assert ev["DTSTART"].dt == utc(2026, 10, 11, 8)
    assert ev["DTEND"].dt == utc(2026, 10, 11, 8, 30)
    assert int(ev["SEQUENCE"]) == 3
    assert "LAST-MODIFIED" in ev


def test_description_and_reminders_are_kept_unless_given():
    cal = icalendar.Calendar.from_ical(SINGLE)
    provider.apply_event_edit(cal, "single-1", "Team meeting", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10))

    (ev,) = vevents(cal, "single-1")
    assert str(ev["DESCRIPTION"]) == "Line one\nLine two"
    assert sorted(a["TRIGGER"].dt for a in ev.walk("VALARM")) == [
        datetime.timedelta(minutes=-60),
        datetime.timedelta(minutes=-10),
    ]


def test_reminder_is_replaced_or_removed():
    cal = icalendar.Calendar.from_ical(SINGLE)
    provider.apply_event_edit(cal, "single-1", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10), reminder_minutes=5)
    (ev,) = vevents(cal, "single-1")
    assert [a["TRIGGER"].dt for a in ev.walk("VALARM")] == [datetime.timedelta(minutes=-5)]

    provider.apply_event_edit(cal, "single-1", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10), reminder_minutes=None)
    (ev,) = vevents(cal, "single-1")
    assert list(ev.walk("VALARM")) == []


def test_description_is_replaced_or_removed():
    cal = icalendar.Calendar.from_ical(SINGLE)
    provider.apply_event_edit(cal, "single-1", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10), description="  New  ")
    assert str(vevents(cal, "single-1")[0]["DESCRIPTION"]) == "New"

    provider.apply_event_edit(cal, "single-1", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10), description="")
    assert "DESCRIPTION" not in vevents(cal, "single-1")[0]


def test_event_kept_in_a_named_zone_stays_in_it():
    cal = icalendar.Calendar.from_ical(WEEKLY)
    # 13:00 UTC on 22 October is 15:00 in Berlin (summer time).
    occurrence = "2026-10-22T09:00:00+02:00"
    provider.apply_event_edit(
        cal, "weekly-1", "Moved", utc(2026, 10, 22, 13), utc(2026, 10, 22, 14), recurrence_id=occurrence
    )
    text = cal.to_ical().decode()
    assert "DTSTART;TZID=Europe/Berlin:20261022T150000" in text
    assert "RECURRENCE-ID;TZID=Europe/Berlin:20261022T090000" in text


def test_one_occurrence_of_a_series_gets_an_override():
    cal = icalendar.Calendar.from_ical(WEEKLY)
    provider.apply_event_edit(
        cal,
        "weekly-1",
        "Moved sync",
        utc(2026, 10, 8, 12),
        utc(2026, 10, 8, 13),
        recurrence_id="2026-10-08T09:00:00+02:00",
    )

    master, override = vevents(cal, "weekly-1")
    assert "RRULE" in master and str(master["SUMMARY"]) == "Weekly sync"
    assert "RRULE" not in override and str(override["SUMMARY"]) == "Moved sync"

    # Expanded, the series keeps its other weeks and shows the moved one.
    occurrences = recurring_ical_events.of(cal).between(datetime.date(2026, 10, 1), datetime.date(2026, 11, 1))
    starts = sorted((o["DTSTART"].dt.astimezone(datetime.timezone.utc), str(o["SUMMARY"])) for o in occurrences)
    assert starts == [
        (utc(2026, 10, 1, 7), "Weekly sync"),
        (utc(2026, 10, 8, 12), "Moved sync"),
        (utc(2026, 10, 15, 7), "Weekly sync"),
        (utc(2026, 10, 22, 7), "Weekly sync"),
    ]


def test_an_existing_override_is_edited_not_duplicated():
    cal = icalendar.Calendar.from_ical(WEEKLY)
    rid = "2026-10-08T09:00:00+02:00"
    provider.apply_event_edit(cal, "weekly-1", "First", utc(2026, 10, 8, 12), utc(2026, 10, 8, 13), recurrence_id=rid)
    provider.apply_event_edit(cal, "weekly-1", "Second", utc(2026, 10, 8, 14), utc(2026, 10, 8, 15), recurrence_id=rid)

    events = vevents(cal, "weekly-1")
    assert len(events) == 2
    assert str(events[1]["SUMMARY"]) == "Second"


def test_all_day_event_stays_all_day():
    cal = icalendar.Calendar.from_ical(HOLIDAY)
    provider.apply_event_edit(cal, "holiday-1", "Longer trip", datetime.date(2026, 10, 16), datetime.date(2026, 10, 19))
    text = cal.to_ical().decode()
    assert "DTSTART;VALUE=DATE:20261016" in text
    assert "DTEND;VALUE=DATE:20261019" in text


def test_missing_event_is_reported():
    cal = icalendar.Calendar.from_ical(SINGLE)
    assert provider.apply_event_edit(cal, "nope", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10))
    assert provider.apply_event_edit(
        cal, "nope", "T", utc(2026, 10, 10, 9), utc(2026, 10, 10, 10), recurrence_id="2026-10-10T09:00:00+00:00"
    )


# --- what fetch reports ------------------------------------------------------------


def test_events_carry_uid_and_only_repeating_ones_a_recurrence_id():
    events = provider.parse_caldav_events(
        [SINGLE, WEEKLY], datetime.date(2026, 10, 1), datetime.date(2026, 11, 1)
    )
    single = [e for e in events if e["uid"] == "single-1"]
    weekly = [e for e in events if e["uid"] == "weekly-1"]
    assert [e["recurrence_id"] for e in single] == [""]
    assert len(weekly) == 4
    assert weekly[1]["recurrence_id"] == "2026-10-08T09:00:00+02:00"


# --- validation ------------------------------------------------------------------------


@pytest.mark.parametrize(
    "start, end, message",
    [
        ("2026-10-10T10:00", "2026-10-10T09:00", "ends before it starts"),
        ("2026-10-10", "2026-10-10T09:00", "both be days"),
        ("tomorrow", "2026-10-10T09:00", "Could not read"),
    ],
)
def test_bad_times_are_refused_before_contacting_the_server(start, end, message):
    result = provider.edit_event(BASE_URL, "alice", "secret", NATIVE, "single-1", "T", start, end)
    assert result["ok"] is False
    assert message in result["error"]


# --- round trip through the caldav library -------------------------------------------


class EditableNextcloud(FakeNextcloud):
    """The WebCal fake, serving one stored event and accepting a PUT of it."""

    def __init__(self, ics):
        super().__init__()
        self.ics = ics
        self.etag = '"1"'
        self.puts = []

    def request(self, method, url, data=None, headers=None, **kwargs):
        if method == "PUT":
            self.requests.append((method, url, dict(headers or {})))
            self.puts.append((url, data.decode() if isinstance(data, bytes) else data, dict(headers or {})))
            self.ics = self.puts[-1][1]
            self.etag = f'"{len(self.puts) + 1}"'
            resp = FakeResponse(204)
            resp.headers["ETag"] = self.etag
            return resp
        if method == "GET":
            self.requests.append((method, url, dict(headers or {})))
            resp = FakeResponse(200, self.ics, content_type="text/calendar; charset=utf-8")
            resp.headers["ETag"] = self.etag
            return resp
        return super().request(method, url, data=data, headers=headers, **kwargs)

    def _report(self, path, webcal):
        if path != NATIVE:
            return FakeResponse(404)
        props = [f"<c:calendar-data>{escape(self.ics)}</c:calendar-data>", f"<d:getetag>{self.etag}</d:getetag>"]
        return FakeResponse(207, self._multistatus([self._response(path + "event.ics", props)]))


@pytest.fixture
def editable(monkeypatch):
    import caldav as caldav_lib

    fake = EditableNextcloud(WEEKLY)
    real_client = caldav_lib.DAVClient

    class PatchedClient(real_client):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            self.session = fake

    monkeypatch.setattr(caldav_lib, "DAVClient", PatchedClient)
    return fake


def test_edit_event_puts_the_changed_object_back(editable):
    result = provider.edit_event(
        BASE_URL,
        "alice",
        "secret",
        "https://cloud.example.com" + NATIVE,
        "weekly-1",
        "Moved sync",
        "2026-10-08T12:00:00+00:00",
        "2026-10-08T13:00:00+00:00",
        recurrence_id="2026-10-08T09:00:00+02:00",
    )
    assert result == {"ok": True}

    (url, body, headers) = editable.puts[-1]
    assert url.endswith(NATIVE + "event.ics")
    assert {k.lower(): v for k, v in headers.items()}.get("if-match") == '"1"'

    saved = icalendar.Calendar.from_ical(body)
    master, override = vevents(saved, "weekly-1")
    assert "RRULE" in master
    assert str(override["SUMMARY"]) == "Moved sync"
    assert "VTIMEZONE" in body


def test_event_changed_elsewhere_is_not_overwritten(editable, monkeypatch):
    real_request = EditableNextcloud.request

    def refuse_stale(self, method, url, data=None, headers=None, **kwargs):
        if method == "PUT":
            sent = {k.lower(): v for k, v in (headers or {}).items()}.get("if-match")
            if sent != '"0"':
                return FakeResponse(412)
        return real_request(self, method, url, data=data, headers=headers, **kwargs)

    monkeypatch.setattr(EditableNextcloud, "request", refuse_stale)
    result = provider.edit_event(
        BASE_URL, "alice", "secret", "https://cloud.example.com" + NATIVE, "weekly-1", "T",
        "2026-10-08T12:00:00+00:00", "2026-10-08T13:00:00+00:00", recurrence_id="2026-10-08T09:00:00+02:00",
    )
    assert result["ok"] is False
    assert "changed elsewhere" in result["error"]
    assert editable.puts == []


# --- edit-event command ----------------------------------------------------------------


def test_cli_reads_the_payload_and_keeps_omitted_fields(monkeypatch, capsys):
    calls = []
    monkeypatch.setattr(
        cli,
        "load_config",
        lambda: {"providers": {"nextcloud": {"accounts": [{"id": "nc", "url": BASE_URL, "username": "a", "password": "p"}]}}},
    )
    monkeypatch.setattr(provider, "edit_event", lambda *a, **k: calls.append((a, k)) or {"ok": True})

    payload = {
        "account_id": "nc",
        "calendar_url": NATIVE,
        "uid": "single-1",
        "title": "T",
        "start": "2026-10-10T09:00",
        "end": "2026-10-10T10:00",
    }
    with pytest.raises(SystemExit) as exit_info:
        cli.handle_edit_event_cli(["sync.py", "edit-event", json.dumps(payload)])
    assert exit_info.value.code == 0
    assert json.loads(capsys.readouterr().out) == {"ok": True}
    _, kwargs = calls[-1]
    assert kwargs["description"] is provider.KEEP
    assert kwargs["reminder_minutes"] is provider.KEEP

    payload.update(description="New", reminder_minutes=None)
    with pytest.raises(SystemExit):
        cli.handle_edit_event_cli(["sync.py", "edit-event", json.dumps(payload)])
    _, kwargs = calls[-1]
    assert kwargs["description"] == "New"
    assert kwargs["reminder_minutes"] is None


def test_cli_refuses_accounts_that_are_not_nextcloud(monkeypatch, capsys):
    monkeypatch.setattr(cli, "load_config", lambda: {"providers": {}})
    with pytest.raises(SystemExit) as exit_info:
        cli.handle_edit_event_cli(["sync.py", "edit-event", json.dumps({"account_id": "icloud"})])
    assert exit_info.value.code == 1
    assert "Nextcloud" in json.loads(capsys.readouterr().out)["error"]
