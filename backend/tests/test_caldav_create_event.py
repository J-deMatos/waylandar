"""Tests for building a new event (``create_event``), timed and all-day.

The event is checked as built; one round trip sends it through the real
``caldav`` library to the in-memory Nextcloud look-alike used by the edit tests.
"""

import datetime

import icalendar
import pytest

from providers import caldav as provider
from tests.test_caldav_edit_event import BASE_URL, NATIVE, editable  # noqa: F401  (fixture)


def only_event(container):
    (event,) = container.walk("VEVENT")
    return event


def test_all_day_event_is_stored_as_dates():
    event = only_event(provider.new_event_calendar("Holiday", "2026-10-15", "2026-10-16"))
    assert event["DTSTART"].dt == datetime.date(2026, 10, 15)
    assert event["DTEND"].dt == datetime.date(2026, 10, 16)
    text = event.to_ical().decode()
    assert "DTSTART;VALUE=DATE:20261015" in text
    assert "DTEND;VALUE=DATE:20261016" in text


def test_timed_event_is_stored_in_utc():
    event = only_event(provider.new_event_calendar("Call", "2026-10-15T09:00:00+02:00", "2026-10-15T10:00:00+02:00"))
    assert event["DTSTART"].dt == datetime.datetime(2026, 10, 15, 7, tzinfo=datetime.timezone.utc)
    assert event["DTEND"].dt == datetime.datetime(2026, 10, 15, 8, tzinfo=datetime.timezone.utc)


def test_local_time_without_offset_is_read_as_local():
    event = only_event(provider.new_event_calendar("Call", "2026-10-15T09:00", "2026-10-15T10:00"))
    expected = datetime.datetime(2026, 10, 15, 9).astimezone().astimezone(datetime.timezone.utc)
    assert event["DTSTART"].dt == expected


def test_reminder_and_description_are_added():
    event = only_event(provider.new_event_calendar("Trip", "2026-10-15", "2026-10-18", " Pack ", 60))
    assert str(event["DESCRIPTION"]) == "Pack"
    assert [a["TRIGGER"].dt for a in event.walk("VALARM")] == [datetime.timedelta(minutes=-60)]


@pytest.mark.parametrize(
    "start, end, message",
    [
        ("2026-10-15", "2026-10-15", "ends before it starts"),
        ("2026-10-15", "2026-10-15T10:00", "both be days"),
        ("2026-10-15T10:00", "2026-10-15T09:00", "ends before it starts"),
        ("2026-02-30", "2026-03-01", "Could not read"),
    ],
)
def test_bad_spans_are_refused(start, end, message):
    result = provider.create_event(BASE_URL, "alice", "secret", NATIVE, "T", start, end)
    assert result["ok"] is False
    assert message in result["error"]


def test_all_day_event_reaches_the_server(editable):  # noqa: F811
    result = provider.create_event(
        BASE_URL, "alice", "secret", "https://cloud.example.com" + NATIVE, "Holiday", "2026-10-15", "2026-10-16"
    )
    assert result == {"ok": True}
    (url, body, _headers) = editable.puts[-1]
    assert url.endswith(".ics")
    event = only_event(icalendar.Calendar.from_ical(body))
    assert str(event["SUMMARY"]) == "Holiday"
    assert event["DTSTART"].dt == datetime.date(2026, 10, 15)
