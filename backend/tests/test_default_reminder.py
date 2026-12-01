"""Tests for the wizard's default reminder setting (``default_reminder_minutes``).

``input`` and ``save_config`` are replaced, so these never touch the real
config file and check only what ends up in the config dict.
"""

import pytest

from core import cli


@pytest.fixture
def saved(monkeypatch):
    calls = []
    monkeypatch.setattr(cli, "save_config", lambda config: calls.append(dict(config)))
    return calls


def answer(monkeypatch, text):
    monkeypatch.setattr("builtins.input", lambda prompt="": text)


@pytest.mark.parametrize(
    "value, expected",
    [
        (None, "off"),
        (-1, "off"),
        (True, "off"),
        ("10", "off"),
        (0, "at start"),
        (10, "10 min before"),
    ],
)
def test_describe_default_reminder(value, expected):
    config = {} if value is None else {"default_reminder_minutes": value}
    assert cli.describe_default_reminder(config) == expected


@pytest.mark.parametrize("text, minutes", [("10", 10), (" 0 ", 0), ("90", 90)])
def test_sets_minutes(monkeypatch, saved, text, minutes):
    config = {}
    answer(monkeypatch, text)
    cli.change_default_reminder(config)
    assert config["default_reminder_minutes"] == minutes
    assert len(saved) == 1


def test_off_removes_the_key(monkeypatch, saved):
    config = {"default_reminder_minutes": 10}
    answer(monkeypatch, "OFF")
    cli.change_default_reminder(config)
    assert "default_reminder_minutes" not in config
    assert len(saved) == 1


@pytest.mark.parametrize("text", ["", "ten", "-5", "2.5"])
def test_invalid_input_changes_nothing(monkeypatch, saved, text):
    config = {"default_reminder_minutes": 10}
    answer(monkeypatch, text)
    cli.change_default_reminder(config)
    assert config["default_reminder_minutes"] == 10
    assert saved == []
