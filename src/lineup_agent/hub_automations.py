"""The Automations screen of the Lineup app (docs/hub-api.md §34, over automations.py).

The app lists the automations with their last runs, creates, changes, runs, pauses,
resumes and deletes them. These routes are the only callers of ``AutomationStore``'s
writes: an app token each, and creating, changing, running by hand, turning on and a new
webhook secret need a trusted device (a native app paired with a trusted code, or a
browser after its passkey check), as driving a session from the app does. Any paired app
may pause or delete one.

``POST /automations/{id}/webhook`` takes no token: its HMAC signature with the
automation's own secret is the caller's proof, checked over the raw body, which is then
never read. Bad signatures count per address and calls per automation are limited.

An app that finds no ``automations`` in ``GET /about`` (an older server, the feature off)
shows no Automations screen; an older app never calls these routes.
"""

from __future__ import annotations

import hashlib
import hmac
import logging
from typing import Any

from fastapi import APIRouter, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.automations import (
    AUTOMATION_ID,
    CAUSES,
    COMPLEXITIES,
    DEFAULT_GRACE,
    DEFAULT_SESSION_MODE,
    EVENT_ID,
    MAX_AUTOMATIONS,
    MAX_GRACE,
    NAME_LIMIT,
    PRECHECK_LIMIT,
    PROMPT_LIMIT,
    RUNS_PER_HOUR,
    SESSION_MODES,
    TEMPLATES,
    AutomationRunner,
    SpecError,
    checked_spec,
    precheck_digest,
)
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    RateLimiter,
    _budget_key,
    _client,
    hub_store,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
    too_large,
)
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_store import Device
from lineup_agent.hub_webhook import BadSignatures, signature_digest

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

BODY_LIMIT = 16 * 1024
WEBHOOK_BODY_LIMIT = 64 * 1024
# Calls of one automation's webhook in a minute, signed or not, past which it answers 429.
WEBHOOK_CALLS = 10
WEBHOOK_WINDOW_SECONDS = 60.0
SIGNATURE_HEADERS = ("x-lineup-signature-256", "x-hub-signature-256")
EVENT_ID_HEADERS = ("x-lineup-event-id", "x-github-delivery")

_UNTRUSTED = {
    "untrusted_pairing": "This device was paired with a code from a browser: automations are "
    "set up from the iPhone or Mac app.",
    "no_passkey": "This browser has no passkey: automations are set up from the Apple app.",
    "passkey_required": "Setting up an automation needs a passkey check on this browser.",
}


def automation_runner(request: Request) -> AutomationRunner:
    hub_store(request)
    runner: AutomationRunner | None = getattr(request.app.state, "hub_automations", None)
    if runner is None:
        raise not_found("Automations are off on this hub (HUB_AUTOMATIONS).")
    return runner


def check_trusted(request: Request, device: Device) -> None:
    """The bar driving a session has (hub_sessions_remote.check_trusted): a trusted native
    app, or a browser with a live passkey check."""
    refusal = positions_refusal(request, device)
    if refusal is not None:
        raise HubError(403, refusal.code, _UNTRUSTED.get(refusal.code, refusal.detail))


def _id(automation_id: str) -> str:
    if not AUTOMATION_ID.fullmatch(automation_id):
        raise not_found("No such automation.")
    return automation_id


def webhook_url(request: Request, automation_id: str) -> str:
    public = (request.app.state.settings.public_url or str(request.base_url)).rstrip("/")
    return f"{public}{ROUTE}/automations/{automation_id}/webhook"


async def run_json(runner: AutomationRunner, run: dict[str, Any]) -> dict[str, Any]:
    shown = {
        key: run.get(key)
        for key in (
            "id",
            "at",
            "cause",
            "tainted",
            "event",
            "status",
            "code",
            "detail",
            "mode",
            "note",
        )
    }
    shown["result"] = await runner.result(run)
    return shown


async def automation_json(
    request: Request, runner: AutomationRunner, automation: dict[str, Any]
) -> dict[str, Any]:
    trigger = dict(automation["trigger"])
    if trigger["kind"] == "webhook":
        trigger["url"] = webhook_url(request, automation["id"])
    elif trigger["kind"] == "schedule":
        trigger["next_at"] = runner.next_at(automation)
    runs = runner.store.runs(automation["id"])
    target = dict(automation["target"])
    if target.get("precheck"):
        # What the computer's owner accepts there: this digest of the command.
        target["precheck_digest"] = precheck_digest(target["precheck"])
    return {
        "id": automation["id"],
        "name": automation["name"],
        "prompt": automation["prompt"],
        "enabled": automation["enabled"],
        "target": target,
        "trigger": trigger,
        "created_at": automation["created_at"],
        "updated_at": automation["updated_at"],
        "enabled_at": automation.get("enabled_at"),
        "last_run": await run_json(runner, runs[0]) if runs else None,
    }


