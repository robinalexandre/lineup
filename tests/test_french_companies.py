import json

import httpx
import pytest
import respx

from lineup_agent.tools import (
    ToolContext,
    ToolError,
    ToolRegistry,
    build_data_gouv_tools,
    data_gouv,
    data_gouv_client,
)
from lineup_agent.tools.french_companies import MAX_LEADERS, SEARCH_URL

SIREN = "900000001"
# The API's shape, with a made-up company.
FOUND = {
    "siren": SIREN,
    "nom_complet": "LES PAINS DU PORT",
    "etat_administratif": "A",
    "date_creation": "2021-03-01",
    "date_fermeture": None,
    "activite_principale": "10.71C",
    "nature_juridique": "5710",
    "tranche_effectif_salarie": "03",
    "siege": {"siret": f"{SIREN}00012", "adresse": "1 QUAI DES EXEMPLES 44000 NANTES"},
    "dirigeants": [
        {
            "nom": "EXEMPLE",
            "prenoms": "CAMILLE",
            "annee_de_naissance": "1980",
            "date_de_naissance": "1980-05",
            "qualite": "Président",
            "type_dirigeant": "personne physique",
        },
        {"denomination": "MADE UP HOLDING", "siren": "900000002", "qualite": "Directeur général"},
    ],
    "finances": {"2025": {"ca": 410000, "resultat_net": 12000}},
}


@pytest.fixture(autouse=True)
def no_retry_wait(monkeypatch):
    monkeypatch.setattr(data_gouv, "RETRY_DELAY_SECONDS", 0)


def answers(*results):
    return httpx.Response(200, json={"results": list(results), "total_results": len(results)})


async def search(ctx, **arguments):
    async with httpx.AsyncClient() as http:
        tools = ToolRegistry(build_data_gouv_tools(data_gouv_client(http)))
        call = {"tool": "search_companies", "arguments": arguments}
        return await tools.run("data_gouv", call, ctx)


@respx.mock
async def test_a_company_is_found_in_one_call(ctx):
    route = respx.get(SEARCH_URL).mock(return_value=answers(FOUND))
    result = await search(ctx, query="les pains du port", postal_code="44000")

    sent = route.calls.last.request.url.params
    assert (sent["q"], sent["code_postal"], sent["page"]) == ("les pains du port", "44000", "1")
    assert route.call_count == 1
    (company,) = json.loads(result["answer"])["companies"]
    assert company["active"] is True and company["staff"] == "6-9"
    assert company["head_office"]["address"] == "1 QUAI DES EXEMPLES 44000 NANTES"
    assert company["leaders"] == [
        {"name": "CAMILLE EXEMPLE", "role": "Président", "born": "1980"},
        {"name": "MADE UP HOLDING", "role": "Directeur général", "siren": "900000002"},
    ]
    assert company["accounts"] == {"2025": {"turnover": 410000, "net_result": 12000}}
    assert ctx.offered(company["page"])


@respx.mock
async def test_no_accounts_is_not_taken_for_none_filed(ctx):
    bare = {"siren": SIREN, "nom_complet": "X", "etat_administratif": "C"}
    respx.get(SEARCH_URL).mock(return_value=answers(bare))
    answer = json.loads((await search(ctx, query="made up"))["answer"])
    (company,) = answer["companies"]
    assert company["accounts"] is None and company["active"] is False and company["staff"] is None
    assert "does not say why" in answer["note"]


@respx.mock
async def test_the_leaders_of_a_big_company_are_cut(ctx):
    crowd = [{"nom": f"N{n}", "prenoms": "A", "qualite": "Administrateur"} for n in range(20)]
    respx.get(SEARCH_URL).mock(return_value=answers({**FOUND, "dirigeants": crowd}))
    (company,) = json.loads((await search(ctx, query="made up"))["answer"])["companies"]
    assert len(company["leaders"]) == MAX_LEADERS and company["leaders_left_out"] == 5


@respx.mock
async def test_a_siren_it_gave_serves_the_next_message_and_no_other_number_does(ctx):
    route = respx.get(SEARCH_URL).mock(return_value=answers(FOUND))
    await search(ctx, query="les pains du port")

    def later() -> ToolContext:
        following = ToolContext(conversation=ctx.conversation)
        following.leaks.add(f"The company is {SIREN}. The account is 900000009.")
        return following

    await search(later(), siren=SIREN)
    assert route.calls.last.request.url.params["q"] == SIREN
    asked = route.call_count
    for refused in ({"siren": "900000009"}, {"query": SIREN}, {"siren": f"{SIREN} 900000009"}):
        with pytest.raises(ToolError, match="can't go out"):
            await search(later(), **refused)
    assert route.call_count == asked


@respx.mock
@pytest.mark.parametrize(
    ("arguments", "said"),
    [
        ({}, "company's name"),
        ({"postal_code": "44000"}, "company's name"),
        ({"query": "a", "siren": SIREN}, "not both"),
        ({"query": "made up", "city": "Nantes"}, "has no city"),
        ({"siren": 900000009}, "is a text"),
        ({"query": "made up", "page": 482913}, "from 1 to"),
        ({"query": "made up", "page": "2"}, "from 1 to"),
        ({"query": "made up", "page": True}, "from 1 to"),
    ],
)
async def test_what_it_cannot_ask_is_refused_before_going_out(ctx, arguments, said):
    route = respx.get(SEARCH_URL)
    with pytest.raises(ToolError, match=said):
        await search(ctx, **arguments)
    assert not route.called


@respx.mock
async def test_a_refusal_and_an_outage_are_told_apart(ctx):
    route = respx.get(SEARCH_URL).mock(return_value=httpx.Response(400, json={"erreur": "x"}))
    with pytest.raises(ToolError, match="3 characters"):
        await search(ctx, query="ab")
    assert route.call_count == 1
    for broken in (httpx.Response(503), httpx.Response(200, text="<html>"), answers("odd")):
        respx.get(SEARCH_URL).mock(return_value=broken)
        with pytest.raises(ToolError, match="unavailable for the moment"):
            await search(ctx, query="made up")


@respx.mock
async def test_after_private_content_it_waits_for_the_users_go(ctx):
    route = respx.get(SEARCH_URL)
    ctx.tainted = True  # an email was read
    parked = await search(ctx, query="made up")
    assert parked["status"] == "waiting_for_the_user" and not route.called
    assert "made up" in ctx.actions[0]["summary"]
