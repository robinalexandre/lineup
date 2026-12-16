"""A watch's place (docs/watches.md, "The place"): a point picked on a map or one of the
user's places, kept, sent to the searches as a town, offers too far left out, offers with
no place kept and marked, and a site's list of ads never taken for an offer. No network."""

import httpx
import pytest
import respx

from lineup_agent.watch_sites import (
    Budget,
    Found,
    Geocoder,
    Reader,
    SiteResult,
    WatchQuery,
    is_listing,
    structured_offers,
    written_place,
)
from lineup_agent.watches import (
    Sources,
    WatchRunner,
    WatchStore,
    build_watch_tools,
    detail_json,
    merge,
    query_of,
    resolve_place,
    spec_from,
    spec_of,
    summary_json,
)
from tests.conftest import FakeLLM
from tests.test_watches import NOW, Clock, Web, offers_json, page

# The Eiffel Tower as home, the Louvre's area 3.5 km away, Lyon far.
HOME = (48.8584, 2.2945)
NEAR = (48.8606, 2.3376)
LYON = (45.7640, 4.8357)
PLACES = [
    {"id": "home", "name": "Home", "latitude": HOME[0], "longitude": HOME[1], "home": True},
    {"id": "office", "name": "Office", "latitude": NEAR[0], "longitude": NEAR[1],
     "home": False},
]  # fmt: skip

BOX = {
    "name": "Box",
    "query": "Box pour voiture à louer",
    "criteria": {"max_price": 120, "place": "À côté de mon domicile", "radius_km": 1},
}
PARUVENDU = "https://www.paruvendu.fr/immobilier/recherche/location/parking-garage/"


@pytest.fixture
def make(tmp_path):
    def build(web=None, llm=None, **kwargs):
        web = web or Web()
        reader = Reader(fetch=web.fetch, llm=llm, model="m", search=web.search)
        store = WatchStore(tmp_path / "watches.json", "Europe/Paris", clock=Clock())
        store.places = lambda: PLACES
        return store, WatchRunner(store, Sources(reader), language="en", **kwargs)

    return build


def offer_at(title, url, price, point=None, place=""):
    lat, lon = point or (None, None)
    return Found("a.example.com", title, url, price, "EUR", place=place, latitude=lat,
                 longitude=lon)  # fmt: skip


def test_a_place_picked_on_the_map_is_kept_and_an_older_app_s_edit_keeps_it():
    picked = {"place": "Bastille", "latitude": 48.853, "longitude": 2.369, "radius_km": 5,
              "area": "75011 Paris"}  # fmt: skip
    spec = spec_from({"query": "sofa", "criteria": picked})
    assert {k: spec.criteria[k] for k in picked} == picked and spec.criteria["place_id"] == ""
    # An older app sends the place as words, as it showed it: the point stays.
    older = spec_from({"criteria": {"place": "Bastille", "radius_km": 10}}, spec)
    assert (older.criteria["latitude"], older.criteria["area"]) == (48.853, "75011 Paris")
    assert older.criteria["radius_km"] == 10
    # Another place typed as words: the old point goes.
    moved = spec_from({"criteria": {"place": "Lyon", "radius_km": 10}}, spec)
    assert moved.criteria["latitude"] is None and moved.criteria["area"] == ""
    with pytest.raises(ValueError, match="go together"):
        spec_from({"query": "sofa", "criteria": {"latitude": 48.85}})
    with pytest.raises(ValueError, match="latitude"):
        spec_from({"query": "sofa", "criteria": {"latitude": 95, "longitude": 2}})


def test_a_place_in_words_names_one_of_the_user_s_places():
    assert resolve_place("À côté de mon domicile", PLACES)["id"] == "home"
    assert resolve_place("near home", PLACES)["id"] == "home"
    assert resolve_place("我家附近", PLACES)["id"] == "home"
    assert resolve_place("next to the office", PLACES)["id"] == "office"
    assert resolve_place("Lyon", PLACES) is None
    assert resolve_place("near home", [PLACES[1]]) is None
    # Chosen from the map's shortcuts: by its id.
    spec = spec_from(
        {"query": "sofa", "criteria": {"place": "Office", "place_id": "office", "radius_km": 2}},
        places=PLACES,
    )
    assert (spec.criteria["latitude"], spec.criteria["longitude"]) == NEAR


