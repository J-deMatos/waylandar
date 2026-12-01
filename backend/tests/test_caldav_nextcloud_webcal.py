"""Regression tests for Nextcloud WebCal subscription support.

Nextcloud only lists calendars created from external ICS/WebCal subscriptions
over CalDAV when the client sends ``X-NC-CalDAV-Webcal-Caching: On``. These
tests drive the real ``caldav`` library against a small in-memory Nextcloud
look-alike that honours that opt-in exactly like the server does: without the
header the subscription is invisible and its events cannot be read.
"""

import textwrap
from urllib.parse import urlparse
from xml.sax.saxutils import escape

import caldav as caldav_lib
import pytest

from providers import caldav as provider

BASE_URL = "https://cloud.example.com/remote.php/dav"
PRINCIPAL = "/remote.php/dav/principals/users/alice/"
HOME = "/remote.php/dav/calendars/alice/"
NATIVE = HOME + "personal/"
SUBSCRIBED = HOME + "holidays_shared_by_cache/"

# What Nextcloud answers for current-user-privilege-set (checked against a real
# server): full rights on the user's own calendars, read plus renaming and
# recolouring on a WebCal subscription.
OWNER_PRIVILEGES = ["read", "read-acl", "read-current-user-privilege-set", "read-free-busy",
                    "write", "write-acl", "write-content", "write-properties", "bind", "unbind", "unlock"]
SUBSCRIPTION_PRIVILEGES = ["read", "read-acl", "read-current-user-privilege-set", "read-free-busy",
                           "write-properties"]

NATIVE_ICS = textwrap.dedent(
    """\
    BEGIN:VCALENDAR
    VERSION:2.0
    PRODID:-//Nextcloud calendar v4//EN
    BEGIN:VEVENT
    UID:native-1
    DTSTAMP:20261001T080000Z
    DTSTART:20261010T090000Z
    DTEND:20261010T100000Z
    SUMMARY:Team meeting
    END:VEVENT
    END:VCALENDAR
    """
)

SUBSCRIBED_ICS = textwrap.dedent(
    """\
    BEGIN:VCALENDAR
    VERSION:2.0
    PRODID:-//Some public feed//EN
    BEGIN:VEVENT
    UID:feed-1
    DTSTAMP:20261001T080000Z
    DTSTART;VALUE=DATE:20261015
    DTEND;VALUE=DATE:20261016
    SUMMARY:Public holiday
    END:VEVENT
    END:VCALENDAR
    """
)


class FakeResponse:
    def __init__(self, status_code, body="", content_type="application/xml; charset=utf-8"):
        self.status_code = status_code
        self.text = body
        self.content = body.encode("utf-8")
        self.headers = {"Content-Type": content_type, "DAV": "1, 3, calendar-access, nc-calendar-webcal-cache"}
        self.reason = ""
        self.url = ""


