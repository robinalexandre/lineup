"""A terminal in a session's folder, from the apps (hub_terminals.py, docs/hub-api.md §8.22)."""

from __future__ import annotations

import pytest
import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

from lineup_agent.hub_terminals import APP_IDLE, INPUT_IDLE, KEEP, Terminals

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SESSION = "11111111-2222-3333-4444-555555555555"
ROUTE = "/sessions/remote/terminals"
RUNNER = "/sessions/remote/runner/terminals"
SECRET = "sk-ant-api03-" + "A1b2C3d4E5f6G7h8I9j0" * 3


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


@pytest.fixture
def clock(client):
    ticking = Clock()
    client.app.state.hub_terminals = Terminals(clock=ticking)
    return ticking


@pytest.fixture(autouse=True)
def the_session(client, uploader, clock):
    base.a_session(client, uploader, SESSION)


def beat(client, runner, switch="on", **extra):
    return poll(client, runner, terminal=switch, version="1.22", **extra)["terminal_requests"]


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def opened(client, token, **extra):
    body = {"session_id": SESSION, "confirmed": True, "cols": 80, "rows": 24, **extra}
    return post(client, token, ROUTE, body)


def say(client, runner, terminal_id, data="", **extra):
    return post(
        client, runner, f"{RUNNER}/{terminal_id}/output", {"machine": "mac", "data": data, **extra}
    )


def keys(client, runner, terminal_id, wait=0):
    answer = post(client, runner, f"{RUNNER}/{terminal_id}/input", {"machine": "mac", "wait": wait})
    assert answer.status_code == 200, answer.text
    return answer.json()


def a_terminal(client, app_token, runner):
    beat(client, runner)
    created = opened(client, app_token)
    assert created.status_code == 201, created.text
    return created.json()["terminal"]["id"]


def test_the_feature_is_listed(client, app_token):
    assert "sessions_terminal" in get(client, app_token, "/about")["features"]


def test_nothing_opens_until_the_computer_turned_terminals_on_itself(client, app_token, runner):
    assert code_of(opened(client, app_token), 409) == "terminal_off"
    beat(client, runner, switch="off")
    assert code_of(opened(client, app_token), 409) == "terminal_off"
    beat(client, runner)
    assert opened(client, app_token).status_code == 201


def test_an_old_runner_is_refused(client, app_token, runner):
    poll(client, runner, terminal="on", version="1.20")
    assert code_of(opened(client, app_token), 409) == "runner_too_old"
    beat(client, runner)
    assert opened(client, app_token).status_code == 201


def test_only_a_trusted_device_opens_or_uses_one(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert opened(client, token).status_code == 403
        assert client.get(f"{BASE}{ROUTE}/{terminal_id}", headers=bearer(token)).status_code == 403
        typed = post(client, token, f"{ROUTE}/{terminal_id}/input", {"data": "ls\n"})
        assert typed.status_code == 403
    assert opened(client, app_token, confirmed=False).status_code == 422
    assert opened(client, app_token, cols=0).status_code == 422
    assert opened(client, app_token, session_id="../x").status_code == 422
    assert (
        opened(client, app_token, session_id="99999999-2222-3333-4444-555555555555").status_code
        == 404
    )


def test_another_trusted_device_cannot_use_a_terminal_it_did_not_open(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    other = base.pair(client, "app")
    assert client.get(f"{BASE}{ROUTE}/{terminal_id}", headers=bearer(other)).status_code == 404
    assert post(client, other, f"{ROUTE}/{terminal_id}/input", {"data": "x"}).status_code == 404
    assert post(client, other, f"{ROUTE}/{terminal_id}/close").status_code == 404
    assert get(client, other, ROUTE)["terminals"] == []
    assert len(get(client, app_token, ROUTE)["terminals"]) == 1


def test_the_runner_takes_the_request_once_and_answers_through_its_own_routes(
    client, app_token, runner
):
    beat(client, runner)
    terminal_id = opened(client, app_token, cols=100, rows=30).json()["terminal"]["id"]
    (asked,) = beat(client, runner)
    assert asked == {"id": terminal_id, "session_id": SESSION, "cols": 100, "rows": 30}
    assert beat(client, runner) == []
    assert get(client, app_token, f"{ROUTE}/{terminal_id}")["terminal"]["state"] == "opening"
    say(client, runner, terminal_id, "$ ", opened=True)
    view = get(client, app_token, f"{ROUTE}/{terminal_id}")
    assert view["terminal"]["state"] == "open" and view["data"] == "$ " and view["offset"] == 2
    say(client, runner, terminal_id, "ls\r\n")
    again = get(client, app_token, f"{ROUTE}/{terminal_id}", after=2)
    assert again["data"] == "ls\r\n" and again["offset"] == 6 and again["reset"] is False


def test_a_runner_works_only_for_its_own_computer_and_terminals(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    other = post(client, runner, f"{RUNNER}/{terminal_id}/output", {"machine": "pc", "data": "x"})
    assert other.status_code == 422
    stranger = post(client, runner, f"{RUNNER}/tm_0123456789abcdef/output", {"machine": "mac"})
    assert stranger.status_code == 404


def test_what_is_typed_reaches_the_runner_once_and_is_kept_nowhere(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    assert post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "ls -la\n"}).json() == {
        "kept": False
    }
    post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "\x03"})
    post(client, app_token, f"{ROUTE}/{terminal_id}/resize", {"cols": 120, "rows": 40})
    got = keys(client, runner, terminal_id)
    assert got == {"input": "ls -la\n\x03", "resize": {"cols": 120, "rows": 40}, "close": False}
    assert keys(client, runner, terminal_id) == {"input": "", "resize": None, "close": False}
    assert (
        "ls -la" not in client.get(f"{BASE}{ROUTE}/{terminal_id}", headers=bearer(app_token)).text
    )
    state = client.app.state.hub_terminals.items[terminal_id]
    assert state.inbox == [] and "ls -la" not in state.text


