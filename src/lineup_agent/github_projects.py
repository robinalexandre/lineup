"""GitHub Projects (v2) read and written through GraphQL (docs/hub-api.md §38): the projects
the token reaches, one project's fields and items, and a card moved to another option of a
single-select field (its Status), written back to GitHub.

Everything GitHub says comes back as plain data in the shapes below; its text (titles, names)
is third-party and cut. The token needs the ``project`` scope (``read:project`` to look only);
GitHub answers a token without it with an ``INSUFFICIENT_SCOPES`` error, which is told apart
here so the app can say so in words (``ScopeMissing``).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from typing import Any

from lineup_agent.hub_github import GitHubHost, HostDown, HostRefused
from lineup_agent.trackers import plain

PAGE = 100
MAX_PAGES = 5
PROJECTS_PAGES = 3
ORGS = 20
TITLE = 300
NAME = 100
VALUE = 200
OPTIONS = 50
NODE_ID = re.compile(r"[A-Za-z0-9_=-]{8,120}")
STATUS_NAME = "status"
KINDS = {"Issue": "issue", "PullRequest": "pull_request", "DraftIssue": "draft"}
STATES = {"OPEN": "open", "CLOSED": "closed", "MERGED": "merged"}
SCOPE_WORDS = (
    "The GitHub token cannot use Projects: it needs the `read:project` scope to look at a "
    "board and `project` to move cards. Add it to the token (github.com/settings/tokens), "
    "or sign in again from Settings with a token that has it."
)


class ScopeMissing(Exception):
    """The token has no ``project`` scope (or cannot reach this owner's projects)."""


class NotFound(Exception):
    pass


@dataclass(frozen=True)
class Field:
    id: str
    name: str
    kind: str
    options: tuple[tuple[str, str], ...] = ()

    def as_json(self) -> dict[str, Any]:
        out: dict[str, Any] = {"id": self.id, "name": self.name, "type": self.kind}
        if self.kind == "single_select":
            out["options"] = [{"id": i, "name": n} for i, n in self.options]
        return out


def valid_node(value: Any) -> str:
    if not isinstance(value, str) or not NODE_ID.fullmatch(value):
        raise NotFound("That is not a GitHub project item.")
    return value


_TYPES = {
    "SINGLE_SELECT": "single_select",
    "TEXT": "text",
    "NUMBER": "number",
    "DATE": "date",
    "ITERATION": "iteration",
}

_OF = "field { ... on ProjectV2FieldCommon { id } }"
_VALUES = f"""
  fieldValues(first: 20) {{ nodes {{
    __typename
    ... on ProjectV2ItemFieldSingleSelectValue {{ name optionId {_OF} }}
    ... on ProjectV2ItemFieldTextValue {{ text {_OF} }}
    ... on ProjectV2ItemFieldNumberValue {{ number {_OF} }}
    ... on ProjectV2ItemFieldDateValue {{ date {_OF} }}
    ... on ProjectV2ItemFieldIterationValue {{ title {_OF} }}
  }} }}
"""
_ITEM = (
    """
  id updatedAt isArchived
  content { __typename
    ... on Issue { title number url state repository { nameWithOwner } }
    ... on PullRequest { title number url state repository { nameWithOwner } }
    ... on DraftIssue { title }
  }
"""
    + _VALUES
)
_PROJECT_HEAD = (
    "id number title url closed shortDescription"
    " owner { __typename ... on User { login } ... on Organization { login } }"
)
PROJECTS = (
    "query($after: String, $orgs: Boolean!) { viewer { login"
    " projectsV2(first: " + str(PAGE) + ", after: $after) { pageInfo { hasNextPage endCursor }"
    " nodes { " + _PROJECT_HEAD + " } }"
    " organizations(first: " + str(ORGS) + ") @include(if: $orgs) { nodes { login"
    " projectsV2(first: 50) { nodes { " + _PROJECT_HEAD + " } } } } } }"
)
PROJECT = (
    "query($id: ID!, $after: String, $fields: Boolean!) { node(id: $id) { ... on ProjectV2 {"
    " id number title url closed"
    " fields(first: 50) @include(if: $fields) { nodes { __typename"
    " ... on ProjectV2FieldCommon { id name dataType }"
    " ... on ProjectV2SingleSelectField { options { id name } } } }"
    " items(first: " + str(PAGE) + ", after: $after) { pageInfo { hasNextPage endCursor }"
    " nodes { " + _ITEM + " } } } } }"
)
FIELDS = (
    "query($id: ID!) { node(id: $id) { ... on ProjectV2 { id fields(first: 50) { nodes {"
    " __typename ... on ProjectV2FieldCommon { id name dataType }"
    " ... on ProjectV2SingleSelectField { options { id name } } } } } } }"
)
ITEM = "query($id: ID!) { node(id: $id) { ... on ProjectV2Item { project { id } " + _ITEM + " } } }"
SET = (
    "mutation($project: ID!, $item: ID!, $field: ID!, $option: String!) {"
    " updateProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field,"
    " value: {singleSelectOptionId: $option}}) { projectV2Item { id } } }"
)
CLEAR = (
    "mutation($project: ID!, $item: ID!, $field: ID!) {"
    " clearProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field})"
    " { projectV2Item { id } } }"
)


async def ask(host: GitHubHost, query: str, variables: dict[str, Any]) -> dict[str, Any]:
    """``data`` of a GraphQL answer. A token without the projects scope is ``ScopeMissing``;
    GitHub's other refusals are ``HostRefused`` in its own words; an answer with data and an
    error about one owner only (an organization that asks for SSO) is used as it is."""
    answer = await host.call("POST", "graphql", {"query": query, "variables": variables})
    if not isinstance(answer, dict):
        raise HostDown("GitHub answered oddly.")
    errors = [e for e in answer.get("errors") or [] if isinstance(e, dict)]
    if any(e.get("type") == "INSUFFICIENT_SCOPES" for e in errors):
        raise ScopeMissing(SCOPE_WORDS)
    data = answer.get("data")
    if errors and (not isinstance(data, dict) or not data):
        first = plain(errors[0].get("message"), 200)
        if errors[0].get("type") == "NOT_FOUND":
            raise NotFound(first or "Not found.")
        raise HostRefused(422, f"GitHub: {first or 'refused'}")
    if not isinstance(data, dict):
        raise HostDown("GitHub answered oddly.")
    return data


def _nodes(value: Any) -> list[dict[str, Any]]:
    nodes = value.get("nodes") if isinstance(value, dict) else None
    return [n for n in nodes if isinstance(n, dict)] if isinstance(nodes, list) else []


def _next(value: Any) -> str | None:
    info = value.get("pageInfo") if isinstance(value, dict) else None
    if (
        isinstance(info, dict)
        and info.get("hasNextPage")
        and isinstance(info.get("endCursor"), str)
    ):
        return info["endCursor"]
    return None


def project_of(node: dict[str, Any]) -> dict[str, Any] | None:
    ident, number, url = node.get("id"), node.get("number"), node.get("url")
    if not (isinstance(ident, str) and NODE_ID.fullmatch(ident) and isinstance(number, int)):
        return None
    if not (isinstance(url, str) and url.startswith("https://github.com/")):
        return None
    owner = node.get("owner") if isinstance(node.get("owner"), dict) else {}
    return {
        "id": ident,
        "number": number,
        "title": plain(node.get("title"), TITLE),
        "url": url,
        "closed": bool(node.get("closed")),
        "description": plain(node.get("shortDescription"), VALUE) or None,
        "owner": plain(owner.get("login"), NAME),
    }


async def projects(host: GitHubHost) -> dict[str, Any]:
    """The token's own projects and those of its organizations, newest pages first; ``more``
    says a page past the last one read was left."""
    found: dict[str, dict[str, Any]] = {}
    after: str | None = None
    more = False
    for page in range(PROJECTS_PAGES):
        data = await ask(host, PROJECTS, {"after": after, "orgs": page == 0})
        viewer = data.get("viewer") if isinstance(data.get("viewer"), dict) else {}
        for node in _nodes(viewer.get("projectsV2")):
            if (row := project_of(node)) is not None:
                found.setdefault(row["id"], row)
        if page == 0:
            for org in _nodes(viewer.get("organizations")):
                for node in _nodes(org.get("projectsV2")):
                    if (row := project_of(node)) is not None:
                        found.setdefault(row["id"], row)
        after = _next(viewer.get("projectsV2"))
        if after is None:
            break
    else:
        more = True
    rows = sorted(found.values(), key=lambda r: (r["closed"], r["owner"].lower(), -r["number"]))
    return {"projects": rows, "more": more}


def _field(node: dict[str, Any]) -> Field | None:
    ident, name = node.get("id"), node.get("name")
    if not (isinstance(ident, str) and isinstance(name, str)):
        return None
    kind = _TYPES.get(str(node.get("dataType")), "other")
    options: tuple[tuple[str, str], ...] = ()
    if kind == "single_select":
        options = tuple(
            (o["id"], plain(o.get("name"), NAME))
            for o in (node.get("options") or [])[:OPTIONS]
            if isinstance(o, dict) and isinstance(o.get("id"), str)
        )
    return Field(ident, plain(name, NAME), kind, options)


def fields_of(nodes: list[dict[str, Any]]) -> list[Field]:
    return [f for f in map(_field, nodes) if f is not None]


def status_field(fields: list[Field], chosen: str | None = None) -> Field | None:
    """The single-select field a board groups by: the one asked for, else the one named
    Status."""
    selects = [f for f in fields if f.kind == "single_select"]
    if chosen is not None:
        return next((f for f in selects if f.id == chosen), None)
    return next((f for f in selects if f.name.lower() == STATUS_NAME), None)


def _value(node: dict[str, Any]) -> str:
    for key in ("name", "text", "title", "date"):
        if isinstance(node.get(key), str):
            return plain(node[key], VALUE)
    number = node.get("number")
    return str(number) if isinstance(number, int | float) and not isinstance(number, bool) else ""


def item_of(node: dict[str, Any], status: Field | None) -> dict[str, Any] | None:
    """A card: what it is, when GitHub last changed it, its option of ``status`` and the text
    of its other values by field id."""
    ident = node.get("id")
    if not (isinstance(ident, str) and NODE_ID.fullmatch(ident)) or node.get("isArchived"):
        return None
    content = node.get("content") if isinstance(node.get("content"), dict) else {}
    kind = KINDS.get(str(content.get("__typename")), "draft")
    url = content.get("url")
    repo = content.get("repository") if isinstance(content.get("repository"), dict) else {}
    number = content.get("number")
    option: str | None = None
    values: dict[str, str] = {}
    for found in _nodes(node.get("fieldValues")):
        field = found.get("field") if isinstance(found.get("field"), dict) else {}
        field_id = field.get("id")
        if not isinstance(field_id, str):
            continue
        if status is not None and field_id == status.id:
            option = found.get("optionId") if isinstance(found.get("optionId"), str) else None
        values[field_id] = _value(found)
    return {
        "id": ident,
        "title": plain(content.get("title"), TITLE),
        "kind": kind,
        "number": number if isinstance(number, int) else None,
        "url": url if isinstance(url, str) and url.startswith("https://github.com/") else None,
        "repo": plain(repo.get("nameWithOwner"), NAME) or None,
        "state": STATES.get(str(content.get("state"))),
        "updated": node.get("updatedAt") if isinstance(node.get("updatedAt"), str) else None,
        "status": option,
        "values": values,
    }


async def project(host: GitHubHost, ident: str, chosen: str | None = None) -> dict[str, Any]:
    """One project: its fields, the board field and its options, and the cards (at most
    ``MAX_PAGES`` pages of ``PAGE``; ``truncated`` says there were more)."""
    meta: dict[str, Any] = {}
    fields: list[Field] = []
    status: Field | None = None
    raw: list[dict[str, Any]] = []
    after: str | None = None
    truncated = False
    for page in range(MAX_PAGES):
        data = await ask(host, PROJECT, {"id": ident, "after": after, "fields": page == 0})
        node = data.get("node")
        if not isinstance(node, dict) or not node.get("id"):
            raise NotFound("No such project.")
        if page == 0:
            meta = project_of(node) or {}
            fields = fields_of(_nodes(node.get("fields")))
            status = status_field(fields, chosen)
        raw += _nodes(node.get("items"))
        after = _next(node.get("items"))
        if after is None:
            break
    else:
        truncated = True
    if not meta:
        raise NotFound("No such project.")
    items = [i for i in (item_of(n, status) for n in raw) if i is not None]
    return {
        "project": meta,
        "fields": [f.as_json() for f in fields],
        "board": status.as_json() if status is not None else None,
        "items": items,
        "truncated": truncated,
    }


async def read_item(
    host: GitHubHost, item: str, status: Field | None
) -> tuple[str, dict[str, Any]]:
    """A card as GitHub has it now, with the id of the project it belongs to."""
    data = await ask(host, ITEM, {"id": item})
    node = data.get("node")
    owner = node.get("project") if isinstance(node, dict) else None
    card = item_of(node, status) if isinstance(node, dict) else None
    if card is None or not isinstance(owner, dict) or not isinstance(owner.get("id"), str):
        raise NotFound("No such card.")
    return owner["id"], card


async def project_fields(host: GitHubHost, ident: str) -> list[Field]:
    data = await ask(host, FIELDS, {"id": ident})
    node = data.get("node")
    if not isinstance(node, dict) or not node.get("id"):
        raise NotFound("No such project.")
    return fields_of(_nodes(node.get("fields")))


async def write_option(
    host: GitHubHost, project_id: str, item: str, field: str, option: str | None
) -> None:
    if option is None:
        await ask(host, CLEAR, {"project": project_id, "item": item, "field": field})
    else:
        await ask(
            host, SET, {"project": project_id, "item": item, "field": field, "option": option}
        )
