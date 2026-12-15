"""A session's dev servers on the computer (clients/session_upload/session_remote.py,
docs/hub-api.md §8.15): which ports are reported, for whom, and what a stop may end."""

from __future__ import annotations

import contextlib
import os
import socket
import threading
import time
import types

import pytest
import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo

SESSION = "11111111-2222-3333-4444-555555555555"
ME = os.getuid() if hasattr(os, "getuid") else 0


@pytest.fixture
def lsof(monkeypatch, tmp_path):
    """Four listeners: 100 and 105 in the session's folder (one on every address), 101 in another
    folder, 102 another user's in the session's folder."""
    folder = tmp_path / "wt"
    other = tmp_path / "elsewhere"
    folder.mkdir()
    other.mkdir()
    (folder / "web").mkdir()
    listeners = (
        f"p100\nu{ME}\nf9\nn127.0.0.1:3000\n"
        f"p101\nu{ME}\nf9\nn127.0.0.1:4000\n"
        f"p102\nu{ME + 1}\nf9\nn127.0.0.1:5000\n"
        f"p105\nu{ME}\nf9\nn*:5173\n"
    )
    where = {100: folder, 101: other, 102: folder, 105: folder / "web"}
    cwds = "".join(f"p{pid}\nfcwd\nn{path}\n" for pid, path in where.items())

    def fake(argv, seconds):
        assert argv[0] == "lsof" and seconds > 0
        return 0, cwds if "cwd" in argv else listeners

    killed: list[tuple[int, int]] = []
    monkeypatch.setattr(sr, "dev_exec", fake)
    monkeypatch.setattr(sr, "dev_title", lambda host, port: f"App {port}")
    monkeypatch.setattr(sr.os, "kill", lambda pid, sig: killed.append((pid, sig)))
    return folder, killed


def on(paired):
    assert sr.main(["ports", "allow"], paired) == 0
    found = runner(paired)
    return found


def test_nothing_is_reported_or_stopped_while_the_switch_is_off(paired, lsof):
    folder, killed = lsof
    found = runner(paired)
    found.dev_folders = {SESSION: str(folder)}
    assert found.report(0)["dev_servers"] == "off"
    assert sr.stop_dev_server(found, SESSION, 3000) == {"result": "refused", "code": "off"}
    found.dev_servers_step([])
    assert found.dev_at == 0.0 and killed == []


def test_only_processes_of_the_users_own_inside_a_session_folder_are_reported(paired, lsof):
    folder, _ = lsof
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    assert found.report(0)["dev_servers"] == "on"
    assert sr.dev_scan(found) == [
        {"session_id": SESSION, "port": 3000, "bind": "local", "title": "App 3000"},
        {"session_id": SESSION, "port": 5173, "bind": "all", "title": "App 5173"},
    ]


def test_what_goes_to_the_hub_names_no_process_and_no_folder(paired, lsof):
    folder, _ = lsof
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    for server in sr.dev_scan(found):
        assert set(server) <= {"session_id", "port", "bind", "title", "path"}
        assert str(folder) not in repr(server)


def test_a_session_nobody_ran_here_has_no_server(paired, lsof):
    assert sr.dev_scan(on(paired)) == []


def test_a_stop_ends_only_the_process_listening_on_that_port_of_the_session(paired, lsof):
    folder, killed = lsof
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    assert sr.stop_dev_server(found, SESSION, 3000) == {"result": "done"}
    assert [pid for pid, _ in killed] == [100]


def test_a_stop_is_refused_for_a_port_outside_the_session_or_of_another_user(paired, lsof):
    folder, killed = lsof
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    for port in (4000, 5000, 22, 9):
        assert sr.stop_dev_server(found, SESSION, port) == {
            "result": "refused",
            "code": "not_found",
        }
    assert sr.stop_dev_server(found, "other-session", 3000)["code"] == "not_found"
    assert killed == []