async def test_the_box_watch_finds_home_and_refuses_a_site_s_list_of_ads(make):
    """The real case: a watch "near home" got a category page of 3461 ads as its offer."""
    web = Web({PARUVENDU: "<html><body>Location parkings Garages 3461 annonces</body></html>"},
              {"Box pour voiture": [PARUVENDU]})  # fmt: skip
    llm = FakeLLM([offers_json({"title": "Location parkings Garages 3461 annonces",
                                "url": PARUVENDU, "price": 101, "place": ""})])  # fmt: skip
    store, runner = make(web, llm)
    watch = store.add(spec_from({**BOX, "sites": ["any"]}))
    # Saved before watches had a point: the place is words only, kept as they are.
    watch["criteria"] = dict(BOX["criteria"])
    located = await runner.place_of(watch)
    assert (located["latitude"], located["longitude"]) == HOME
    lines = await runner.run(watch)
    # "Near home" means nothing to a search engine; the page is a list, not an ad.
    assert web.searched == ["Box pour voiture à louer"]
    assert lines == [] and watch["offers"] == []
    assert summary_json(watch)["offer_count"] == 0 and summary_json(watch)["best"] is None
    assert watch["criteria"] == BOX["criteria"]
    # Edited in a newer app, the place keeps the home's point for good.
    store.update(watch, spec_from({"criteria": BOX["criteria"]}, spec_of(watch), PLACES))
    assert (watch["criteria"]["latitude"], watch["criteria"]["place_id"]) == (HOME[0], "home")


def test_a_list_of_ads_is_no_offer_but_one_ad_is():
    assert is_listing("Location parkings Garages 3461 annonces", "https://a.example.com/a/1")
    assert is_listing("Parkings – 1 200 résultats", "https://a.example.com/a/1")
    assert is_listing("Box à louer", PARUVENDU)
    assert is_listing("Box", "https://shop.example.com/catalog?search_text=box")
    assert not is_listing("Box fermé 12 m², 3 annonceurs", "https://a.example.com/ad/42")
    assert not is_listing("Lot de 12 verres", "https://shop.example.com/p/12-verres")


def test_an_offer_too_far_is_left_out_and_one_without_place_is_kept_and_marked(make):
    store, _ = make()
    watch = store.add(
        spec_from(
            {"query": "sofa", "criteria": {"place": "near home", "radius_km": 5}}, None, PLACES
        )  # fmt: skip
    )
    results = {"any": SiteResult([
        offer_at("Sofa near", "https://a.example.com/1", 100, NEAR),
        offer_at("Sofa in Lyon", "https://a.example.com/2", 90, LYON),
        offer_at("Sofa somewhere", "https://a.example.com/3", 80),
        offer_at("Sofas, 250 annonces", "https://a.example.com/4", 10),
    ])}  # fmt: skip
    merge(watch, results, NOW)
    by_title = {o["title"]: o for o in watch["offers"]}
    assert set(by_title) == {"Sofa near", "Sofa in Lyon", "Sofa somewhere"}
    assert by_title["Sofa near"]["match"] and by_title["Sofa near"]["distance_km"] == 3.2
    assert not by_title["Sofa in Lyon"]["match"]
    assert by_title["Sofa somewhere"]["match"] and by_title["Sofa somewhere"]["place_unknown"]
    shown = {o["title"]: o for g in detail_json(watch)["groups"] for o in g["offers"]}
    assert set(shown) == {"Sofa near", "Sofa somewhere"}
    assert shown["Sofa somewhere"]["place_unknown"] is True
    assert shown["Sofa near"]["place_unknown"] is False


async def test_offers_towns_and_a_town_typed_are_found_on_the_map(make):
    asked = []
    points = {"Lyon": LYON, "Versailles": (48.8049, 2.1204), "Paris": NEAR}

    async def locate(words):
        asked.append(words)
        return points.get(words)

    web = Web({"https://shop.example.com/p": "<html></html>"})
    store, runner = make(web, locate=locate)
    source = Source([
        offer_at("Desk A", "https://a.example.com/1", 50, place="Versailles"),
        offer_at("Desk B", "https://a.example.com/2", 60, place="Lyon"),
        offer_at("Desk C", "https://a.example.com/3", 70, place="Versailles"),
    ])  # fmt: skip
    runner.sources.adapter = lambda _source: source
    watch = store.add(spec_from({"query": "desk", "sites": ["https://shop.example.com/p"],
                                 "criteria": {"place": "Paris", "radius_km": 20}}))  # fmt: skip
    await runner.run(watch)
    # The town typed goes into the search as it is, and the offers' towns are asked once.
    assert source.asked[0].place == "Paris" and asked == ["Paris", "Versailles", "Lyon"]
    matching = sorted(o["title"] for o in watch["offers"] if o["match"])
    assert matching == ["Desk A", "Desk C"]


