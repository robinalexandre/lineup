"""A listing of a watch hidden for good (docs/watches.md, "Hiding a listing")."""

# ruff: noqa: F811

from __future__ import annotations

from datetime import timedelta

import pytest

from lineup_agent.tools import ToolError, ToolRegistry
from lineup_agent.watch_sites import SiteResult
from lineup_agent.watches import (
    GONE_KEEP_DAYS,
    build_watch_tools,
    detail_json,
    merge,
    summary_json,
)
from tests.test_watches import (  # noqa: F401  (fixtures)
    BASE,
    NOW,
    clock,
    due_run,
    found,
    hub,
    make,
    scripted,
    watch_of,
)

BIKE_M = "https://a.example.com/1"
BIKE_L = "https://a.example.com/2"


def _offer(watch, url):
    return next(o for o in watch["offers"] if o["url"] == url)


def test_a_hidden_listing_is_left_out_of_counts_best_price_and_groups(make):
    store, _ = make()
    watch = watch_of(store)
    merge(
        watch,
        {"any": SiteResult([found("Canyon Grizl M", BIKE_M, 1200),
                            found("Canyon Grizl M", BIKE_L, 1250)])},
        NOW,
    )  # fmt: skip
    assert summary_json(watch)["best"]["price"] == 1200
    store.hide(watch, _offer(watch, BIKE_M))
    summary = summary_json(watch)
    # The same thing elsewhere stays: hiding is per listing.
    assert summary["best"]["price"] == 1250 and summary["offer_count"] == 1
    assert summary["hidden_count"] == 1
    detail = detail_json(watch)
    [group] = detail["groups"]
    assert [o["url"] for o in group["offers"]] == [BIKE_L]
    assert [o["url"] for o in detail["hidden"]] == [BIKE_M]
    assert detail["hidden"][0]["hidden_at"]
    # Found again by a later run, at a lower price: still hidden.
    merge(watch, {"any": SiteResult([found("Canyon Grizl M", BIKE_M + "?utm_source=x", 990)])},
          NOW + timedelta(days=1))  # fmt: skip
    assert summary_json(watch)["best"]["price"] == 1250
    store.hide(watch, _offer(watch, BIKE_M), False)
    assert summary_json(watch)["best"]["price"] == 990 and detail_json(watch)["hidden"] == []


def test_hidden_keys_are_pruned_with_their_offers(make):
    store, _ = make()
    watch = watch_of(store, sites=["https://annonces.example.com/s.rss"])
    feed = "https://annonces.example.com/s.rss"
    merge(watch, {feed: SiteResult([found("A", BIKE_M, 10)])}, NOW)
    store.hide(watch, watch["offers"][0])
    merge(watch, {feed: SiteResult([])}, NOW + timedelta(days=1))
    assert watch["hidden"]  # gone, but kept as long as the offer is
    merge(watch, {feed: SiteResult([])}, NOW + timedelta(days=GONE_KEEP_DAYS + 2))
    assert watch["offers"] == [] and watch["hidden"] == {}


def test_the_store_keeps_hidden_listings_across_a_restart(make, tmp_path):
    store, _ = make()
    watch = watch_of(store)
    merge(watch, {"any": SiteResult([found("Bike", BIKE_M, 10)])}, NOW)
    store.hide(watch, watch["offers"][0])
    again, _ = make()
    assert summary_json(again.get(watch["id"]))["hidden_count"] == 1


async def test_a_hidden_listing_never_alerts_again(scripted, clock):
    store, runner, source, sent, send = scripted
    watch = watch_of(
        store,
        sites=["https://shop.example.com/p"],
        alerts={"new": True, "drop_percent": 5, "below": 1000, "back_in_stock": True},
    )
    source.offers = [found("Bike M", BIKE_M, 1450, available=False)]
    await runner.check(send)
    sent.clear()
    store.hide(watch, watch["offers"][0])
    # Down 40%, back in stock and under the threshold: nothing said of a hidden listing.
    source.offers = [found("Bike M", BIKE_M, 870, available=True)]
    await due_run(runner, clock, send)
    assert sent == []
    assert watch["best_history"][-1][1] == 1450  # no point for the hidden one's price
    # Another listing of the same thing (its group) is news.
    source.offers.append(found("Bike M", BIKE_L, 900))
    await due_run(runner, clock, send)
    assert _offer(watch, BIKE_L)["group"] == _offer(watch, BIKE_M)["group"]
    [message] = sent
    assert "New: Bike M, 900 €" in message and BIKE_L in message


async def test_the_chat_hides_a_listing_and_waits_after_a_read(make, ctx):
    store, runner = make()
    watch = watch_of(store)
    merge(watch, {"any": SiteResult([found("Bike", BIKE_M, 10)])}, NOW)
    offer_id = watch["offers"][0]["id"]
    registry = ToolRegistry(build_watch_tools(store, runner, language="en"))
    done = await registry.run("hide_watch_offer", {"watch": "gravel bike", "offer": offer_id}, ctx)
    assert done["hidden"] == offer_id and done["now"]["offer_count"] == 0
    ctx.web_read = True
    back = await registry.run(
        "hide_watch_offer", {"watch": watch["id"], "offer": offer_id, "hide": False}, ctx
    )
    assert back["status"] == "waiting_for_the_user" and watch["hidden"]
    [proposal] = ctx.conversation.proposals
    assert proposal.summary == "Show «Bike» again in the watch «gravel bike»"
    with pytest.raises(ToolError, match="No offer"):
        await registry.run("hide_watch_offer", {"watch": watch["id"], "offer": "o_nope"}, ctx)


def test_the_hub_hides_and_shows_a_listing(hub):
    about = hub.get(f"{BASE}/about").json()
    assert "watches_hide" in about["features"]
    made = hub.post(f"{BASE}/watches", json={"query": "bike"}).json()["watch"]
    runner = hub.app.state.watches
    watch = runner.store.get(made["id"])
    merge(watch, {"any": SiteResult([found("Bike", BIKE_M, 10)])}, NOW)
    offer_id = watch["offers"][0]["id"]
    path = f"{BASE}/watches/{made['id']}/hidden/{offer_id}"
    hidden = hub.put(path).json()["watch"]
    assert hidden["groups"] == [] and hidden["hidden"][0]["id"] == offer_id
    assert hidden["hidden_count"] == 1 and hub.put(path).status_code == 200
    shown = hub.delete(path).json()["watch"]
    assert shown["hidden"] == [] and shown["offer_count"] == 1
    assert hub.put(f"{BASE}/watches/{made['id']}/hidden/o_0000000000").status_code == 404
    assert hub.put(f"{BASE}/watches/w_00000000/hidden/{offer_id}").status_code == 404