def test_a_path_an_agent_printed_is_kept_only_for_a_local_address_and_while_on(paired, lsof):
    folder, _ = lsof
    found = runner(paired)
    sr.note_announced(found, SESSION, [{"text": "see http://localhost:3000/docs"}])
    assert found.dev_paths == {}
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    items = [
        {"text": "ready on http://localhost:3000/docs now"},
        {"text": "see https://example.com:3000/evil and http://localhost:5173"},
        {"kind": "tool", "text": "http://127.0.0.1:99/a;b"},
    ]
    sr.note_announced(found, SESSION, items)
    assert found.dev_paths == {(SESSION, 3000): "/docs", (SESSION, 99): "/a"}
    assert sr.dev_scan(found)[0]["path"] == "/docs"


def serve(handler):
    """A one-connection server on a free loopback port, answering by ``handler(connection)``."""
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)

    def work():
        connection, _ = listener.accept()
        with contextlib.suppress(OSError):
            handler(connection)
        connection.close()
        listener.close()

    threading.Thread(target=work, daemon=True).start()
    return listener.getsockname()[1]


def test_the_title_is_read_from_a_page_that_answers():
    page = b"<html><HEAD><TITLE> My\n app &amp; co </TITLE></head></html>"
    head = b"HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n"
    port = serve(lambda c: (c.recv(1024), c.sendall(head + page)))
    assert sr.dev_title("127.0.0.1", port) == "My app & co"


def test_a_peer_that_never_answers_or_drips_headers_is_cut_at_the_deadline(monkeypatch):
    monkeypatch.setattr(sr, "DEV_PROBE_TOTAL", 0.6)
    monkeypatch.setattr(sr, "DEV_PROBE_SECONDS", 0.4)
    silent = serve(lambda c: time.sleep(3))

    def drip(connection):
        connection.recv(1024)
        for byte in b"HTTP/1.0 200 OK\r\nX-A: b":
            connection.sendall(bytes([byte]))
            time.sleep(0.2)

    dripping = serve(drip)
    for port in (silent, dripping):
        started = time.monotonic()
        assert sr.dev_title("127.0.0.1", port) is None
        assert time.monotonic() - started < 1.8


def test_a_page_that_trickles_its_body_is_cut_at_the_deadline(monkeypatch):
    monkeypatch.setattr(sr, "DEV_PROBE_TOTAL", 0.6)

    def trickle(connection):
        connection.recv(1024)
        connection.sendall(b"HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n<p>")
        for _ in range(30):
            connection.sendall(b"x")
            time.sleep(0.2)

    port = serve(trickle)
    started = time.monotonic()
    assert sr.dev_title("127.0.0.1", port) is None
    assert time.monotonic() - started < 1.8


def test_a_stop_never_waits_for_a_probe(paired, lsof):
    folder, killed = lsof
    found = on(paired)
    found.dev_folders = {SESSION: str(folder)}
    found.hub = types.SimpleNamespace(call=lambda *args, **kwargs: {})
    request = {"id": "ds_0000000000000001", "session_id": SESSION, "port": 3000}
    assert found.dev_busy.acquire(blocking=False)
    worker = threading.Thread(target=found._dev_stop, args=(request,), daemon=True)
    worker.start()
    worker.join(2)
    assert not worker.is_alive() and [pid for pid, _ in killed] == [100]


def test_listeners_are_read_with_their_bind_address():
    text = "p1\nu5\nn127.0.0.1:3000\nn[::1]:3000\np2\nu5\nn*:80\nn[::]:80\nn10.0.0.5:81\n"
    found = {(i["pid"], i["port"]): i["bind"] for i in sr.parse_listeners(text)}
    assert found == {(1, 3000): "local", (2, 80): "all", (2, 81): "all"}
    assert sr.parse_listeners("garbage\nn:::\npx\n") == []


def test_the_address_is_a_plain_host_and_never_a_url(paired, capsys):
    for bad in ("http://mac.local", "mac.local:3000", "mac.local/x", "a b", "-x;ls", ""):
        assert sr.main(["ports", f"--host={bad}"], paired) == 2
    assert "ports" not in sr.load_config(paired)
    assert sr.main(["ports", "allow", "--host", "mac.local"], paired) == 0
    found = runner(paired)
    assert found.report(0)["dev_host"] == "mac.local"
    assert sr.main(["ports", "--no-host"], paired) == 0
    assert "dev_host" not in runner(paired).report(0)
    assert sr.main(["ports", "deny"], paired) == 0
    assert runner(paired).report(0)["dev_servers"] == "off"