class CachedLocate:
    """A geocoder that remembers its answers, as Geocoder does."""

    def __init__(self):
        self.cache, self.requests = {}, []

    async def __call__(self, words):
        if words not in self.cache:
            self.requests.append(words)
            self.cache[words] = (48.80 + len(self.cache) / 1000, 2.30)
        return self.cache[words]


async def test_every_offer_s_town_is_found_in_one_run(make):
    """The real case: a bike watch on a site listing 30 ads, as many towns. Only the first
    10 towns were ever looked up, and the others stayed "place unknown"."""
    locate = CachedLocate()
    store, runner = make(locate=locate)
    towns = [f"Ville{n} 440{n:02d}" for n in range(30)]
    source = Source([
        offer_at(f"Vélo {n}", f"https://a.example.com/{n}", 100 + n, place=town)
        for n, town in enumerate(towns)
    ])  # fmt: skip
    runner.sources.adapter = lambda _source: source
    watch = store.add(spec_from({"query": "vélo", "sites": ["https://shop.example.com/p"],
                                 "criteria": {"place": "near home", "radius_km": 50}},
                                None, PLACES))  # fmt: skip
    await runner.run(watch)
    assert locate.requests == towns
    assert not [o["title"] for o in watch["offers"] if o["place_unknown"]]
    await runner.run(watch)
    assert len(locate.requests) == 30  # asked once each


async def test_a_kept_offer_with_a_town_and_no_point_is_found_later(make):
    """A listing a search found once (not found again) keeps its town: it is located too."""
    locate = CachedLocate()
    store, runner = make(locate=locate)
    watch = store.add(spec_from({"query": "vélo", "sites": ["https://shop.example.com/p"],
                                 "criteria": {"place": "near home", "radius_km": 50}},
                                None, PLACES))  # fmt: skip
    merge(watch, {"any": SiteResult([offer_at("Vélo", "https://a.example.com/1", 90,
                                              place="Rezé 44400")])}, NOW)  # fmt: skip
    assert watch["offers"][0]["place_unknown"]
    source = Source([])
    runner.sources.adapter = lambda _source: source
    await runner.run(watch)
    assert locate.requests == ["Rezé 44400"]
    assert not watch["offers"][0]["place_unknown"] and watch["offers"][0]["distance_km"]


async def test_a_point_s_town_and_postcode_go_into_the_search(make):
    async def area_of(lat, lon):
        return "75007 Paris" if (lat, lon) == HOME else ""

    store, runner = make(area_of=area_of)
    watch = store.add(spec_from({"query": "box", "criteria": {"place": "near home"}}, None, PLACES))
    assert query_of(watch).place == ""  # never "near home"
    assert query_of(watch, await runner.place_of(watch)).place == "75007 Paris"


class Source:
    how = "page"
    key = label = "test"

    def __init__(self, offers):
        self.offers, self.asked = offers, []

    def status(self):
        return "ready"

    async def collect(self, watch, budget):
        self.asked.append(watch)
        return SiteResult([Found(**vars(o)) for o in self.offers])


def test_a_listing_s_published_point_is_read():
    text = """<script type="application/ld+json">{"@type": "Product", "name": "Box 12 m2",
    "offers": {"@type": "Offer", "price": "95", "priceCurrency": "EUR",
    "availableAtOrFrom": {"@type": "Place", "geo": {"@type": "GeoCoordinates",
    "latitude": "48.8606", "longitude": 2.3376}}}}</script>"""
    [offer] = structured_offers(page("https://a.example.com/ad/1", text), "a.example.com")
    assert (offer.latitude, offer.longitude) == NEAR


MP_URL = "https://www.monsieurparking.com/location/box-ferme-a-louer-a-nantes/20322.html"
MP_NAME = "Parking 7 Allée Beau Rivage, 44200 Nantes, France"


def ld(*objects):
    return "".join(f'<script type="application/ld+json">{o}</script>' for o in objects)


