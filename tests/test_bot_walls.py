"""The common bot protections told apart from a site's own refusal (bot_walls.py), and a page
the plain reader is turned away from handed over to the remote browser and its exits, against
recorded answers, fake exits and a fake site."""

import httpx
import pytest
import respx

from lineup_agent.bot_walls import AKAMAI, CLOUDFLARE, DATADOME, PERIMETERX, detect
from lineup_agent.conversations import Conversation
from lineup_agent.tools import ToolError, WebPages, build_web_page_tools, web_pages
from lineup_agent.tools.base import ToolContext
from lineup_agent.tools.browser import EXIT_ACTION
from tests import test_browser_exit_fallback as fallback
from tests.test_browser import (  # noqa: F401 - fixtures
    BLOCK_PAGE,
    FakeResponse,
    browser,
    public_dns,
    tools,
)
from tests.test_browser_exit_fallback import SHOP, moved

exits = fallback.exits  # the fixture: direct, a VPN and home, and a shop that blocks some

# Recorded answers, the sites' names made up.
DATADOME_CAPTCHA = (
    403,
    {
        "content-type": "text/html;charset=utf-8",
        "x-datadome": "protected",
        "x-dd-b": "1",
        "set-cookie": "datadome=AbC123~; Max-Age=31536000; Domain=.shop.example; Path=/",
    },
    '<html><head><title>shop.example</title></head><body style="margin:0">'
    "<script>var dd={'rt':'c','cid':'AHrlqAAA','hsh':'2211F5','t':'bv','s':40536,"
    "'host':'geo.captcha-delivery.com'}</script>"
    '<script src="https://ct.captcha-delivery.com/c.js"></script>'
    '<iframe src="https://geo.captcha-delivery.com/captcha/?initialCid=AHrlqAAA&cid=x" '
    'title="DataDome CAPTCHA" width="100%" height="100%"></iframe></body></html>',
)
DATADOME_DEVICE_CHECK = (
    403,
    {"content-type": "text/html", "x-datadome": "protected"},
    '<html><body><iframe src="https://geo.captcha-delivery.com/interstitial/?initialCid=x">'
    "</iframe></body></html>",
)
DATADOME_HEADERS_ONLY = (403, {"x-dd-b": "2", "content-type": "application/json"}, '{"url":""}')
CLOUDFLARE_CHALLENGE = (
    403,
    {"content-type": "text/html", "server": "cloudflare", "cf-mitigated": "challenge"},
    "<!DOCTYPE html><html><head><title>Just a moment...</title></head><body>"
    "<noscript>Enable JavaScript and cookies to continue</noscript><script>"
    "window._cf_chl_opt={cvId: '3',cZone: 'shop.example',cType: 'managed'};</script>"
    '<script src="/cdn-cgi/challenge-platform/h/g/orchestrate/chl_page/v1"></script>'
    "</body></html>",
)
CLOUDFLARE_BLOCK = (
    403,
    {"content-type": "text/html", "server": "cloudflare"},
    "<html><head><title>Attention Required! | Cloudflare</title></head><body>"
    '<div id="cf-error-details"><h1>Sorry, you have been blocked</h1>'
    "<p>Cloudflare Ray ID: 8f2c</p></div></body></html>",
)
PERIMETERX_CHALLENGE = (
    403,
    {"content-type": "text/html", "set-cookie": "_pxhd=abc:def; path=/"},
    "<html><head><title>Access to this page has been denied</title>"
    "<script>window._pxAppId='PXabc123';window._pxJsClientSrc='/abc123/init.js';</script>"
    '<script src="https://captcha.px-cdn.net/PXabc123/captcha.js?a=c"></script></head>'
    "<body><p>Press &amp; Hold to confirm you are a human (and not a bot).</p>"
    '<div id="px-captcha"></div></body></html>',
)
AKAMAI_DENIED = (
    403,
    {"content-type": "text/html", "server": "AkamaiGHost"},
    "<HTML><HEAD><TITLE>Access Denied</TITLE></HEAD><BODY><H1>Access Denied</H1>"
    "You don't have permission to access this server.<P>Reference #18.6f2c1702.1734.9a"
    "<P>https://errors.edgesuite.net/18.6f2c1702.1734.9a</BODY></HTML>",
)
PLAIN_403 = (
    403,
    {"content-type": "text/html", "server": "nginx"},
    "<html><head><title>403 Forbidden</title></head><body><center><h1>403 Forbidden</h1>"
    "</center><hr><center>nginx</center></body></html>",
)
# Ordinary pages that load a protection's scripts, or a Turnstile frame in a form.
SHOP_WITH_TAGS = (
    200,
    {"content-type": "text/html", "set-cookie": "datadome=AbC; Path=/", "server": "cloudflare"},
    '<html><head><script src="https://js.datadome.co/tags.js"></script>'
    "<script>window._pxAppId='PXabc123';</script></head><body>Bikes"
    '<iframe src="https://challenges.cloudflare.com/cdn-cgi/challenge-platform/turnstile">'
    "</iframe></body></html>",
)