class FakeNextcloud:
    """Minimal WebDAV/CalDAV responder modelled on Nextcloud's calendar home.

    ``requests`` records every (method, path, headers) so tests can assert on
    what the client actually sent.
    """

    def __init__(self):
        self.requests = []

    # --- niquests.Session surface used by caldav.DAVClient -----------------
    def request(self, method, url, data=None, headers=None, **_kwargs):
        path = urlparse(url).path
        headers = dict(headers or {})
        self.requests.append((method, path, headers))
        webcal = self._webcal_enabled(headers)
        depth = str(headers.get("Depth", "0"))

        if method == "PROPFIND":
            return self._propfind(path, depth, webcal)
        if method == "REPORT":
            return self._report(path, webcal)
        if method == "OPTIONS":
            return FakeResponse(200)
        return FakeResponse(405)

    def close(self):
        pass

    # --- helpers ---------------------------------------------------------------
    @staticmethod
    def _webcal_enabled(headers):
        for key, value in headers.items():
            if key.lower() == provider.NEXTCLOUD_WEBCAL_HEADER.lower():
                return str(value).strip().lower() == "on"
        return False

    def _calendars(self, webcal):
        cals = [
            {
                "href": NATIVE,
                "name": "Personal",
                "color": "#0082C9FF",
                "types": ["<d:collection/>", "<c:calendar/>"],
                "privileges": OWNER_PRIVILEGES,
            }
        ]
        if webcal:
            cals.append(
                {
                    "href": SUBSCRIBED,
                    "name": "Holidays",
                    "color": "#FF0000FF",
                    "types": ["<d:collection/>", "<c:calendar/>", "<cs:subscribed/>"],
                    "privileges": SUBSCRIPTION_PRIVILEGES,
                }
            )
        return cals

    def _props_for(self, path, webcal):
        if path.rstrip("/") == urlparse(BASE_URL).path.rstrip("/"):
            return [f"<d:current-user-principal><d:href>{PRINCIPAL}</d:href></d:current-user-principal>",
                    "<d:resourcetype><d:collection/></d:resourcetype>"]
        if path == PRINCIPAL:
            return [
                f"<d:current-user-principal><d:href>{PRINCIPAL}</d:href></d:current-user-principal>",
                f"<c:calendar-home-set><d:href>{HOME}</d:href></c:calendar-home-set>",
                "<d:resourcetype><d:principal/></d:resourcetype>",
                "<d:displayname>alice</d:displayname>",
            ]
        if path == HOME:
            return ["<d:resourcetype><d:collection/></d:resourcetype>", "<d:displayname>alice</d:displayname>"]
        for cal in self._calendars(webcal):
            if path == cal["href"]:
                return [
                    "<d:resourcetype>" + "".join(cal["types"]) + "</d:resourcetype>",
                    f"<d:displayname>{escape(cal['name'])}</d:displayname>",
                    f"<x1:calendar-color>{cal['color']}</x1:calendar-color>",
                    "<c:supported-calendar-component-set><c:comp name=\"VEVENT\"/></c:supported-calendar-component-set>",
                    "<d:current-user-privilege-set>"
                    + "".join(f"<d:privilege><d:{p}/></d:privilege>" for p in cal["privileges"])
                    + "</d:current-user-privilege-set>",
                ]
        return None

    def _propfind(self, path, depth, webcal):
        props = self._props_for(path, webcal)
        if props is None:
            return FakeResponse(404)
        responses = [self._response(path, props)]
        if depth != "0" and path == HOME:
            for cal in self._calendars(webcal):
                responses.append(self._response(cal["href"], self._props_for(cal["href"], webcal)))
        return FakeResponse(207, self._multistatus(responses))

    def _report(self, path, webcal):
        if path == NATIVE:
            ics = NATIVE_ICS
        elif path == SUBSCRIBED and webcal:
            ics = SUBSCRIBED_ICS
        else:
            return FakeResponse(404)
        props = [f"<c:calendar-data>{escape(ics)}</c:calendar-data>", "<d:getetag>\"1\"</d:getetag>"]
        return FakeResponse(207, self._multistatus([self._response(path + "event.ics", props)]))

    @staticmethod
    def _response(href, props):
        return (
            f"<d:response><d:href>{href}</d:href><d:propstat><d:prop>"
            + "".join(props)
            + "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
        )

    @staticmethod
    def _multistatus(responses):
        return (
            '<?xml version="1.0"?>'
            '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" '
            'xmlns:cs="http://calendarserver.org/ns/" xmlns:x1="http://apple.com/ns/ical/">'
            + "".join(responses)
            + "</d:multistatus>"
        )


@pytest.fixture
def server(monkeypatch):
    """Route every DAVClient the provider builds through one FakeNextcloud."""
    fake = FakeNextcloud()
    real_client = caldav_lib.DAVClient

    class PatchedClient(real_client):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            self.session = fake

    monkeypatch.setattr(caldav_lib, "DAVClient", PatchedClient)
    return fake


def _fetch(url=BASE_URL):
    return provider.fetch("acc-1", "Nextcloud", url, "alice", "secret", year=2026, month=10)


def _calendars_by_name(result):
    return {c["name"]: c for c in result["calendars"]}


# --- make_client ---------------------------------------------------------------

def test_make_client_sends_webcal_header_for_nextcloud_urls():
    client = provider.make_client(BASE_URL, "alice", "secret")
    assert client.headers[provider.NEXTCLOUD_WEBCAL_HEADER] == "On"


def test_make_client_omits_header_for_other_servers():
    client = provider.make_client("https://caldav.icloud.com/", "alice", "secret")
    assert provider.NEXTCLOUD_WEBCAL_HEADER not in client.headers


def test_make_client_nextcloud_flag_overrides_url_heuristic():
    client = provider.make_client("https://dav.example.org/", "alice", "secret", nextcloud=True)
    assert client.headers[provider.NEXTCLOUD_WEBCAL_HEADER] == "On"


