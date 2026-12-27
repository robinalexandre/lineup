"""The windows a click opens and the pages that close by themselves: what the tools decide,
on fake pages, then local pages in a real Chromium driven over its control port, as in
production, when one is installed (`patchright install chromium`); skipped otherwise, as in
CI."""

import socket
from types import SimpleNamespace

import pytest

from lineup_agent import password_fill
from lineup_agent.conversations import Conversation
from lineup_agent.password_fill import Secret, hold_login
from lineup_agent.tools import RemoteBrowser, ToolContext, ToolError, build_browser_tools, web_pages
from lineup_agent.tools import browser as browser_module
from lineup_agent.tools.base import ParkInstead, WithImage
from tests.test_browser import FakePage, browser, public_dns, tools  # noqa: F401 - fixtures
from tests.test_browser_nested_content import ids, served  # noqa: F401 - fixture

RECORD = "https://archive.example/record"
VIEWER = "https://archive.example/viewer"


class TargetClosedError(Exception):
    """Patchright's own, told by its name."""


class Tab(FakePage):
    async def evaluate(self, script, arg=None):
        if self.closed:
            raise TargetClosedError(
                "Page.evaluate: Target page, context or browser has been closed"
            )
        return await super().evaluate(script, arg)

    async def wait_for_load_state(self, *_, **__):
        pass

    async def close(self):
        self.closed = True


@pytest.fixture
async def record(browser, ctx, monkeypatch):  # noqa: F811 - the fixture
    """The tools on a record's page, whose click does what a test says."""
    monkeypatch.setattr(browser_module, "WINDOW_SECONDS", 0.05)
    monkeypatch.setattr(browser_module, "WINDOW_POLL_SECONDS", 0.01)
    page = Tab()
    browser.use(page)
    browser.record = page
    browser.call = {name: tool.handler for name, tool in tools(browser).items()}
    await browser.call["browser_open"]({"url": RECORD}, ctx)
    return browser


def opens(page, *windows, closing=False):
    def click():
        for window in windows:
            page.emit("popup", window)
        page.closed = closing

    page.clicking = click


async def click(remote, ctx, **args):
    result = await remote.call["browser_click"]({"element": "1", **args}, ctx)
    return result.data if isinstance(result, WithImage) else result


async def test_a_window_a_click_opens_is_followed_and_acted_in(record, ctx):
    viewer = Tab(VIEWER)
    opens(record.record, viewer)

    result = await record.call["browser_click"]({"element": "1"}, ctx)

    assert result.data["url"] == VIEWER and "new window" in result.data["window"]
    assert VIEWER.encode() in result.image
    await click(record, ctx)
    assert (record.record.clicked, viewer.clicked) == (["1"], ["1"])


async def test_a_page_that_closes_as_it_opens_a_window_does_not_fail_the_click(record, ctx):
    opens(record.record, Tab(VIEWER), closing=True)
    assert (await click(record, ctx))["url"] == VIEWER


async def test_a_window_no_event_told_is_found_by_chrome_s_own_ids(record, ctx):
    # Patchright drops the event of a window whose opener closed at once.
    viewer, earlier, stranger = Tab(VIEWER), Tab(f"{RECORD}/2"), Tab("https://bank.example/")
    names = {record.record: "R", viewer: "V", earlier: "E", stranger: "S"}

    async def session(page):
        async def send(method, params=None):
            if method == "Target.getTargetInfo":
                return {"targetInfo": {"targetId": names[page]}}
            return {"root": {}}

        async def detach():
            pass

        return SimpleNamespace(send=send, detach=detach)

    context = SimpleNamespace(new_cdp_session=session, pages=[record.record, earlier])
    for page in names:
        page.context = context

    def created(target, opener):
        info = {"type": "page", "targetId": target, "openerId": opener}
        record._on_target({"targetInfo": info})

    created("E", "R")

    def click_():
        created("V", "R")
        created("S", "elsewhere")
        context.pages = [earlier, viewer, stranger]
        record.record.closed = True

    record.record.clicking = click_

    assert (await click(record, ctx))["url"] == VIEWER
    assert record.windows_of(record.record) == [earlier, viewer] and not stranger.snapshots


