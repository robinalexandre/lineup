"""The sites a watch's runs reached, even those that gave nothing (docs/watches.md, "Sites
visited")."""

# ruff: noqa: F811

from __future__ import annotations

import json
from datetime import timedelta

from lineup_agent.watch_sites import SiteResult, Visit
from lineup_agent.watches import (
    MAX_VISITED_HOSTS,
    MAX_VISITS_PER_HOST,
    VISIT_KEEP_DAYS,
    detail_json,
    record_visits,
)
from tests.test_watches import (  # noqa: F401  (fixtures)
    BASE,
    DATADOME,
    LISTING,
    NOW,
    PLAIN,
    Web,
    clock,
    hub,
    make,
    watch_of,
)


def _by_host(detail):
    return {s["host"]: s for s in detail["visited"]}


async def test_a_run_records_every_site_it_reached_and_what_each_gave(make):
    web = Web(
        {
            "https://velo.example.com/search?q=gravel": LISTING,
            "https://shop.example.com/s": (403, DATADOME),
            "https://flights.example.com/x": PLAIN,
        },
        {
            "site:pap.fr": [],
            "gravel": [
                "https://velo.example.com/search?q=gravel",
                "https://shop.example.com/s",
                "https://flights.example.com/x",
                "https://velo.example.com/gone",
                "https://late.example.org/p/1",
            ],
        },
    )
    store, runner = make(web)
    watch = watch_of(store, sites=["any", "leboncoin", "pap.fr"])
    await runner.run(watch)
    sites = _by_host(detail_json(watch))
    [velo] = sites["velo.example.com"]["visits"]
    # Two pages of one host in a run: one visit, the listings counted, read winning.
    assert (velo["how"], velo["outcome"], velo["count"], velo["source"]) == (
        "search", "read", 2, "any",
    )  # fmt: skip
    assert sites["shop.example.com"]["visits"][0]["outcome"] == "blocked"
    assert sites["flights.example.com"]["visits"][0]["outcome"] == "read"
    assert sites["flights.example.com"]["visits"][0]["count"] == 0
    # Found past the pages a search may lead to: skipped for the cost cap.
    assert sites["late.example.org"]["visits"][0]["outcome"] == "budget"
    # leboncoin refuses servers and no computer is set up: said of the site.
    lbc = sites["leboncoin.fr"]
    assert lbc["label"] == "leboncoin" and lbc["named"]
    assert (lbc["visits"][0]["how"], lbc["visits"][0]["outcome"]) == ("computer", "needs_computer")
    # A named site its search found nothing on: reached, zero listings.
    pap = sites["pap.fr"]["visits"][0]
    assert (pap["how"], pap["outcome"], pap["count"]) == ("search", "read", 0)
    assert not sites["velo.example.com"]["named"]
    # Hosts only: no address or search words anywhere.
    text = json.dumps(detail_json(watch)["visited"])
    assert "https://" not in text and "q=gravel" not in text and "/search" not in text


def test_a_site_the_watch_names_shows_before_any_run(make):
    store, _ = make()
    watch = watch_of(store, sites=["leboncoin", "pap.fr", "https://shop.example.com/p?ref=x"])
    visited = detail_json(watch)["visited"]
    assert [(s["host"], s["label"], s["visits"]) for s in visited] == [
        ("leboncoin.fr", "leboncoin", []),
        ("pap.fr", "pap.fr", []),
        ("shop.example.com", "shop.example.com", []),
    ]


def test_visits_are_bounded_by_count_age_and_hosts(make):
    store, _ = make()
    watch = watch_of(store, sites=["any"])
    for day in range(MAX_VISITS_PER_HOST + 3):
        at = NOW + timedelta(days=day)
        record_visits(watch, {"any": SiteResult(visits=[Visit("a.example.com", "search",
                                                              "read", day)])}, at)  # fmt: skip
    kept = watch["visited"]["a.example.com"]
    assert len(kept) == MAX_VISITS_PER_HOST and kept[0]["count"] == MAX_VISITS_PER_HOST + 2
    later = NOW + timedelta(days=MAX_VISITS_PER_HOST + 3 + VISIT_KEEP_DAYS)
    many = [Visit(f"h{i}.example.com", "search", "read", 0) for i in range(MAX_VISITED_HOSTS + 5)]
    record_visits(watch, {"any": SiteResult(visits=many)}, later)
    assert "a.example.com" not in watch["visited"]
    assert len(watch["visited"]) == MAX_VISITED_HOSTS


def test_a_source_s_address_is_kept_as_its_host(make):
    store, _ = make()
    feed = "https://annonces.example.com/s.rss?q=velo&zip=75011"
    watch = watch_of(store, sites=[feed])
    record_visits(watch, {feed: SiteResult(visits=[Visit("annonces.example.com", "feed",
                                                         "failed")])}, NOW)  # fmt: skip
    [site] = detail_json(watch)["visited"]
    assert site["visits"][0]["source"] == "annonces.example.com" and site["named"]


def test_the_hub_lists_the_feature_and_serves_the_sites_visited(hub):
    assert "watches_visited" in hub.get(f"{BASE}/about").json()["features"]
    made = hub.post(f"{BASE}/watches", json={"query": "bike", "sites": ["leboncoin"]}).json()
    detail = hub.get(f"{BASE}/watches/{made['watch']['id']}").json()["watch"]
    assert detail["visited"] == [
        {"host": "leboncoin.fr", "label": "leboncoin", "named": True, "visits": []}
    ]