# --- discovery ---------------------------------------------------------------------

def test_header_is_present_on_every_discovery_request(server):
    _fetch()
    propfinds = [(m, p, h) for (m, p, h) in server.requests if m == "PROPFIND"]
    assert propfinds, "no discovery requests were made"
    for method, path, headers in server.requests:
        assert FakeNextcloud._webcal_enabled(headers), f"{method} {path} lacked the WebCal header"


def test_subscribed_calendars_are_discovered(server):
    result = _fetch()
    assert "error" not in result
    cals = _calendars_by_name(result)
    assert set(cals) == {"Personal", "Holidays"}
    assert cals["Holidays"]["id"].endswith(SUBSCRIBED)
    assert cals["Holidays"]["color"] == "#FF0000"
    assert cals["Holidays"]["account_id"] == "acc-1"


def test_native_calendar_behaviour_is_unchanged(server):
    result = _fetch()
    personal = _calendars_by_name(result)["Personal"]
    assert personal["id"].endswith(NATIVE)
    assert personal["color"] == "#0082C9"
    assert personal["selected"] is True

    native_events = [e for e in result["events"] if e["calendar_id"] == personal["id"]]
    assert [e["title"] for e in native_events] == ["Team meeting"]
    assert native_events[0]["start"] == "2026-10-10T09:00:00+00:00"
    assert native_events[0]["end"] == "2026-10-10T10:00:00+00:00"


def test_events_are_read_from_subscribed_calendars(server):
    result = _fetch()
    holidays = _calendars_by_name(result)["Holidays"]
    feed_events = [e for e in result["events"] if e["calendar_id"] == holidays["id"]]
    assert [e["title"] for e in feed_events] == ["Public holiday"]
    assert feed_events[0]["start"] == "2026-10-15"
    assert feed_events[0]["calendar_name"] == "Holidays"
    assert feed_events[0]["calendar_color"] == "#FF0000"

    reports = [p for (m, p, h) in server.requests if m == "REPORT"]
    assert SUBSCRIBED in reports


def test_server_hides_subscriptions_without_the_header(server, monkeypatch):
    """Sanity check of the fake: the opt-in is what makes the subscription appear."""
    monkeypatch.setattr(provider, "is_nextcloud_url", lambda url: False)
    result = _fetch()
    assert set(_calendars_by_name(result)) == {"Personal"}
    assert not any(FakeNextcloud._webcal_enabled(h) for (_, _, h) in server.requests)


# --- writability -----------------------------------------------------------------

def test_own_calendars_are_writable(server):
    assert _calendars_by_name(_fetch())["Personal"]["writable"] is True


def test_subscriptions_are_not_writable(server):
    """Saving a new event to a WebCal subscription is refused, so it is flagged."""
    assert _calendars_by_name(_fetch())["Holidays"]["writable"] is False


def test_calendar_without_privileges_counts_as_writable(server, monkeypatch):
    """A server that does not report privileges must not lose its calendars."""
    monkeypatch.setattr(FakeNextcloud, "_calendars", lambda self, webcal: [
        {"href": NATIVE, "name": "Personal", "color": "#0082C9FF",
         "types": ["<d:collection/>", "<c:calendar/>"], "privileges": []},
    ])
    personal = _calendars_by_name(_fetch())["Personal"]
    assert personal["writable"] is True
    assert personal["color"] == "#0082C9"


def test_can_add_events_reads_rfc3744_privilege_sets():
    from lxml import etree

    def privilege_set(*rights):
        return etree.fromstring(
            '<d:current-user-privilege-set xmlns:d="DAV:">'
            + "".join(f"<d:privilege><d:{r}/></d:privilege>" for r in rights)
            + "</d:current-user-privilege-set>"
        )

    assert provider.can_add_events(privilege_set(*OWNER_PRIVILEGES)) is True
    assert provider.can_add_events(privilege_set("read", "all")) is True
    assert provider.can_add_events(privilege_set("read", "write")) is True
    assert provider.can_add_events(privilege_set(*SUBSCRIPTION_PRIVILEGES)) is False
    assert provider.can_add_events(privilege_set("read", "write-content")) is False
    assert provider.can_add_events(None) is None
    assert provider.can_add_events("") is None
