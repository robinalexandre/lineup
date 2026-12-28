"""French companies and associations, from the State's open search (API Recherche
d'entreprises, https://recherche-entreprises.api.gouv.fr): no login, read-only. data.gouv.fr
lists that API but its MCP server can't call it, so the data_gouv tool does
(tools/data_gouv.py), under the same rules as its other reads."""

from __future__ import annotations

from typing import Any

import httpx

from lineup_agent.tools.base import ToolError
from lineup_agent.tools.mcp_client import Unavailable

SEARCH_URL = "https://recherche-entreprises.api.gouv.fr/search"
PAGE_URL = "https://annuaire-entreprises.data.gouv.fr/entreprise/{siren}"
TIMEOUT_SECONDS = 20
RESULTS = 5
MAX_PAGE = 10
MAX_LEADERS = 15
# The tool's arguments, as the API names them.
ARGUMENTS = {
    "query": "q",
    "siren": "q",
    "postal_code": "code_postal",
    "department": "departement",
    "person_name": "nom_personne",
    "person_first_names": "prenoms_personne",
    "page": "page",
}
HINT = (
    "query (its name, an address), or siren (one this tool gave), or person_name and "
    "person_first_names (who runs it); postal_code, department, page: a French company or "
    "association, active or closed, its head office, who runs it, its size and its published "
    "turnover and net result"
)
NOTE = (
    "accounts null: none published here. It does not say why (not filed, or confidential): "
    "only the court registry (Infogreffe) or the national register (INPI) does."
)
# INSEE's staff brackets.
STAFF = {
    "00": "0",
    "01": "1-2",
    "02": "3-5",
    "03": "6-9",
    "11": "10-19",
    "12": "20-49",
    "21": "50-99",
    "22": "100-199",
    "31": "200-249",
    "32": "250-499",
    "41": "500-999",
    "42": "1000-1999",
    "51": "2000-4999",
    "52": "5000-9999",
    "53": "10000+",
}


def _leader(found: dict[str, Any]) -> dict[str, Any]:
    name = found.get("denomination") or f"{found.get('prenoms') or ''} {found.get('nom') or ''}"
    return {
        "name": name.strip(),
        "role": found.get("qualite"),
        **({"siren": found["siren"]} if found.get("siren") else {}),
        **({"born": found["annee_de_naissance"]} if found.get("annee_de_naissance") else {}),
    }


def _company(found: dict[str, Any]) -> dict[str, Any]:
    office = found.get("siege") or {}
    leaders = found.get("dirigeants") or []
    accounts = {
        year: {"turnover": figures.get("ca"), "net_result": figures.get("resultat_net")}
        for year, figures in (found.get("finances") or {}).items()
    }
    return {
        "name": found.get("nom_complet"),
        "siren": found.get("siren"),
        "active": found.get("etat_administratif") == "A",
        "created": found.get("date_creation"),
        "closed": found.get("date_fermeture"),
        "head_office": {"siret": office.get("siret"), "address": office.get("adresse")},
        "activity_code": found.get("activite_principale"),
        "legal_form_code": found.get("nature_juridique"),
        "staff": STAFF.get(str(found.get("tranche_effectif_salarie"))),
        "leaders": [_leader(one) for one in leaders[:MAX_LEADERS]],
        **({"leaders_left_out": len(leaders) - MAX_LEADERS} if len(leaders) > MAX_LEADERS else {}),
        "accounts": accounts or None,
        "page": PAGE_URL.format(siren=found.get("siren")),
    }


def _params(arguments: dict[str, Any]) -> dict[str, str]:
    given = {k: v for k, v in arguments.items() if v not in (None, "")}
    if unknown := sorted(set(given) - set(ARGUMENTS)):
        raise ToolError(
            f"search_companies has no {', '.join(unknown)}: its arguments are "
            f"{', '.join(ARGUMENTS)}."
        )
    # The caller's leak check reads texts: a number would go out unchecked.
    page = given.pop("page", 1)
    if type(page) is not int or not 1 <= page <= MAX_PAGE:
        raise ToolError(f"page is a number from 1 to {MAX_PAGE}.")
    if any(not isinstance(value, str) for value in given.values()):
        raise ToolError("Every argument but page is a text, in quotes.")
    if "query" in given and "siren" in given:
        raise ToolError("Give query or siren, not both.")
    if not {"query", "siren", "person_name"} & set(given):
        raise ToolError("Give the company's name (query), its siren or person_name.")
    return {
        **{ARGUMENTS[name]: value.strip() for name, value in given.items()},
        "page": str(page),
        "per_page": str(RESULTS),
        "minimal": "true",
        "include": "siege,dirigeants,finances",
    }


async def search_companies(http: httpx.AsyncClient, arguments: dict[str, Any]) -> dict[str, Any]:
    params = _params(arguments)
    try:
        response = await http.get(SEARCH_URL, params=params, timeout=TIMEOUT_SECONDS)
    except httpx.HTTPError as exc:
        raise Unavailable(f"the company search: {type(exc).__name__}") from exc
    if response.status_code == 400:
        raise ToolError(
            "The company search refused these arguments: a name takes 3 characters at least, "
            "postal_code 5 digits, department its code (44)."
        )
    try:
        response.raise_for_status()
        body = response.json()
        found = [_company(one) for one in body["results"]]
    except (httpx.HTTPStatusError, ValueError, KeyError, TypeError, AttributeError) as exc:
        raise Unavailable(f"the company search answered {response.status_code}") from exc
    return {"total": body.get("total_results"), "companies": found, "note": NOTE}