def _spec(body: dict[str, Any], current: dict[str, Any] | None = None) -> dict[str, Any]:
    try:
        return checked_spec(body, current)
    except SpecError as exc:
        raise invalid(exc.field, exc.detail) from None


@router.get("/automations")
async def list_automations(request: Request, _me: AppDevice) -> Response:
    runner = automation_runner(request)
    automations = [await automation_json(request, runner, a) for a in runner.store.all()]
    return respond(
        request,
        {
            "automations": automations,
            **runner.available(),
            "timezone": request.app.state.settings.timezone,
            "templates": list(TEMPLATES),
            # What this hub adds to an automation (a client that finds none of these asks
            # for nothing of them): the GitHub triggers with filters, a precheck, the
            # continue-a-session target, a grace for missed runs, starter templates and each
            # run's tokens, cost estimate and last reply.
            "capabilities": [
                "triggers",
                "precheck",
                "continue",
                "grace",
                "templates",
                "outcome",
                "agent",
            ],
            "session_modes": list(SESSION_MODES),
            "default_session_mode": DEFAULT_SESSION_MODE,
            "complexities": list(COMPLEXITIES),
            "causes": list(CAUSES),
            "limits": {
                "automations": MAX_AUTOMATIONS,
                "name": NAME_LIMIT,
                "prompt": PROMPT_LIMIT,
                "runs_per_hour": RUNS_PER_HOUR,
                "precheck": PRECHECK_LIMIT,
                "grace_minutes": MAX_GRACE,
                "default_grace_minutes": DEFAULT_GRACE,
            },
        },
    )


@router.post("/automations")
async def create_automation(request: Request, me: AppDevice) -> Response:
    check_trusted(request, me)
    runner = automation_runner(request)
    body = await read_json(request, BODY_LIMIT)
    spec = _spec(body)

    async def create() -> tuple[int, Any]:
        try:
            automation, secret = runner.store.create_automation(spec, me.id)
        except SpecError as exc:
            raise HubError(409, "too_many", exc.detail) from None
        log.info("Automation %s created by %s, off", automation["id"], me.id)
        content: dict[str, Any] = {"automation": await automation_json(request, runner, automation)}
        if secret is not None:
            content["webhook_secret"] = secret
        return 201, content

    return await idempotent(request, f"automations.{me.id}", create, body)


@router.get("/automations/{automation_id}")
async def get_automation(automation_id: str, request: Request, _me: AppDevice) -> Response:
    runner = automation_runner(request)
    automation = runner.store.get(_id(automation_id))
    if automation is None:
        raise not_found("No such automation.")
    runs = [await run_json(runner, run) for run in runner.store.runs(automation_id)]
    content = {"automation": await automation_json(request, runner, automation), "runs": runs}
    return respond(request, content)


@router.get("/automations/{automation_id}/runs")
async def automation_runs(automation_id: str, request: Request, _me: AppDevice) -> Response:
    runner = automation_runner(request)
    if runner.store.get(_id(automation_id)) is None:
        raise not_found("No such automation.")
    runs = [await run_json(runner, run) for run in runner.store.runs(automation_id)]
    return respond(request, {"runs": runs})


@router.patch("/automations/{automation_id}")
async def change_automation(automation_id: str, request: Request, me: AppDevice) -> Response:
    """Name, prompt, target, trigger: what is sent changes, the rest stays; on or off
    stays as it was (``PUT …/enabled``)."""
    check_trusted(request, me)
    runner = automation_runner(request)
    current = runner.store.get(_id(automation_id))
    if current is None:
        raise not_found("No such automation.")
    body = await read_json(request, BODY_LIMIT)
    changed = runner.store.change_automation(automation_id, _spec(body, current), me.id)
    if changed is None:
        raise not_found("No such automation.")
    automation, secret = changed
    log.info("Automation %s changed by %s", automation_id, me.id)
    content: dict[str, Any] = {"automation": await automation_json(request, runner, automation)}
    if secret is not None:
        content["webhook_secret"] = secret
    return respond(request, content)


@router.put("/automations/{automation_id}/enabled")
async def switch_automation(automation_id: str, request: Request, me: AppDevice) -> Response:
    """Any paired app may pause one; only a trusted one turns it on."""
    runner = automation_runner(request)
    body = await read_json(request)
    enabled = body.get("enabled")
    if not isinstance(enabled, bool):
        raise invalid("enabled", "enabled is true or false.")
    if enabled:
        check_trusted(request, me)
    automation = runner.store.enable_automation(_id(automation_id), enabled, me.id)
    if automation is None:
        raise not_found("No such automation.")
    log.info("Automation %s %s by %s", automation_id, "on" if enabled else "paused", me.id)
    return respond(request, {"automation": await automation_json(request, runner, automation)})