@pytest.mark.parametrize(
    ("answer", "name"),
    [
        (DATADOME_CAPTCHA, DATADOME),
        (DATADOME_HEADERS_ONLY, DATADOME),
        (CLOUDFLARE_CHALLENGE, CLOUDFLARE),
        (CLOUDFLARE_BLOCK, CLOUDFLARE),
        (PERIMETERX_CHALLENGE, PERIMETERX),
        (AKAMAI_DENIED, AKAMAI),
        (PLAIN_403, None),
        (SHOP_WITH_TAGS, None),
    ],
)
def test_each_wall_is_told_by_its_answer_and_a_plain_refusal_is_none(answer, name):
    wall = detect(*answer)
    assert (wall.name if wall else None) == name


def test_datadome_block_burns_the_exit_and_its_device_check_does_not():
    assert detect(*DATADOME_CAPTCHA).burns_exit
    assert detect(*DATADOME_HEADERS_ONLY).burns_exit
    check = detect(*DATADOME_DEVICE_CHECK)
    assert check.name == DATADOME and check.passes and not check.burns_exit
    assert not detect(*CLOUDFLARE_CHALLENGE).burns_exit
    # Its cookie on a refusal, nothing else to see.
    assert detect(429, {"Set-Cookie": "datadome=x; Path=/"}).name == DATADOME
    assert detect(200, {"set-cookie": "datadome=x; Path=/"}) is None


# --- The reader hands a walled page over to the remote browser ---------------------------


@pytest.fixture
def site(monkeypatch):
    monkeypatch.setattr(web_pages, "peer_address", lambda _resp: "93.184.215.14")
    with respx.mock(assert_all_called=False) as mock:
        yield mock


def answer(site, recorded):
    status, headers, body = recorded
    site.get(SHOP).mock(return_value=httpx.Response(status, headers=headers, text=body))


def reader(remote):
    if remote is not None:
        tools(remote)  # builds the browser's tools, which hand it read_blocked
    (open_page,) = build_web_page_tools(WebPages([], browser=lambda: remote))
    return open_page


async def test_a_datadome_block_skips_the_burnt_direct_exit_and_keeps_the_next(
    exits, site, ctx, tmp_path
):
    answer(site, DATADOME_CAPTCHA)
    exits.fake.blocked_through = {"direct"}

    page = await reader(exits).handler({"url": SHOP}, ctx)

    # The server's own address was refused: the browser never tries it again.
    assert exits.fake.ways == ["vpn"]
    assert "DataDome" in page["handed_over"] and "exit_changed" in page
    assert page["text"] == "Hello Sam"
    assert exits.store.get()["rules"] == [
        {"domain": "shop.example", "exit": "vpn", "by": "assistant"}
    ]
    assert moved(ctx) == [{"type": EXIT_ACTION, "site": "shop.example", "exit": "vpn"}]
    # Both count as tried today: the reader's direct try and the VPN's.
    assert '"direct"' in (tmp_path / "tries.json").read_text()


