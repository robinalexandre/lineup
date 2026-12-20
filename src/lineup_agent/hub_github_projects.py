"""GitHub Projects in the Lineup app (docs/hub-api.md §38): the projects the GitHub token
reaches, one as a table or as a board by its Status field, and a card moved to another status,
written back to GitHub (``github_projects.py``).

It uses the hub's own GitHub token, as the other host routes do, and moving a card needs the
same switch as they do (``HUB_GITHUB_ACTIONS``, or the account's own opt-in). A token without
the ``project`` scope is told in words (``409 scope_missing``), never as a failure.
"""

from __future__ import annotations

import logging
from collections.abc import Awaitable
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent import github_projects as gp
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, not_found, read_json, respond
from lineup_agent.hub_github import HostDown, HostRefused, HubGitHub, github_of

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)


def _github(request: Request) -> HubGitHub:
    return github_of(request)


async def _asked[T](call: Awaitable[T]) -> T:
    """The answer, GitHub's refusals as the hub says them."""
    try:
        return await call
    except gp.ScopeMissing as exc:
        raise HubError(409, "scope_missing", str(exc)) from exc
    except gp.NotFound as exc:
        raise not_found(str(exc)) from exc
    except HostDown as exc:
        raise HubError(502, "upstream", str(exc)) from exc
    except HostRefused as exc:
        if exc.status == 401:
            raise HubError(409, "token_refused", "GitHub did not accept the token.") from exc
        raise HubError(409, "host_refused", str(exc)) from exc


def _node(value: str, what: str) -> str:
    try:
        return gp.valid_node(value)
    except gp.NotFound:
        raise not_found(f"No such {what}.") from None


def _field_arg(request: Request) -> str | None:
    value = request.query_params.get("field")
    if value is None:
        return None
    if not gp.NODE_ID.fullmatch(value):
        raise invalid("field", "field is the id of a single-select field of the project.")
    return value


@router.get("/dev/github-projects")
async def list_projects(request: Request, _me: AppDevice) -> Response:
    github = _github(request)
    found = await _asked(gp.projects(github.host))
    return respond(request, {**found, "write": github.actions})


@router.get("/dev/github-projects/{project_id}")
async def get_project(project_id: str, request: Request, _me: AppDevice) -> Response:
    """The project's fields and cards. ``board`` is the single-select field the board groups
    by (Status, or the ``field`` asked for), null when the project has none: it is then a
    table only."""
    github = _github(request)
    project_id = _node(project_id, "project")
    found = await _asked(gp.project(github.host, project_id, _field_arg(request)))
    return respond(request, {**found, "write": github.actions})


def _choice(body: dict[str, Any], key: str) -> str | None:
    """A required key that holds an id or null."""
    if key not in body:
        raise invalid(key, f"{key} is required: an option id, or null.")
    value = body[key]
    if value is not None and (not isinstance(value, str) or not 0 < len(value) <= 120):
        raise invalid(key, f"{key} is an option id, or null.")
    return value


@router.put("/dev/github-projects/{project_id}/items/{item_id}/status")
async def move_card(project_id: str, item_id: str, request: Request, _me: AppDevice) -> Response:
    """Moves a card to another option of the board's field.

    The body says what the app showed: ``from`` (the card's option, null for none) and
    ``seen`` (the card's ``updated``). The card is read again first; if it is not as shown, or
    the option is not one of the field's, nothing is written (``409 card_changed``, with the
    card as it is now, or ``422``). GitHub has no conditional write, so a change landing
    between that read and the write can still be overwritten, for the length of one request.
    """
    github = _github(request)
    project_id, item_id = _node(project_id, "project"), _node(item_id, "card")
    body = await read_json(request)
    target, was = _choice(body, "option"), _choice(body, "from")
    seen = body.get("seen")
    if not isinstance(seen, str) or not 0 < len(seen) <= 40:
        raise invalid("seen", "seen is the card's `updated` as the app showed it.")
    chosen = body.get("field")
    if chosen is not None and (not isinstance(chosen, str) or not gp.NODE_ID.fullmatch(chosen)):
        raise invalid("field", "field is the id of a single-select field of the project.")
    if not github.actions:
        raise HubError(503, "disabled", "Host actions are off (HUB_GITHUB_ACTIONS).")
    field = gp.status_field(await _asked(gp.project_fields(github.host, project_id)), chosen)
    if field is None:
        raise invalid("field", "This project has no such single-select field to move cards by.")
    if target is not None and target not in {i for i, _ in field.options}:
        raise invalid("option", "That is not an option of the field.")
    owner, card = await _asked(gp.read_item(github.host, item_id, field))
    if owner != project_id:
        raise not_found("No such card.")
    if card["updated"] != seen or card["status"] != was:
        raise HubError(
            409,
            "card_changed",
            "The card changed on GitHub since the app showed it: nothing was moved. Look again.",
            extra={"item": card},
        )
    if card["status"] != target:
        await _asked(gp.write_option(github.host, project_id, item_id, field.id, target))
        _, card = await _asked(gp.read_item(github.host, item_id, field))
    return respond(request, {"item": card})