async def test_a_window_that_closes_or_stays_blank_leaves_the_page_as_it_was(record, ctx):
    gone = Tab(VIEWER)
    gone.closed = True
    opens(record.record, gone)
    snap = await click(record, ctx)
    assert snap["url"] == RECORD and "closed by itself" in snap["window"]

    opens(record.record, Tab("about:blank"))
    snap = await click(record, ctx)
    assert snap["url"] == RECORD and "shows no page" in snap["window"]


async def test_a_file_a_window_hands_over_is_the_click_s_and_the_page_stays(
    record, ctx, tmp_path, monkeypatch
):
    monkeypatch.setattr(browser_module, "DOWNLOAD_WAIT_SECONDS", 1)
    (tmp_path / "guid").write_bytes(b"%PDF-1.7 scan")
    window = Tab("about:blank")

    def click_():
        record.record.emit("popup", window)
        record._finished["guid"] = f"{VIEWER}/scan.pdf"
        window.closed = True

    record.record.clicking = click_
    file = await record.call["browser_click"]({"element": "1", "download": True}, ctx)

    assert file.data == b"%PDF-1.7 scan"
    assert await record.tab(ctx) is record.record


async def test_a_page_that_closes_gives_way_to_the_one_that_opened_it(record, ctx):
    viewer = Tab(VIEWER)
    opens(record.record, viewer)
    await click(record, ctx)
    opens(viewer, closing=True)

    snap = await click(record, ctx)

    assert snap["url"] == RECORD and "closed by itself after the click" in snap["window"]
    assert await record.tab(ctx) is record.record


@pytest.mark.parametrize("name", ["browser_click", "browser_type"])
async def test_a_number_of_a_closed_page_never_acts_on_the_one_behind(record, ctx, name):
    viewer = Tab(VIEWER)
    opens(record.record, viewer)
    await click(record, ctx)
    viewer.closed = True

    if name == "browser_click":
        snap = await click(record, ctx)
        assert snap["url"] == RECORD and "nothing was clicked" in snap["window"]
    else:
        with pytest.raises(ToolError, match="closed by itself.*new snapshot"):
            await record.call[name]({"element": "1", "text": "x"}, ctx)
    assert record.record.clicked == ["1"] and not record.record.typed


async def test_the_user_s_tab_of_another_site_is_never_shown_in_place_of_a_closed_one(record, ctx):
    bank = Tab("https://bank.example/account")
    record.fake.closed = True
    record.other_tabs.append(bank)
    opens(record.record, closing=True)

    result = await click(record, ctx)

    assert set(result) == {"window"} and "browser_open" in result["window"]
    assert not bank.snapshots and "bank.example" not in ctx.page_hosts


async def test_a_window_on_another_site_meets_the_same_refusal_as_a_link(record, ctx):
    other = Tab("https://ads.example/offer")
    opens(record.record, other)

    with pytest.raises(ParkInstead, match="ads.example can't be opened"):
        await click(record, ctx)

    assert other.url == "about:blank" and not other.snapshots
    assert await record.tab(ctx) is record.record


async def test_a_window_opened_while_a_login_is_held_is_left_to_the_user(record, ctx):
    viewer = Tab(VIEWER)
    opens(record.record, viewer)
    hold_login(record.record)

    assert (await click(record, ctx))["status"] == "login_in_progress"
    assert await record.tab(ctx) is record.record and not viewer.snapshots


async def test_a_window_of_a_tab_a_login_was_filled_in_is_swept_too(record, ctx):
    viewer = Tab(VIEWER)
    opens(record.record, viewer)
    print_ = Secret("hunter2-secret").fingerprint()
    hold_login(record.record, print_)
    password_fill._TABS[record.record]["held"] = False

    await click(record, ctx)

    assert viewer.swept and password_fill.login_prints(viewer) == [print_]


async def test_a_run_s_window_stays_the_run_s_and_closes_with_it(record, ctx):
    own, viewer = Tab(RECORD), Tab(VIEWER)
    record._run_pages.append(own)
    ctx.own_tab = own
    opens(own, viewer)

    await click(record, ctx)

    assert ctx.own_tab is viewer and viewer in record._run_pages
    assert record._current is record.record
    await record.close_tab(own)
    assert own.closed and viewer.closed and record._run_pages == []


# In a real Chromium.
SITE = "http://archive.example"
WINOPEN = (
    "<script>function winopen(address) { const newwin = window.open('');"
    " newwin.location = address; }</script>"
)


def linked(title, script):
    return f"""{WINOPEN}<h1>{title}</h1><a href="#" onclick="{script}">Open</a>"""


