"""Reminder parsing in ``parse_caldav_events`` for alarms on all-day events.

An all-day event whose alarm had an absolute (DATE-TIME) trigger used to raise,
and the exception dropped every event of that calendar for the month.
"""

import datetime
import textwrap
import time

import pytest

from providers import caldav as provider

FEB_START = datetime.datetime(2027, 2, 1, tzinfo=datetime.timezone.utc)
FEB_END = datetime.datetime(2027, 2, 28, 23, 59, 59, tzinfo=datetime.timezone.utc)


def all_day_event(uid, alarms):
    return textwrap.dedent(
        f"""\
        BEGIN:VCALENDAR
        VERSION:2.0
        PRODID:-//test//EN
        BEGIN:VEVENT
        UID:{uid}
        DTSTAMP:20261101T000000Z
        DTSTART;VALUE=DATE:20270210
        DTEND;VALUE=DATE:20270213
        SUMMARY:{uid.capitalize()}
        """
    ) + "".join(alarms) + "END:VEVENT\nEND:VCALENDAR\n"


RELATIVE_15H = "BEGIN:VALARM\nACTION:DISPLAY\nDESCRIPTION:Workshop\nTRIGGER:-PT15H\nEND:VALARM\n"
# What Apple Calendar writes alongside real alarms: it never fires.
APPLE_PLACEHOLDER = "BEGIN:VALARM\nACTION:NONE\nTRIGGER;VALUE=DATE-TIME:19760401T005545Z\nEND:VALARM\n"
ABSOLUTE_1H_BEFORE_UTC_MIDNIGHT = (
    "BEGIN:VALARM\nACTION:DISPLAY\nDESCRIPTION:Workshop\nTRIGGER;VALUE=DATE-TIME:20270209T230000Z\nEND:VALARM\n"
)


@pytest.fixture
def utc_local_time(monkeypatch):
    monkeypatch.setenv("TZ", "UTC")
    time.tzset()
    yield
    monkeypatch.undo()
    time.tzset()


def test_placeholder_alarm_is_ignored_and_the_event_kept():
    other = all_day_event("other", [RELATIVE_15H])
    workshop = all_day_event("workshop", [RELATIVE_15H, APPLE_PLACEHOLDER])

    events = provider.parse_caldav_events([other, workshop], FEB_START, FEB_END)

    assert sorted(e["title"] for e in events) == ["Other", "Workshop"]
    assert [e["reminders"] for e in events] == [[900], [900]]


def test_absolute_alarm_on_all_day_event_counts_from_local_midnight(utc_local_time):
    events = provider.parse_caldav_events(
        [all_day_event("workshop", [ABSOLUTE_1H_BEFORE_UTC_MIDNIGHT])], FEB_START, FEB_END
    )

    assert [e["reminders"] for e in events] == [[60]]
