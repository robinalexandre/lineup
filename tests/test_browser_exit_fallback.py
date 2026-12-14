"""A site blocked through the exit it takes tries the user's other exits (browser_exits.py,
ExitFallback), against fake exits and a fake site that blocks some of them."""

from urllib.parse import urlsplit

import pytest

from lineup_agent import main
from lineup_agent.browser_exits import ExitFallback, Exits, ExitsStore, seed
from lineup_agent.conversations import Conversation
from lineup_agent.tools.base import ToolContext
from lineup_agent.tools.browser import EXIT_ACTION
from tests.test_browser import (  # noqa: F401 - fixtures
    BLOCK_PAGE,
    FakeHome,
    FakeVpn,
    browser,
    public_dns,
    tools,
)

SHOP = "https://www.shop.example/"
DAY = ["2026-12-14"]


@pytest.fixture
def exits(browser, tmp_path):  # noqa: F811 - the fixture imported above
    """Direct, a VPN in Spain and the home connection, in that order, and a shop that
    blocks the ways out named in ``browser.fake.blocked_through``."""
    browser.vpn = FakeVpn()
    browser.vpn_country = "Spain"
    browser.home = FakeHome()
    store = ExitsStore(
        tmp_path / "exits.json",
        None,
        seed(vpn=True, home=True, vpn_sites=[], home_sites=[], vpn_country="Spain", home_node=""),
    )
    held = Exits(store, {"vpn", "home"}, None, browser)
    held.apply()
    DAY[0] = "2026-12-14"
    browser.exit_fallback = ExitFallback(
        store, tmp_path / "tries.json", settle=0, today=lambda: DAY[0]
    )
    page = browser.fake
    page.blocked_through, page.ways = set(), []
    loaded = page.goto

    async def goto(url, **kwargs):
        host = urlsplit(url).hostname or ""
        way = "home" if browser.via_home(host) else "vpn" if browser.via_vpn(host) else "direct"
        page.ways.append(way)
        page.text = BLOCK_PAGE if way in page.blocked_through else "Hello Sam"
        return await loaded(url, **kwargs)

    page.goto = goto
    browser.store = store
    return browser


async def open_shop(remote, ctx):
    return await tools(remote)["browser_open"].handler({"url": SHOP, "reload": True}, ctx)


def moved(ctx):
    return [a for a in ctx.actions if a.get("type") == EXIT_ACTION]


async def test_a_blocked_site_tries_the_other_exits_in_order_and_keeps_the_first_that_works(
    exits, ctx
):
    exits.fake.blocked_through = {"direct", "vpn"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "vpn", "home"]
    assert "blocked" not in snap and "exit_changed" in snap
    assert snap["seen_from"] == "the user's home connection (Springfield, US)"
    assert exits.store.get()["rules"] == [
        {"domain": "shop.example", "exit": "home", "by": "assistant"}
    ]
    assert exits.home_sites == ["shop.example"] and exits.vpn_sites == []
    assert moved(ctx) == [{"type": EXIT_ACTION, "site": "shop.example", "exit": "home"}]

    # The next visit goes straight through home, and nothing more is told.
    later = ToolContext(conversation=Conversation(id="later", turn=2))
    await open_shop(exits, later)
    assert exits.fake.ways[3:] == ["home"] and moved(later) == []


async def test_the_fallback_stops_at_the_first_exit_that_gets_the_page(exits, ctx):
    exits.fake.blocked_through = {"direct"}

    await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "vpn"]
    assert exits.vpn.connected == ["Spain"]
    assert exits.store.get()["rules"] == [
        {"domain": "shop.example", "exit": "vpn", "by": "assistant"}
    ]