PAGES = {
    "/search": linked("Search", "winopen('/record')"),
    "/record": linked("Record", "winopen('/viewer'); window.close()"),
    "/viewer": """<h1>Viewer</h1><button onclick="this.textContent = 'Zoomed'">Zoom</button>
        <button onclick="window.close()">Leave</button>""",
    "/brief": linked("Brief", "winopen('/closing')"),
    "/closing": "<script>setTimeout(() => window.close(), 100)</script>",
    "/inside": linked("Inside", "winopen('http://router.example/admin')"),
    "/away": linked("Away", "winopen('http://ads.example/offer')"),
}


@pytest.fixture
async def archive(tmp_path, monkeypatch, served):  # noqa: F811 - the fixture
    """The tools connected to a real browser by its control port."""
    async_api = pytest.importorskip("patchright.async_api")

    async def resolve(host):
        return ["192.168.1.50" if host == "router.example" else "93.184.215.14"]

    monkeypatch.setattr(web_pages, "resolve", resolve)
    monkeypatch.setattr(browser_module, "resolve", resolve)
    monkeypatch.setattr(browser_module, "SETTLE_SECONDS", 0.5)
    monkeypatch.setattr(browser_module, "WINDOW_SECONDS", 2)
    monkeypatch.setattr(browser_module, "LOAD_SECONDS", 0)
    monkeypatch.setattr(browser_module, "PACE", 0)
    served.update({SITE + path: body for path, body in PAGES.items()})
    served["http://router.example/admin"] = served["http://ads.example/offer"] = "<h1>Reached</h1>"
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        port = free.getsockname()[1]
    async with async_api.async_playwright() as playwright:
        try:
            chromium = await playwright.chromium.launch(
                args=[
                    f"--remote-debugging-port={port}",
                    f"--host-resolver-rules=MAP *.example 127.0.0.1:{served['port']}",
                ]
            )
        except Exception as exc:
            pytest.skip(f"no Chromium to open the pages: {exc}")
        remote = RemoteBrowser(
            "127.0.0.1", port, "https://browser.example", tmp_path, tmp_path / "sites.json", []
        )
        remote.call = {t.name: t.handler for t in build_browser_tools(remote)}
        yield remote
        if remote._playwright is not None:
            await remote._playwright.stop()
        await chromium.close()


async def go(remote, ctx, path):
    return await remote.call["browser_open"]({"url": SITE + path}, ctx)


async def test_a_window_opened_blank_then_sent_to_its_address_is_followed(archive, ctx):
    await go(archive, ctx, "/search")

    result = await archive.call["browser_click"]({"text": "Open"}, ctx)
    assert "Record" in result.data["text"] and "new window" in result.data["window"]
    assert result.image.startswith(b"\xff\xd8\xff")

    snap = await click(archive, ctx, element=ids(result.data)["Open"])
    assert snap["url"] == f"{SITE}/viewer"
    assert "Zoomed" in (await click(archive, ctx, element=ids(snap)["Zoom"]))["text"]


async def test_a_window_left_open_then_taken_over_may_close_itself(archive, ctx):
    # Chrome lets a script close a window a script opened. An earlier request left the
    # record in one, the next takes it over, and its link closes it: the click failed with
    # TargetClosedError.
    await go(archive, ctx, "/search")
    await click(archive, ctx, element="", text="Open")
    later = ToolContext(Conversation("later"))
    assert "Record" in (await go(archive, later, "/search"))["text"]

    snap = await click(archive, later, element="", text="Open")
    assert "Viewer" in snap["text"]

    snap = await click(archive, later, element="", text="Leave")
    assert "Search" in snap["text"] and "closed by itself" in snap["window"]


async def test_a_window_that_closes_itself_leaves_the_page_it_came_from(archive, ctx):
    await go(archive, ctx, "/brief")
    snap = await click(archive, ctx, element="", text="Open")
    assert "Brief" in snap["text"] and "closed by itself" in snap["window"]


@pytest.mark.parametrize("path", ["/inside", "/away"])
async def test_a_window_s_address_is_checked_like_any_other(archive, ctx, path):
    await go(archive, ctx, path)
    snap = await click(archive, ctx, element="", text="Open")

    assert snap["url"].startswith(SITE + path) and "shows no page" in snap["window"]
    for page in await archive.open_pages():
        assert "Reached" not in await page.content()
    assert ctx.page_hosts == {"archive.example"}
