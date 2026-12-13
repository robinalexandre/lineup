"""The agent pairing the coder's uploader and runner by itself (coder_pairing.py)."""

from __future__ import annotations

import json
from types import SimpleNamespace
from typing import Any

import httpx
import pytest
from pydantic import SecretStr

from lineup_agent import main as agent_main
from lineup_agent.coder_pairing import CoderPairing, hub_address

HUB = "https://lineup.example.com/hub/v1"


class Coder:
    """A stand-in for the coder's /pairing routes."""

    def __init__(self, uploader: bool = False, runner: bool = False, up: bool = True) -> None:
        self.state = {"uploader": uploader, "runner": runner}
        self.up = up
        self.posted: list[dict[str, Any]] = []
        self.auth: set[str] = set()

    def handle(self, request: httpx.Request) -> httpx.Response:
        if not self.up:
            raise httpx.ConnectError("down")
        self.auth.add(request.headers["Authorization"])
        if request.method == "GET":
            return httpx.Response(200, json=self.state)
        body = json.loads(request.content)
        self.posted.append(body)
        for kind in self.state:
            self.state[kind] = self.state[kind] or f"{kind}_code" in body
        return httpx.Response(200, json=self.state)


def pairing(coder: Coder, minted: list[tuple[str, str]]) -> CoderPairing:
    def mint(kind: str, name: str) -> str:
        minted.append((kind, name))
        return f"code-{kind}"

    http = httpx.AsyncClient(transport=httpx.MockTransport(coder.handle))
    return CoderPairing(http, "http://coder:8100/", "coder-secret", HUB, mint)


async def test_it_mints_both_codes_for_an_unpaired_coder():
    coder, minted = Coder(), []

    assert await pairing(coder, minted).once() is True

    assert minted == [("uploader", "coder uploader"), ("runner", "coder runner")]
    assert coder.posted == [
        {"hub_url": HUB, "uploader_code": "code-uploader", "runner_code": "code-runner"}
    ]
    assert coder.auth == {"Bearer coder-secret"}


async def test_it_mints_only_what_is_missing():
    coder, minted = Coder(uploader=True), []

    await pairing(coder, minted).once()

    assert minted == [("runner", "coder runner")]
    assert coder.posted == [{"hub_url": HUB, "runner_code": "code-runner"}]


async def test_a_paired_coder_gets_no_code_only_the_address_to_allow_new_repos():
    coder, minted = Coder(uploader=True, runner=True), []

    assert await pairing(coder, minted).once() is True

    assert minted == []
    assert coder.posted == [{"hub_url": HUB}]


async def test_a_coder_that_does_not_answer_is_quiet_and_tried_again(caplog):
    coder, minted = Coder(up=False), []
    auto = pairing(coder, minted)

    with caplog.at_level("WARNING"):
        assert await auto.once() is False
        assert await auto.once() is False

    assert minted == []
    assert caplog.records == []
    coder.up = True
    assert await auto.once() is True


async def test_a_code_the_coder_could_not_use_is_not_a_success(caplog):
    coder = Coder()
    original = coder.handle

    def refuse(request: httpx.Request) -> httpx.Response:
        if request.method == "POST":
            return httpx.Response(
                200, json={"uploader": True, "runner": False, "errors": {"runner": "refused"}}
            )
        return original(request)

    http = httpx.AsyncClient(transport=httpx.MockTransport(refuse))
    auto = CoderPairing(http, "http://coder:8100", "t", HUB, lambda kind, name: "x")

    with caplog.at_level("WARNING"):
        assert await auto.once() is False

    assert "the runner was refused: refused" in caplog.text


def test_the_hub_address_is_https_only():
    assert hub_address("https://lineup.example.com/", "/hub/v1") == HUB
    assert hub_address("http://lineup.local", "/hub/v1") is None
    assert hub_address(None, "/hub/v1") is None


def settings(**changes: Any) -> SimpleNamespace:
    values: dict[str, Any] = {
        "coder_auto_pair": True,
        "coder_url": "http://coder:8100",
        "coder_token": SecretStr("coder-secret"),
        "public_url": "https://lineup.example.com",
    }
    values.update(changes)
    return SimpleNamespace(**values)


class Store:
    def __init__(self) -> None:
        self.minted: list[tuple[str, str, str]] = []

    def mint_code(self, kind: str, name: str, created_by: str) -> SimpleNamespace:
        self.minted.append((kind, name, created_by))
        return SimpleNamespace(code="abc")


@pytest.mark.parametrize(
    "changes",
    [
        {"coder_auto_pair": False},
        {"coder_url": None},
        {"coder_token": None},
        {"public_url": None},
        {"public_url": "http://lineup.local"},
    ],
)
def test_nothing_starts_when_it_is_off_or_the_coder_or_the_address_is_missing(changes):
    app = SimpleNamespace(state=SimpleNamespace(hub=Store()))

    assert agent_main.start_coder_pairing(app, settings(**changes), None) == []


async def test_it_starts_and_mints_as_the_agent(monkeypatch):
    store = Store()
    app = SimpleNamespace(state=SimpleNamespace(hub=store))
    made: list[CoderPairing] = []
    real = CoderPairing

    def build(*args: Any, **kwargs: Any) -> CoderPairing:
        auto = real(*args, **kwargs)
        made.append(auto)
        return auto

    async def idle(self: CoderPairing) -> None:
        return None

    monkeypatch.setattr(agent_main, "CoderPairing", build)
    monkeypatch.setattr(CoderPairing, "run", idle)

    tasks = agent_main.start_coder_pairing(app, settings(), None)
    for task in tasks:
        await task

    assert len(tasks) == 1
    assert made[0]._mint("runner", "coder runner") == "abc"
    assert store.minted == [("runner", "coder runner", "agent")]
    assert made[0]._hub_url == HUB
