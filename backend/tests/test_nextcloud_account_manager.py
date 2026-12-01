"""Tests for the Nextcloud account manager behind ``waylandar nextcloud-account``.

The connection test is replaced by a recorder, so these run without a server
and check only how accounts are added, edited and removed in the config.
"""

import pytest

from core.cli import apply_nextcloud_account_change, normalize_nextcloud_url


class FakeConnection:
    def __init__(self, ok=True):
        self.ok = ok
        self.calls = []

    def __call__(self, url, username, password):
        self.calls.append((url, username, password))
        return self.ok


def accounts(config):
    return config["providers"]["nextcloud"]["accounts"]


def add(config, conn, **fields):
    payload = {"url": "https://cloud.example.com", "username": "alice", "password": "secret", **fields}
    return apply_nextcloud_account_change(config, "add", payload, conn)


@pytest.mark.parametrize(
    "given, expected",
    [
        ("https://cloud.example.com", "https://cloud.example.com/remote.php/dav"),
        ("https://cloud.example.com/", "https://cloud.example.com/remote.php/dav"),
        ("https://example.com/nc/remote.php/dav/", "https://example.com/nc/remote.php/dav"),
        ("  ", ""),
    ],
)
def test_normalize_nextcloud_url(given, expected):
    assert normalize_nextcloud_url(given) == expected


def test_add_tests_connection_and_stores_account():
    config, conn = {}, FakeConnection()
    result = add(config, conn, name="Work")
    assert result["ok"]
    assert conn.calls == [("https://cloud.example.com/remote.php/dav", "alice", "secret")]
    (acc,) = accounts(config)
    assert acc == {
        "id": result["id"],
        "name": "Work",
        "url": "https://cloud.example.com/remote.php/dav",
        "username": "alice",
        "password": "secret",
        "enabled": True,
    }


def test_add_defaults_label_to_username():
    config = {}
    add(config, FakeConnection())
    assert accounts(config)[0]["name"] == "Nextcloud - alice"


def test_add_failed_connection_changes_nothing():
    config = {}
    result = add(config, FakeConnection(ok=False))
    assert not result["ok"]
    assert accounts(config) == []


def test_add_requires_all_credentials():
    config, conn = {}, FakeConnection()
    result = add(config, conn, password="")
    assert not result["ok"]
    assert conn.calls == []


def test_add_rejects_same_user_on_same_server_but_allows_other_servers():
    config, conn = {}, FakeConnection()
    add(config, conn)
    assert not add(config, conn)["ok"]
    assert add(config, conn, url="https://other.example.org")["ok"]
    assert len(accounts(config)) == 2


def test_update_rename_only_skips_connection_test():
    config, conn = {}, FakeConnection()
    acc_id = add(config, conn)["id"]
    conn.calls.clear()
    result = apply_nextcloud_account_change(
        config,
        "update",
        {"id": acc_id, "name": "Home", "url": "https://cloud.example.com", "username": "alice", "password": ""},
        conn,
    )
    assert result["ok"]
    assert conn.calls == []
    assert accounts(config)[0]["name"] == "Home"
    assert accounts(config)[0]["password"] == "secret"


def test_update_changed_credentials_are_tested_and_kept_on_failure():
    config = {}
    acc_id = add(config, FakeConnection())["id"]
    payload = {"id": acc_id, "url": "https://new.example.com", "username": "alice", "password": ""}

    failing = FakeConnection(ok=False)
    assert not apply_nextcloud_account_change(config, "update", payload, failing)["ok"]
    assert failing.calls == [("https://new.example.com/remote.php/dav", "alice", "secret")]
    assert accounts(config)[0]["url"] == "https://cloud.example.com/remote.php/dav"

    assert apply_nextcloud_account_change(config, "update", payload, FakeConnection())["ok"]
    assert accounts(config)[0]["url"] == "https://new.example.com/remote.php/dav"


def test_update_keeps_enabled_flag():
    config = {}
    acc_id = add(config, FakeConnection())["id"]
    accounts(config)[0]["enabled"] = False
    payload = {"id": acc_id, "name": "X", "url": "https://cloud.example.com", "username": "alice"}
    apply_nextcloud_account_change(config, "update", payload, FakeConnection())
    assert accounts(config)[0]["enabled"] is False


def test_remove_deletes_only_that_account():
    config, conn = {}, FakeConnection()
    first = add(config, conn)["id"]
    second = add(config, conn, url="https://other.example.org")["id"]
    assert apply_nextcloud_account_change(config, "remove", {"id": first}, conn)["ok"]
    assert [a["id"] for a in accounts(config)] == [second]


def test_unknown_id_and_action_are_errors():
    config = {}
    acc_id = add(config, FakeConnection())["id"]
    assert not apply_nextcloud_account_change(config, "remove", {"id": "nope"}, FakeConnection())["ok"]
    assert not apply_nextcloud_account_change(config, "explode", {"id": acc_id}, FakeConnection())["ok"]