def mp_page(park_url=MP_URL, name="Box fermé Beau Rivage"):
    """Shaped like a monsieurparking.com listing: the price on a Product, the address on a
    Park about the same box, and the site's own office in Paris."""
    link = f'"url": "{park_url}",' if park_url else ""
    return ld(
        f"""{{"@type": "Park", "name": "{name}", {link}
        "geo": {{"@type": "GeoCoordinates", "latitude": "47.20328770000000",
        "longitude": "-1.53726070000000"}}, "address": {{"@type": "PostalAddress",
        "addressLocality": "Nantes", "postalCode": "44200", "addressCountry": "FR"}}}}""",
        f"""{{"@type": "Product", "name": "{name}", "url": "{MP_URL}", "offers": {{
        "@type": "Offer", "priceCurrency": "EUR", "price": "74", "url": "{MP_URL}"}},
        "brand": {{"@type": "Thing", "name": "Monsieur Parking"}}}}""",
        """[{"@type": "Organization", "url": "https://www.monsieurparking.com/"},
        {"@type": "Website", "url": "https://www.monsieurparking.com/",
        "name": "Monsieur Parking"}]""",
        f"""{{"@type": "LocalBusiness", "name": "{name}", "url": "{MP_URL}",
        "address": {{"@type": "PostalAddress", "addressLocality": "Paris",
        "postalCode": "75001"}}}}""",
    )


def test_a_listing_takes_its_place_from_the_page_s_object_about_the_same_thing():
    for park_url in (MP_URL, ""):  # the same link, else the same name
        text = mp_page(park_url)
        [offer] = structured_offers(page(MP_URL, text), "monsieurparking.com")
        assert (offer.price, offer.place) == (74.0, "Nantes")
        assert (offer.latitude, offer.longitude) == (47.2032877, -1.5372607)
    # A Park about another box, and the site's own business: neither lends its place.
    text = mp_page("https://www.monsieurparking.com/location/x/1.html")
    [offer] = structured_offers(page(MP_URL, text), "monsieurparking.com")
    assert (offer.place, offer.latitude) == ("", None)
    # The real page's names carry the postcode: the twin's place comes first.
    [offer] = structured_offers(page(MP_URL, mp_page(name=MP_NAME)), "monsieurparking.com")
    assert offer.place == "Nantes"


def test_a_postcode_and_town_in_a_listing_s_words_or_link_give_its_place():
    url = "https://www.jestocke.com/box/nantes-44300/garage-ferme-pour-stockage-nantes-44300-8174/"
    product = """{{"@type": "Product", "name": "{name}", "url": "{url}", "description":
    "{about}", "offers": {{"@type": "Offer", "price": "60", "priceCurrency": "EUR"}}}}"""

    def place_of(name, about="", link=url):
        text = ld(product.format(name=name, url=link, about=about))
        return structured_offers(page(link, text), "jestocke.com")[0].place

    assert place_of("Garage fermé") == "Nantes 44300"
    assert place_of("Garage", "Garage fermé, 44400 Rezé, accès 24h/24") == "Rezé 44400"
    assert place_of("Box Saint-Herblain (44800)", "44400 Rezé") == "Saint-Herblain 44800"
    assert place_of("Garage fermé", link="https://a.example.com/annonce-12345/garage") == ""
    assert place_of("Garage fermé", link="https://a.example.com/p/garage-44300") == ""


@pytest.mark.parametrize(
    ("words", "place"),
    [
        ("Parking 7 Allée Beau Rivage, 44200 Nantes, France", "Nantes 44200"),
        ("Box 78100 Saint Germain en Laye centre", "Saint Germain en Laye 78100"),
        ("Garage 60311 Frankfurt am Main", "Frankfurt am Main 60311"),
        ("Box CH-8001 Zürich", "Zürich 8001"),
        ("RTX 4090 Gaming OC", ""),
        ("Peugeot 208 2019 Allure", ""),
        ("Golf 7 15000 Km Carplay", ""),
        ("Lot 12500 Euros", ""),
        ("Réf 12345 Garantie", ""),
        ("Box 12,50000 Nantes", ""),
    ],
)
def test_only_a_postcode_with_its_town_is_taken_for_a_place(words, place):
    assert written_place(words) == place


async def test_a_model_s_offer_keeps_the_place_it_gave():
    url = "https://www.jestocke.com/box/nantes-44300/garage-8174/"
    llm = FakeLLM([offers_json({"title": "Garage 44300 Nantes", "url": url, "price": 60,
                                "place": ""})])  # fmt: skip
    reader = Reader(fetch=Web().fetch, llm=llm, model="m")
    found, _ = await reader.offers_on(
        page(url, "<html><body>Garage 44300 Nantes, 60 €</body></html>"),
        WatchQuery("garage"), Budget(2), "jestocke.com",
    )  # fmt: skip
    assert [(o.title, o.place) for o in found] == [("Garage 44300 Nantes", "")]