@router.delete("/automations/{automation_id}")
async def delete_automation(automation_id: str, request: Request, me: AppDevice) -> Response:
    """Gone with its runs; one gone already answers 204 too."""
    runner = automation_runner(request)
    if AUTOMATION_ID.fullmatch(automation_id) and runner.store.delete_automation(automation_id):
        log.info("Automation %s deleted by %s", automation_id, me.id)
    return no_content()


@router.post("/automations/{automation_id}/run")
async def run_automation(automation_id: str, request: Request, me: AppDevice) -> Response:
    """A run now, on the user's tap: paused or not, never tainted."""
    check_trusted(request, me)
    runner = automation_runner(request)
    run = await runner.run_now(_id(automation_id))
    if run is None:
        raise not_found("No such automation.")
    log.info("Automation %s run by hand by %s", automation_id, me.id)
    return respond(request, {"run": await run_json(runner, run)}, 202)


@router.post("/automations/{automation_id}/webhook-secret")
async def rotate_webhook_secret(automation_id: str, request: Request, me: AppDevice) -> Response:
    """A new secret, shown this once; the old one stops working at once."""
    check_trusted(request, me)
    runner = automation_runner(request)
    secret = runner.store.new_webhook_secret(_id(automation_id))
    if secret is None:
        raise not_found("No automation with a webhook here.")
    log.info("Automation %s got a new webhook secret from %s", automation_id, me.id)
    return respond(request, {"webhook_secret": secret})


# --- The webhook trigger -------------------------------------------------------------------


def _state(request: Request) -> tuple[BadSignatures, RateLimiter]:
    state = request.app.state
    if getattr(state, "hub_automation_bad_signatures", None) is None:
        state.hub_automation_bad_signatures = BadSignatures()
        state.hub_automation_calls = RateLimiter(WEBHOOK_CALLS, WEBHOOK_WINDOW_SECONDS)
    return state.hub_automation_bad_signatures, state.hub_automation_calls


def _unauthorized(counted: BadSignatures, address: str) -> HubError:
    counted.failed(address)
    log.warning("Automation webhook refused from %s", address)
    return HubError(401, "unauthorized", "The signature does not match the body.")


async def _raw_body(request: Request) -> bytes:
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > WEBHOOK_BODY_LIMIT:
        raise too_large(WEBHOOK_BODY_LIMIT)
    raw = bytearray()
    async for chunk in request.stream():
        raw += chunk
        if len(raw) > WEBHOOK_BODY_LIMIT:
            raise too_large(WEBHOOK_BODY_LIMIT)
    return bytes(raw)


def _event_id(request: Request, raw: bytes) -> str:
    """The caller's id of this event, else the body's digest: a repeat runs nothing."""
    for name in EVENT_ID_HEADERS:
        given = request.headers.get(name, "").strip()
        if given:
            if not EVENT_ID.fullmatch(given):
                raise invalid(name, "The event id is 1 to 200 letters, digits or . _ : # / @ -")
            return given
    return f"sha256:{hashlib.sha256(raw).hexdigest()[:32]}"


@router.post("/automations/{automation_id}/webhook")
async def automation_webhook(automation_id: str, request: Request) -> Response:
    """Starts the automation's run when the body is signed with its secret
    (``sha256=<hex>`` of HMAC-SHA256 in ``X-Lineup-Signature-256``, or GitHub's
    ``X-Hub-Signature-256``). The body is never parsed: only the event's id reaches the run."""
    runner = automation_runner(request)
    counted, calls = _state(request)
    address = _budget_key(_client(request))
    if wait := counted.wait(address):
        raise HubError(
            429, "rate_limited", "Too many bad signatures.", headers={"Retry-After": str(wait)}
        )
    if not AUTOMATION_ID.fullmatch(automation_id):
        raise _unauthorized(counted, address)
    if wait := calls.wait(automation_id):
        raise HubError(429, "rate_limited", "Too many calls.", headers={"Retry-After": str(wait)})
    header = next((request.headers[h] for h in SIGNATURE_HEADERS if h in request.headers), "")
    given = signature_digest(header)
    raw = await _raw_body(request)
    secret = runner.store.secret(automation_id)
    if given is None or not secret:
        raise _unauthorized(counted, address)
    expected = await run_in_threadpool(
        lambda: hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()
    )
    if not hmac.compare_digest(expected.encode(), given.encode()):
        raise _unauthorized(counted, address)
    automation = runner.store.get(automation_id)
    if automation is None:
        raise not_found("No such automation.")
    if not automation["enabled"]:
        raise HubError(409, "paused", "This automation is paused.")
    run = await runner.webhook(automation_id, _event_id(request, raw))
    if run is None:
        return respond(request, {"duplicate": True})
    return respond(request, {"run": await run_json(runner, run)}, 202)