async def test_a_site_the_user_put_on_a_list_never_moves(exits, ctx):
    exits.store.save({**exits.store.get(), "rules": [{"domain": "shop.example", "exit": "vpn"}]})
    exits.fake.blocked_through = {"vpn"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["vpn"] and "blocked" in snap and "exit_fallback" not in snap
    assert exits.store.get()["rules"] == [{"domain": "shop.example", "exit": "vpn"}]
    assert moved(ctx) == []


async def test_a_site_blocked_everywhere_goes_back_and_says_what_was_tried_once_a_day(
    exits, ctx, tmp_path
):
    exits.fake.blocked_through = {"direct", "vpn", "home"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "vpn", "home"]
    assert "every exit tried" in snap["exit_fallback"] and "the VPN" in snap["exit_fallback"]
    assert "blocked" in snap and moved(ctx) == []
    # Back the way it went: no rule left behind.
    assert exits.store.get()["rules"] == [] and exits.home_sites == []
    assert (tmp_path / "tries.json").stat().st_mode & 0o777 == 0o600

    # Asked again the same day: no loop, one visit and a plain answer.
    again = await open_shop(exits, ToolContext(conversation=Conversation(id="b", turn=2)))
    assert exits.fake.ways[3:] == ["direct"]
    assert "already tried for this site today" in again["exit_fallback"]

    # The next day, each exit gets its one try again.
    DAY[0] = "2026-12-15"
    exits.fake.blocked_through = {"direct", "vpn"}
    await open_shop(exits, ToolContext(conversation=Conversation(id="c", turn=3)))
    assert exits.fake.ways[4:] == ["direct", "vpn", "home"]


async def test_an_exit_that_does_not_answer_counts_as_tried(exits, ctx):
    exits.home.up = False
    exits.fake.blocked_through = {"direct", "vpn"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "vpn"]
    assert "every exit tried" in snap["exit_fallback"]
    assert exits.store.get()["rules"] == []


async def test_the_switch_off_leaves_a_blocked_site_as_it_is(exits, ctx):
    exits.exit_fallback.enabled = False
    exits.fake.blocked_through = {"direct"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct"] and "blocked" in snap and "exit_fallback" not in snap
    assert exits.store.get()["rules"] == []


async def test_an_exit_this_server_lacks_is_never_tried(exits, ctx, tmp_path):
    store = ExitsStore(tmp_path / "other.json", None, exits.store._seeded, {"home"})
    Exits(store, {"home"}, None, exits).apply()
    exits.exit_fallback = ExitFallback(store, tmp_path / "t.json", settle=0)
    exits.fake.blocked_through = {"direct"}

    await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "home"]


async def test_a_site_the_user_is_logged_into_never_goes_through_the_vpn_by_itself(exits, ctx):
    exits.sites = ["www.shop.example"]
    exits.fake.blocked_through = {"direct"}

    await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "home"] and exits.vpn.connected == []


async def test_a_site_only_a_page_put_forward_never_moves(exits, ctx):
    # Another site's page was read: the shop is its link, not the user's request.
    ctx.read_page("news.example")
    ctx.offer_urls([SHOP])
    exits.fake.blocked_through = {"direct"}

    snap = await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct"] and "blocked" in snap
    assert exits.store.get()["rules"] == []


async def test_a_site_the_user_named_still_moves_after_a_web_search(exits, ctx):
    ctx.name_hosts("find me a bike on shop.example")
    ctx.web_read = True
    exits.fake.blocked_through = {"direct"}

    await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "vpn"]


@pytest.mark.parametrize(
    ("url", "domain"),
    [
        ("https://shop.example.co.uk/", "shop.example.co.uk"),
        ("https://www.shop.example.co.uk/", "shop.example.co.uk"),
        ("https://foo.github.io/", "foo.github.io"),
        ("https://www.github.io/", "www.github.io"),
    ],
)
async def test_the_rule_is_for_the_blocked_host_never_a_shared_suffix(exits, ctx, url, domain):
    exits.fake.blocked_through = {"direct"}

    await tools(exits)["browser_open"].handler({"url": url, "reload": True}, ctx)

    assert exits.store.get()["rules"] == [{"domain": domain, "exit": "vpn", "by": "assistant"}]
    assert exits.vpn_sites == [domain]


async def test_a_logged_in_site_the_rule_would_cover_keeps_the_vpn_away(exits, ctx):
    # The rule for www.shop.example is written for shop.example, which covers the account.
    exits.sites = ["account.shop.example"]
    exits.fake.blocked_through = {"direct"}

    await open_shop(exits, ctx)

    assert exits.fake.ways == ["direct", "home"] and exits.vpn.connected == []
    assert exits.store.get()["rules"] == [
        {"domain": "shop.example", "exit": "home", "by": "assistant"}
    ]


def test_the_move_is_told_once_under_the_reply_in_the_users_language():
    action = {"type": EXIT_ACTION, "site": "shop.example", "exit": "home"}
    conv = Conversation(id="t", turn=1)
    english = main.with_waiting("Here it is.", [action], conv)
    assert "shop.example" in english and "your home connection" in english
    french = main.with_waiting("Le voilà.", [action], conv, "fr")
    assert "ta connexion de chez toi" in french and "Sorties du navigateur" in french