async def test_another_wall_hands_over_through_the_sites_own_exit_first(exits, site, ctx):
    # A real browser may pass Cloudflare's challenge where the reader can't.
    answer(site, CLOUDFLARE_CHALLENGE)
    exits.fake.blocked_through = {"direct"}

    page = await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == ["direct", "vpn"] and "Cloudflare" in page["handed_over"]


async def test_a_datadome_device_check_is_not_a_burnt_exit(exits, site, ctx):
    answer(site, DATADOME_DEVICE_CHECK)

    page = await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == ["direct"] and page["text"] == "Hello Sam"
    assert exits.store.get()["rules"] == []


async def test_a_datadome_block_in_the_browser_goes_to_the_next_exit_at_once(exits, ctx):
    page, loaded = exits.fake, exits.fake.goto
    snapshots = []
    snapshot = exits.snapshot

    async def goto(url, **kwargs):
        response = await loaded(url, **kwargs)
        way = page.ways[-1]
        # The VPN's address is known to DataDome: a 403 that names it, a page "Hello Sam"
        # that only a wait would have read.
        if way == "vpn":
            status, headers, body = DATADOME_CAPTCHA
            refused = FakeResponse()
            refused.status, refused.headers = status, headers

            async def text():
                return body

            refused.text = text
            return refused
        return response

    async def counted(tab):
        snapshots.append(page.ways[-1])
        return await snapshot(tab)

    page.goto = goto
    exits.snapshot = counted
    page.blocked_through = {"direct"}

    snap = await tools(exits)["browser_open"].handler({"url": SHOP, "reload": True}, ctx)

    assert page.ways == ["direct", "vpn", "home"] and "exit_changed" in snap
    assert "vpn" not in snapshots
    assert exits.store.get()["rules"] == [
        {"domain": "shop.example", "exit": "home", "by": "assistant"}
    ]


async def test_a_site_burnt_everywhere_is_tried_once_a_day(exits, site, ctx):
    answer(site, DATADOME_CAPTCHA)
    exits.fake.blocked_through = {"direct", "vpn", "home"}

    page = await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == ["vpn", "home"]
    assert "every exit tried" in page["exit_fallback"] and "blocked" in page
    assert exits.store.get()["rules"] == []

    again = ToolContext(conversation=Conversation(id="b", turn=2))
    page = await reader(exits).handler({"url": SHOP}, again)

    # No exit visited again that day, the reader's own try aside.
    assert exits.fake.ways == ["vpn", "home"]
    assert "already tried for this site today" in page["exit_fallback"]


async def test_the_switch_off_hands_nothing_over_and_names_the_browser(exits, site, ctx):
    answer(site, DATADOME_CAPTCHA)
    exits.exit_fallback.enabled = False

    with pytest.raises(ToolError, match="DataDome.*browser_open"):
        await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == [] and not ctx.tainted


async def test_without_the_remote_browser_the_reader_says_it_is_the_way_through(site, ctx):
    answer(site, PERIMETERX_CHALLENGE)

    with pytest.raises(ToolError, match="PerimeterX.*remote browser.*isn't set up"):
        await reader(None).handler({"url": SHOP}, ctx)

    # The challenge's words never reached the model.
    assert not ctx.tainted


async def test_a_page_only_a_link_put_forward_is_never_handed_over(exits, site, ctx):
    ctx.read_page("news.example")
    ctx.offer_urls([SHOP])
    answer(site, DATADOME_CAPTCHA)

    with pytest.raises(ToolError, match="DataDome"):
        await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == [] and exits.store.get()["rules"] == []


async def test_a_plain_403_stays_the_sites_own_answer(exits, site, ctx):
    answer(site, PLAIN_403)

    with pytest.raises(ToolError, match="HTTP 403"):
        await reader(exits).handler({"url": SHOP}, ctx)

    assert exits.fake.ways == []


async def test_a_challenge_served_as_a_page_is_not_read_as_one(exits, site, ctx):
    status, headers, body = CLOUDFLARE_CHALLENGE
    site.get(SHOP).mock(return_value=httpx.Response(200, headers=headers, text=body))

    page = await reader(exits).handler({"url": SHOP}, ctx)

    assert "Just a moment" not in str(page) and page["text"] == "Hello Sam"
