"""An interactive terminal from the app on the computer (session_remote.py's TerminalRun,
docs/hub-api.md §8.22): off until turned on here, a real pseudo-terminal in the session's own
folder, what it prints redacted before it leaves, what is typed kept nowhere, and ended by the
app's close, the shell's exit, its idle limit or the hub's silence."""

from __future__ import annotations

import os
import re
import sys
import threading
import time

import pytest
import test_session_remote as base
from test_redaction import MUST_MASK
from test_session_remote import SECRET, SESSION, runner, sr, su
from test_session_shell import transcript_of

files, hub, repo, paired = base.files, base.hub, base.repo, base.paired

posix_only = pytest.mark.skipif(sys.platform == "win32", reason="a pseudo-terminal")
ID = "tm_0123456789abcdef"


class Hub:
    """The terminal routes of the hub, in memory: what the runner says, the keys it is given."""

    def __init__(self) -> None:
        self.output: list[dict] = []
        self.keys: list[str] = []
        self.close = False
        self.down = False
        self.lock = threading.Lock()

    def call(self, method, path, body=None, seconds=40.0):
        if self.down:
            raise su.Unreachable("down")
        with self.lock:
            if path.endswith("/output"):
                self.output.append(body)
                return {"close": self.close}
            assert path.endswith("/input")
            keys, self.keys = "".join(self.keys), []
            close = self.close
        if not keys and not close:
            time.sleep(0.05)
        return {"input": keys, "resize": None, "close": close}

    def type(self, text):
        with self.lock:
            self.keys.append(text)

    def said(self):
        with self.lock:
            return "".join(item.get("data", "") for item in self.output)

    def ended(self):
        with self.lock:
            return next((item for item in self.output if item.get("ended")), None)

    def wait_for(self, text, seconds=15.0):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if text in self.said():
                return True
            time.sleep(0.05)
        return False

    def wait_ended(self, seconds=15.0):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if self.ended() is not None:
                return self.ended()
            time.sleep(0.05)
        return None