def test_the_input_is_bounded(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    for data in ("", "x" * 9000, 3):
        assert (
            post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": data}).status_code
            == 422
        )
    assert (
        post(
            client, app_token, f"{ROUTE}/{terminal_id}/resize", {"cols": 5000, "rows": 1}
        ).status_code
        == 422
    )


def test_output_is_redacted_again_and_never_kept_whole(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, f"export KEY={SECRET}\r\n", opened=True)
    shown = get(client, app_token, f"{ROUTE}/{terminal_id}")["data"]
    assert SECRET not in shown and "export KEY=" in shown
    for _ in range(4):
        say(client, runner, terminal_id, "ab " * 20_000)
    view = get(client, app_token, f"{ROUTE}/{terminal_id}", after=1)
    assert view["reset"] is True and len(view["data"]) == KEEP
    assert len(client.app.state.hub_terminals.items[terminal_id].text) == KEEP


def test_a_close_ends_the_shell_and_drops_everything_it_showed(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, "hello\r\n", opened=True)
    post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "pending"})
    assert post(client, app_token, f"{ROUTE}/{terminal_id}/close").status_code == 200
    assert say(client, runner, terminal_id, "more").json() == {"close": True}
    assert keys(client, runner, terminal_id)["close"] is True
    say(client, runner, terminal_id, "", ended=True, exit=0)
    view = get(client, app_token, f"{ROUTE}/{terminal_id}")
    assert view["terminal"]["state"] == "closed" and view["terminal"]["exit_code"] == 0
    assert view["data"] == ""
    held = client.app.state.hub_terminals.items[terminal_id]
    assert held.text == "" and held.inbox == []
    assert (
        code_of(post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "x"}), 409)
        == "terminal_closed"
    )
    assert get(client, app_token, ROUTE)["terminals"] == []


def test_the_shells_exit_is_told_to_the_app(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, "bye\r\n", opened=True, ended=True, exit=3)
    view = get(client, app_token, f"{ROUTE}/{terminal_id}")
    assert (
        view["terminal"]["state"] == "closed"
        and view["terminal"]["exit_code"] == 3
        and view["data"] == ""
    )


def test_turning_the_switch_off_closes_every_terminal_of_the_computer(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, "$ ", opened=True)
    beat(client, runner, switch="off")
    view = get(client, app_token, f"{ROUTE}/{terminal_id}")
    assert view["terminal"]["state"] == "closed" and view["data"] == ""
    assert "off" in view["terminal"]["detail"]


def test_a_terminal_closes_when_the_app_stops_reading_or_typing(client, app_token, runner, clock):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, "$ ", opened=True)
    clock.now += APP_IDLE / 2
    post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "a"})
    keys(client, runner, terminal_id)
    clock.now += APP_IDLE + 1
    assert keys(client, runner, terminal_id)["close"] is True
    other = a_terminal(client, app_token, runner)
    say(client, runner, other, "$ ", opened=True)
    for _ in range(int(INPUT_IDLE // 200) + 2):
        clock.now += 200
        get(client, app_token, f"{ROUTE}/{other}")
    assert keys(client, runner, other)["close"] is True


def test_a_terminal_the_computer_never_opened_expires(client, app_token, runner, clock):
    beat(client, runner)
    terminal_id = opened(client, app_token).json()["terminal"]["id"]
    clock.now += 61
    view = get(client, app_token, f"{ROUTE}/{terminal_id}")
    assert view["terminal"]["state"] == "closed"


def test_a_computer_holds_only_a_few(client, app_token, runner):
    beat(client, runner)
    for _ in range(3):
        assert opened(client, app_token).status_code == 201
    assert code_of(opened(client, app_token), 429) == "too_many_terminals"


def test_the_rights_and_the_overview_say_where_it_stands(client, app_token, runner):
    beat(client, runner)
    rights = get(client, app_token, f"/sessions/{SESSION}/rights")["terminal"]
    assert rights["computer"] == "on" and rights["kept_after_close"] is False
    machines = get(client, app_token, "/sessions/remote")["machines"]
    assert [m["terminal"] for m in machines if m["machine"] == "mac"] == ["on"]
    beat(client, runner, switch="off")
    assert get(client, app_token, f"/sessions/{SESSION}/rights")["terminal"]["computer"] == "off"


def test_nothing_is_ever_written_to_the_sessions_store(client, app_token, runner):
    terminal_id = a_terminal(client, app_token, runner)
    say(client, runner, terminal_id, "needle-in-the-output\r\n", opened=True)
    post(client, app_token, f"{ROUTE}/{terminal_id}/input", {"data": "needle-typed"})
    store = client.app.state.hub_sessions
    dump = "\n".join(store.db.iterdump())
    assert "needle" not in dump