def test_an_offer_saved_without_a_place_gets_it_on_its_next_run(make):
    store, _ = make()
    watch = store.add(
        spec_from(
            {"query": "box", "criteria": {"place": "near home", "radius_km": 5}}, None, PLACES
        )  # fmt: skip
    )
    url = "https://a.example.com/box/1"
    merge(watch, {"any": SiteResult([offer_at("Box", url, 70)])}, NOW)
    assert watch["offers"][0]["place_unknown"]
    merge(watch, {"any": SiteResult([offer_at("Box", url, 70, NEAR, "Paris 75001")])}, NOW)
    [offer] = watch["offers"]
    assert (offer["place"], offer["latitude"], offer["place_unknown"]) == (
        "Paris 75001",
        NEAR[0],
        False,
    )


@respx.mock
async def test_the_geocoder_sends_words_only_and_asks_once():
    route = respx.get("https://geo.example.com/search").mock(
        return_value=httpx.Response(200, json=[{"lat": "45.7640", "lon": "4.8357"}])
    )
    async with httpx.AsyncClient() as http:
        locate = Geocoder(http, url="https://geo.example.com/search", country="FR")
        assert await locate("Lyon") == LYON
        assert await locate("  lyon ") == LYON
    assert route.call_count == 1
    sent = route.calls[0].request.url.params
    assert sent["q"] == "Lyon" and sent["countrycodes"] == "fr" and "lat" not in sent


async def test_the_chat_s_watch_takes_near_home_as_the_home_s_point(make, ctx):
    from lineup_agent.tools import ToolRegistry

    store, runner = make()
    registry = ToolRegistry(build_watch_tools(store, runner, language="en"))
    made = await registry.run(
        "create_watch", {"query": "box", "place": "à côté de chez moi", "radius_km": 2}, ctx
    )
    criteria = store.watches[0]["criteria"]
    assert (criteria["latitude"], criteria["longitude"], criteria["place_id"]) == (*HOME, "home")
    assert "Home" in made["place"]
    made = await registry.run("create_watch", {"query": "chair", "place": "Atlantis"}, ctx)
    assert "Kept as words" in made["place"]


@pytest.fixture
def hub(monkeypatch, tmp_path):
    from fastapi.testclient import TestClient

    from lineup_agent import main
    from lineup_agent.config import get_settings
    from tests.test_hub_guides import AGENT_TOKEN, _pair

    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("WATCHES_ENABLED", "true")
    monkeypatch.setenv("WEB_SEARCH_ENABLED", "false")
    monkeypatch.setenv("HOME_LATITUDE", str(HOME[0]))
    monkeypatch.setenv("HOME_LONGITUDE", str(HOME[1]))
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        yield client
    get_settings.cache_clear()


def test_the_hub_gives_the_places_and_keeps_a_watch_s_point(hub):
    base = "/hub/v1"
    listed = hub.get(f"{base}/watches").json()
    [home] = listed["places"]
    assert home["home"] is True and (home["latitude"], home["longitude"]) == HOME
    # An older app sends words: "near home" still takes the home's point.
    made = hub.post(f"{base}/watches", json={"query": "box", "criteria": BOX["criteria"]})
    criteria = made.json()["watch"]["criteria"]
    assert (criteria["latitude"], criteria["place_id"]) == (HOME[0], home["id"])
    # A newer app sends the point picked on the map; an older one's edit keeps it.
    picked = {"place": "Louvre", "latitude": NEAR[0], "longitude": NEAR[1], "radius_km": 3,
              "area": "75001 Paris"}  # fmt: skip
    made = hub.post(f"{base}/watches", json={"query": "sofa", "criteria": picked}).json()
    changed = hub.patch(
        f"{base}/watches/{made['watch']['id']}",
        json={"criteria": {"place": "Louvre", "radius_km": 5}},
    ).json()["watch"]["criteria"]
    assert (changed["latitude"], changed["area"], changed["radius_km"]) == (
        NEAR[0], "75001 Paris", 5,
    )  # fmt: skip
    wrong = hub.post(f"{base}/watches", json={"query": "x", "criteria": {"latitude": 1}})
    assert wrong.status_code == 422 and wrong.json()["field"] == "criteria.latitude"