def gone(pid: int) -> bool:
    """Ended: no such process, or one nobody reaped yet (a zombie)."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    try:
        with open(f"/proc/{pid}/stat", encoding="utf-8") as fh:
            return fh.read().rsplit(")", 1)[1].split()[0] == "Z"
    except OSError:
        return False


def request(**extra):
    return {"id": ID, "session_id": SESSION, "cols": 80, "rows": 24, **extra}


def turned_on(files):
    config = sr.load_config(files)
    config["terminal"] = {"enabled": True}
    sr.save_config(files, config)


@pytest.fixture
def shell(monkeypatch):
    monkeypatch.setenv("SHELL", "/bin/sh")
    monkeypatch.setenv("PS1", "")


@pytest.fixture
def started(paired, repo, shell):
    transcript_of(paired, repo)
    turned_on(paired)
    found = runner(paired)
    fake = Hub()
    found.hub = fake
    yield found, fake
    for run in found.terminals.values():
        run.stop()
        run.thread.join(15)


def open_one(found, **extra):
    sr.terminals_step(found, [request(**extra)])
    return found.terminals[ID]


# --- The switch ----------------------------------------------------------------------------


def test_it_is_off_until_turned_on_here(paired):
    assert runner(paired).report(0)["terminal"] == "off"
    assert sr.main(["terminal"], paired) == 0
    assert sr.main(["terminal", "on"], paired) == 0
    assert sr.terminal_on(sr.load_config(paired)) is (sys.platform != "win32")
    assert runner(paired).report(0)["terminal"] == ("on" if sys.platform != "win32" else "off")
    assert sr.main(["terminal", "off"], paired) == 0
    assert runner(paired).report(0)["terminal"] == "off"
    assert "Terminals" in sr.render_status(paired, sr.load_config(paired))


def test_windows_never_says_on():
    assert sr.terminal_on({"terminal": {"enabled": True}}, windows=True) is False
    assert sr.terminal_on({"terminal": {"enabled": True}}, windows=False) is True
    assert sr.terminal_on({"terminal": {"enabled": "yes"}}, windows=False) is False
    assert sr.terminal_on({}, windows=False) is False


def test_no_terminal_opens_while_the_switch_is_off(paired, repo, shell):
    transcript_of(paired, repo)
    found = runner(paired)
    fake = found.hub = Hub()
    sr.terminals_step(found, [request()])
    assert fake.wait_ended()["ended"] is True
    assert "off on this computer" in fake.ended()["detail"]
    assert (
        found.terminals == {} or not found.terminals[ID].alive() if ID in found.terminals else True
    )


def test_a_request_of_a_wrong_shape_is_dropped(started):
    found, fake = started
    bad = [
        None,
        "x",
        request(id="../x"),
        request(session_id="../../etc"),
        request(cols=0),
        request(rows=9999),
        request(cols="80"),
        request(cols=True),
    ]
    sr.terminals_step(found, bad)
    assert found.terminals == {} and fake.output == []


def test_a_computer_runs_only_a_few(started):
    found, fake = started
    for number in range(sr.MAX_TERMINALS + 1):
        sr.terminals_step(found, [request(id=f"tm_{number:016x}")])
    assert len(found.terminals) == sr.MAX_TERMINALS


# --- What it prints ------------------------------------------------------------------------


def test_a_secret_split_over_two_reads_is_still_masked():
    stream = sr.TerminalStream()
    first = stream.feed(f"export KEY={SECRET[:14]}".encode(), 0.0)
    second = stream.feed(f"{SECRET[14:]}\r\n".encode(), 0.1)
    assert SECRET not in first + second and SECRET[:14] not in first + second
    assert (first + second).startswith("export KEY=") or "export" in first + second


BODY = "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
KEY_LINE = "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW"
PRINTED = [
    (f"$ echo key={SECRET}\r\n", SECRET),
    (f"export API_TOKEN={BODY}\r\n", BODY),
    (f"\x1b[32mghp_{BODY}\x1b[0m\r\n", BODY),
    (f"glpat-{BODY[:20]}\r\n", BODY[:20]),
    (f"the npm one: npm_{BODY}\r\n", BODY),
    (f"Authorization: Bearer {BODY}\r\n", BODY),
    ("postgres://app:Zx9-hunter2-Vb@db.example.com/x\r\n", "Zx9-hunter2-Vb"),
    (f"Password:\r\n\r\n{BODY}\r\n", BODY),
    (f"-----BEGIN PRIVATE KEY-----\r\n{KEY_LINE}\r\n-----END PRIVATE KEY-----\r\n", KEY_LINE),
]


@pytest.mark.parametrize(("printed", "secret"), PRINTED)
@pytest.mark.parametrize("stalled", [False, True], ids=["at once", "after the wait"])
def test_a_secret_is_masked_wherever_the_reads_cut_it(printed, secret, stalled):
    whole = sr.TerminalStream()
    said = whole.feed(printed.encode(), 0.0) + whole.flush(9.0, force=True)
    assert secret not in said and su.MASK in said
    for cut in range(1, len(printed)):
        stream = sr.TerminalStream()
        said = stream.feed(printed[:cut].encode(), 0.0)
        if stalled:
            said += stream.flush(1.0)
        said += stream.feed(printed[cut:].encode(), 1.1) + stream.flush(9.0, force=True)
        # Read slowly, a token's first characters may show: never eight of them, nor the rest.
        assert secret[:8] not in said and secret[8:] not in said, (cut, said)
        assert su.MASK in said


@pytest.mark.parametrize("pause", [0.0, 1.0])
def test_a_secret_that_comes_character_by_character_is_masked(pause):
    for printed, secret in PRINTED:
        stream, said = sr.TerminalStream(), ""
        for number, char in enumerate(printed):
            said += stream.feed(char.encode(), number * pause)
            said += stream.flush(number * pause + 0.9 * pause)
        said += stream.flush(9e9, force=True)
        assert secret[:8] not in said and secret[8:] not in said, said


def said_of(pieces: list[str], stalled: bool) -> str:
    stream, said = sr.TerminalStream(), ""
    for number, piece in enumerate(pieces):
        said += stream.feed(piece.encode(), number)
        said += stream.flush(number + 0.9) if stalled else ""
    return said + stream.flush(9e9, force=True)


# Every private key of the redaction corpus that has its header, and what is of its body.
KEYS = [
    (case["text"], [leak for leak in case["leaks"] if "BEGIN" not in leak and "END" not in leak])
    for case in MUST_MASK
    if re.search(su._PEM_BEGIN + "|Private-Lines:", case["text"])
]
SHAPES = {
    "as it is": lambda line, number: line,
    "carriage returns": lambda line, number: f"{line}\r",
    "coloured": lambda line, number: f"\x1b[33m{line}\x1b[0m\r",
    "cat -n": lambda line, number: f"{number:6d}\t{line}\r",
    "grep -n": lambda line, number: f"\x1b[32m{number}\x1b[m\x1b[36m:\x1b[m{line}\r",
    "quoted": lambda line, number: f'  "{line}\\r\\n" +\r',
}


@pytest.mark.parametrize("shape", SHAPES)
@pytest.mark.parametrize("stalled", [False, True], ids=["at once", "after the wait"])
def test_a_private_key_of_the_corpus_is_masked_wherever_the_reads_cut_it(shape, stalled):
    assert len(KEYS) > 25
    for key, leaks in KEYS:
        lines = enumerate(key.split("\n"), 1)
        printed = "\n".join(SHAPES[shape](line, number) for number, line in lines) + "\n$ "
        # Whole, the shared rules may miss a decorated one: what they hide stays hidden.
        whole = said_of([printed], False)
        hidden = [leak for leak in leaks if leak not in whole]
        assert hidden or not leaks or shape != "as it is", (key, whole)
        for cut in range(1, len(printed)):
            said = said_of([printed[:cut], printed[cut:]], stalled)
            assert not any(leak in said for leak in hidden), (cut, key, said)


@pytest.mark.parametrize("shape", SHAPES)
@pytest.mark.parametrize("size", [100, 1024, 4096])
@pytest.mark.parametrize("stalled", [False, True], ids=["at once", "after the wait"])
def test_a_long_private_key_is_masked_to_its_end(shape, size, stalled):
    body = [f"Zx{number:04d}" + "aB3dE7gH9k" * 5 + "+/Qw3rTy" for number in range(1300)]
    key = ["-----BEGIN RSA PRIVATE KEY-----", *body, "Qw==", "-----END RSA PRIVATE KEY-----"]
    printed = "$ show\r\n"
    printed += "\n".join(SHAPES[shape](line, number) for number, line in enumerate(key))
    printed += "\nafter the key\r\n$ "
    assert len(printed) > 80_000
    for shift in (7, 63):
        cuts = [0, *range(shift, len(printed), size), len(printed)]
        said = said_of([printed[a:b] for a, b in zip(cuts, cuts[1:], strict=False)], stalled)
        assert "aB3dE7gH9k" not in said and "Qw==" not in said and "Zx0" not in said
        assert said.startswith("$ show") and said.endswith("after the key\r\n$ ")


def test_a_key_written_on_one_line_is_masked_to_its_end():
    body = "\\n".join("aB3dE7gH9k" * 6 for _ in range(200))
    key = f"-----BEGIN PRIVATE KEY-----\\n{body}\\n-----END PRIVATE KEY-----"
    printed = f'{{"private_key": "{key}\\n", "x": 1}}\r\n'
    assert len(printed) > sr.TERMINAL_LINE_MAX
    for size in (100, 1024, 4096):
        said = said_of([printed[at : at + size] for at in range(0, len(printed), size)], True)
        assert "aB3dE7gH9k" not in said and said.endswith('"x": 1}\r\n')


PROMPT = "sam@mac project % "
HEADER = "-----BEGIN RSA PRIVATE KEY-----"
LOG = "".join(
    f"commit {n:040x}\r\nAuthor: Sam <sam@example.com>\r\nDate:   Sat Dec 26 2026\r\n\r\n"
    f"    fix number {n}\r\n\r\n"
    for n in range(1, 31)
)
BUILD = "".join(
    f"[{n}/40] Compiling /Users/sam/dev/project/src/module{n}.c\r\n  warning: unused variable\r\n"
    for n in range(1, 41)
)
CUT_KEY = [f"Zx{n}" + "aB3dE7gH9k" * 6 for n in range(2)]
NAMED = {
    "in code": [
        f'grep -rn BEGIN src\r\nsrc/keys.py:12:    if text.startswith("{HEADER}"):\r\n',
        *(PROMPT, "git log\r\n", LOG, PROMPT, "echo still here\r\nstill here\r\n", PROMPT),
    ],
    "in a sentence": [
        f"cat notes.md\r\nA key file starts with {HEADER} and ends with the END line.\r\n",
        *(PROMPT, "make\r\n", BUILD, PROMPT),
    ],
    "on its own line, then a build": [f"grep BEGIN x\r\n{HEADER}\r\n", BUILD, PROMPT, LOG, PROMPT],
    "a cut key": [
        "head -3 id_rsa\r\n" + "".join(f"{line}\r\n" for line in [HEADER, *CUT_KEY]),
        *(PROMPT, "ls -l /Users/sam/dev/project/src\r\n"),
        *(f"-rw-r--r--  1 sam  staff  120 Dec 26 03:1{n} file{n}.txt\r\n" for n in range(4)),
        *(PROMPT, "make\r\n", BUILD, PROMPT),
    ],
    "in an editor": [
        f"\x1b[?1049h\x1b[H\x1b[1;1H{HEADER}\x1b[2;1H~\x1b[3;1H~",
        "".join(f"\x1b[{n};1H\x1b[K{n} someLongIdentifierName = value{n}" for n in range(2, 30)),
        *("\x1b[?1049l", PROMPT, "ls\r\nREADME.md  src  tests\r\n", PROMPT),
    ],
    "in an editor, on its own line": [
        f"\x1b[?1049h\x1b[H{HEADER}\r\nsome notes\r\n~\r\n\x1b[24;1Hfile\x1b[1;1H",
        *("\x1b[?1049l", PROMPT, "ls\r\n", PROMPT),
    ],
}


@pytest.mark.parametrize("name", NAMED)
@pytest.mark.parametrize("size", [1024, 4096, 7])
def test_a_header_that_is_only_named_hides_nothing_else(name, size):
    pieces = [p[at : at + size] for p in NAMED[name] for at in range(0, len(p), size)]
    expected = "".join(NAMED[name]).replace(HEADER, su.MASK)
    for line in CUT_KEY:
        expected = expected.replace(f"{line}\r\n", "")
    # Read by small pieces, the header's own first words show before it is one.
    said = re.sub(r"-----BEGIN[A-Z -]*(?=\[secret\])", "", said_of(pieces, size != 7))
    assert said == expected


@pytest.mark.parametrize("stalled", [False, True])
@pytest.mark.parametrize("numbers", [False, True])
def test_a_key_drawn_by_an_editor_is_masked_and_its_screen_is_not(numbers, stalled):
    body = ["MIIEowIBAAKCAQEAuSU" + "xTq7Rz2Lw9" * 4, *CUT_KEY]
    rows = [HEADER, *body, "-----END RSA PRIVATE KEY-----", "~"]
    drawn = [f"{n:3d} {row}" if numbers else row for n, row in enumerate(rows, 1)]
    screen = "".join(f"\x1b[{n};1H\x1b[K{row}" for n, row in enumerate(drawn, 1))
    printed = f"\x1b[?1049h\x1b[H{screen}\x1b[?1049l{PROMPT}ls\r\nREADME.md\r\n{PROMPT}"
    for cut in range(len(printed)):
        said = said_of([printed[:cut], printed[cut:]], stalled)
        for row in body:
            assert not any(row[at : at + 8] in said for at in range(len(row) - 7)), (cut, said)
        assert said.endswith(f"~\x1b[?1049l{PROMPT}ls\r\nREADME.md\r\n{PROMPT}"), (cut, said)
        assert all(f"\x1b[{n};1H" in said for n in range(2, len(rows) + 1)), (cut, said)


@pytest.mark.parametrize("end", ["$", "+"])
def test_a_key_line_of_letters_first_waits_behind_a_decorated_header(end):
    row = "MIIEowIBAAKCAQEAuSU" + "xTq7Rz2Lw9" * 4
    printed = f"{HEADER}{end}\r\n {row}{end}\r\n"
    for cut in range(1, len(printed)):
        assert row[:8] not in said_of([printed[:cut], printed[cut:]], False), cut


def test_a_key_line_behind_a_log_s_words_stays_hidden():
    lines = [HEADER, *CUT_KEY, "Qw==", "-----END RSA PRIVATE KEY-----"]
    printed = "".join(f"Dec 26 03:20 host the app wrote: {line}\r\n" for line in lines)
    said = said_of([printed[at : at + 50] for at in range(0, len(printed), 50)], True)
    assert "aB3dE7gH9k" not in said and "Qw==" not in said


@pytest.mark.parametrize("stalled", [False, True])
def test_a_word_printed_after_a_masked_line_is_never_lost(stalled):
    # A shell with no prompt: the shared rules take such a word for the end of a wrapped token.
    for word in ("sum-3", "ok", "documentation", "hello"):
        printed = f"echo key={SECRET}\r\necho sum-$((1+2))\r\nkey={SECRET}\r\n{word}\r\n"
        for cut in range(1, len(printed)):
            said = said_of([printed[:cut], printed[cut:]], stalled)
            assert said.endswith(f"{word}\r\n") and SECRET[12:] not in said, (cut, said)
        assert said_of(list(printed), stalled).endswith(f"{word}\r\n")
    # A token a program really wrapped stays masked.
    said = said_of([f"{SECRET[:30]}\r\n", f"{BODY}\r\n"], stalled)
    assert BODY not in said


def test_a_key_s_first_line_alone_hides_little_of_what_follows():
    for after in ("sam@mac ~ % ", "$ ", "total 12\r\nnotes.txt\r\n$ "):
        stream, said = sr.TerminalStream(), ""
        stream.feed(b"$ grep\r\n-----BEGIN PRIVATE KEY-----\r\n", 0.0)
        said += stream.feed(after.encode(), 1.0) + stream.flush(1.3)
        assert said.endswith(after.split("\n")[-1]), said
        assert "notes.txt" in said or "notes" not in after
        # Then typing shows again at once.
        assert stream.feed(b"ls", 2.0) == "ls"
    lines = [f"line {number} of a guide\r\n" for number in range(8)]
    said = said_of(["-----BEGIN PRIVATE KEY-----\r\n", *lines], False)
    assert all(line in said for line in lines)


def test_a_user_and_password_or_a_run_with_separators_waits_too():
    for held in ("jane:hunter2x", "wJalrXUtnFEMI/K7MDENG/bPxRfiCY", "Zx9qLm27.VbTr84=KdPw"):
        stream = sr.TerminalStream()
        assert stream.feed(f"$ {held}".encode(), 0.0) == "$ ", held
    line = "$ curl https://jane:hunter2x@db.example.com/ -u jane:hunter2x "
    for cut in range(1, len(line)):
        stream = sr.TerminalStream()
        said = stream.feed(line[:cut].encode(), 0.0) + stream.feed(line[cut:].encode(), 0.1)
        assert "hunter2x" not in said, cut


def test_a_word_that_may_open_a_secret_waits_a_moment():
    stream = sr.TerminalStream()
    assert stream.feed(b"prompt$ ghp_a1", 10.0) == "prompt$ "
    # More of it does not put the wait off.
    assert stream.feed(b"B2", 10.2) == "" and stream.flush(10.2) == ""
    assert stream.flush(10.3) == "ghp_a1B2"
    assert stream.flush(11.0) == ""
    stream = sr.TerminalStream()
    assert stream.feed(b"FOO=bar", 12.0) == "" and stream.flush(12.3) == "FOO=bar"


def test_a_word_masked_too_early_is_written_out_once_it_ends():
    stream = sr.TerminalStream()
    assert stream.feed(b"npm_config_cache", 0.0) == ""
    assert stream.flush(1.0) == f"npm_{su.MASK}"
    assert stream.feed(b"_dir ", 2.0) == "config_cache_dir "


def test_ordinary_typing_and_multibyte_characters_pass_at_once():
    for typed in (
        "ls",
        "git commit -m 'fix the login page' --no-verify",
        "cd ~/dev/my-long-folder",
        "/usr/local/Cellar/Python3.12/lib",
        "src/lineup_agent/v2/hub.py",
        "./Apps/MyApp2/Main.swift",
        "docker run -p 8080:3000 --rm --max-count 12 localhost:3000",
        "at 10:30",
    ):
        stream = sr.TerminalStream()
        assert [stream.feed(char.encode(), 0.0) for char in typed] == list(typed)
    stream = sr.TerminalStream()
    long_word = "abcdefghijklmnop"
    assert stream.feed(long_word.encode(), 0.0) == long_word
    stream = sr.TerminalStream()
    raw = "caf\u00e9".encode()
    assert stream.feed(raw[:4], 0.0) == "caf"
    assert stream.feed(raw[4:], 0.0) == "\u00e9"


# --- A real pseudo-terminal -----------------------------------------------------------------


@posix_only
def test_a_shell_runs_in_the_sessions_folder_and_its_output_and_exit_reach_the_hub(started, repo):
    found, fake = started
    run = open_one(found)
    fake.type("pwd; echo sum-$((1+2))\n")
    assert fake.wait_for("sum-3"), fake.said()
    assert str(repo.resolve()) in fake.said().replace("\r", "")
    assert fake.output[0]["opened"] is True
    fake.type("exit 3\n")
    end = fake.wait_ended()
    assert end is not None and end["exit"] == 3
    run.thread.join(15)
    assert not run.alive()


@posix_only
def test_it_is_a_real_terminal_with_the_size_the_app_asked_for(started):
    found, fake = started
    open_one(found, cols=100, rows=30)
    fake.type("stty size; tty; echo $TERM $LINEUP_TERMINAL\n")
    assert fake.wait_for("xterm-256color 1"), fake.said()
    assert "30 100" in fake.said() and "/dev/" in fake.said()


@posix_only
def test_what_it_prints_is_redacted_before_it_leaves_and_what_is_typed_is_not_logged(started):
    found, fake = started
    open_one(found)
    fake.type(f"echo key={SECRET}\n")
    # Its own line, after the one the shell echoes: all of it went through.
    fake.type("echo sum-$((1+2))\n")
    assert fake.wait_for("sum-3"), fake.said()
    assert su.MASK in fake.said()
    assert SECRET[4:12] not in fake.said() and SECRET[12:] not in fake.said()
    log = found.files.log
    assert SECRET[:20] not in (log.read_text(encoding="utf-8") if log.exists() else "")


@posix_only
@pytest.mark.parametrize("read", [3, 4096])
@pytest.mark.parametrize("shell_path", ["/bin/sh", "/bin/dash", "/bin/bash"])
def test_the_line_after_a_masked_one_comes_from_any_shell(started, monkeypatch, shell_path, read):
    if not os.access(shell_path, os.X_OK):
        pytest.skip(f"no {shell_path} here")
    monkeypatch.setenv("SHELL", shell_path)
    monkeypatch.setattr(sr, "TERMINAL_READ", read)
    found, fake = started
    open_one(found)
    fake.type(f"echo key={SECRET}\necho sum-$((1+2))\n")
    assert fake.wait_for("sum-3"), fake.said()
    assert SECRET[12:] not in fake.said()


@posix_only
def test_the_apps_close_ends_the_shell_and_what_it_started(started, tmp_path):
    found, fake = started
    run = open_one(found)
    marker = tmp_path / "pid"
    fake.type(f"sh -c 'echo $$ > {marker}; echo up-$$; exec sleep 300'\n")
    assert fake.wait_for("up-")
    end = time.monotonic() + 10
    while not marker.exists() and time.monotonic() < end:
        time.sleep(0.05)
    child = int(marker.read_text())
    fake.close = True
    assert fake.wait_ended() is not None
    run.thread.join(15)
    assert not run.alive()
    time.sleep(0.3)
    assert gone(child)


@posix_only
def test_nothing_typed_for_a_while_closes_it(started, monkeypatch):
    found, fake = started
    monkeypatch.setattr(sr, "TERMINAL_IDLE", 0.3)
    run = open_one(found)
    end = fake.wait_ended()
    assert end is not None and "nothing was typed" in end["detail"]
    run.thread.join(15)


@posix_only
def test_a_hub_that_stays_silent_closes_it(started, monkeypatch):
    found, fake = started
    monkeypatch.setattr(sr, "TERMINAL_LOST", 0.3)
    run = open_one(found)
    assert fake.wait_for("") and fake.wait_ended(0.01) is None
    fake.down = True
    run.thread.join(20)
    assert not run.alive()


@posix_only
def test_a_session_whose_folder_is_not_here_is_refused_with_a_reason(paired, shell):
    turned_on(paired)
    found = runner(paired)
    fake = found.hub = Hub()
    sr.terminals_step(found, [request()])
    end = fake.wait_ended()
    assert end is not None and "folder" in end["detail"]


@posix_only
def test_turning_the_switch_off_ends_the_terminals_at_the_next_step(started):
    found, fake = started
    run = open_one(found)
    config = sr.load_config(found.files)
    config["terminal"] = {"enabled": False}
    found.config = config
    sr.terminals_step(found, [])
    assert fake.wait_ended() is not None
    run.thread.join(15)
