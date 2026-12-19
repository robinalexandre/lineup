"""Issue trackers the dev activity reads beside the code hosts (docs/dev-activity.md,
docs/hub-api.md §37): Linear and Jira Cloud, each with an account added from the app with a
token, the teams or projects followed on it, the issues of those, and a status changed from
the app.

Two files in ``HUB_DIR``, both readable by the agent's user only:

- ``trackers.json``: the accounts (provider, site, who it is, paused, actions allowed) and the
  teams or projects each follows. Served to the apps as it is.
- ``tracker-tokens.json``: the tokens, never served: an account says only ``has_token``.

An adapter (``Linear``, ``Jira``) turns what a tracker answers into one ``Issue`` shape, so the
routes (``hub_trackers``) never branch on an API. What a tracker holds was written by others:
titles and names are kept to plain text and cut before anything keeps them.
"""

from __future__ import annotations

import base64
import json
import logging
import re
import threading
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any, ClassVar

import httpx

from lineup_agent.hub_cache import write_atomically

log = logging.getLogger(__name__)

LIST_FILE = "trackers.json"
TOKENS_FILE = "tracker-tokens.json"
VERSION = 1
TIMEOUT = 20.0
PAGE = 100
ACCOUNTS_KEPT = 10
SCOPES_KEPT = 50
TITLE = 300
NAME = 100
DESCRIPTION = 4000
_ID = re.compile(r"[^a-z0-9.-]+")
_SITE = re.compile(r"[a-z0-9][a-z0-9-]{0,62}\.atlassian\.net")
_KEY = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,99}")
_REF = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,99}")
CATEGORIES = ("todo", "doing", "done", "other")
PRIORITIES = ("urgent", "high", "medium", "low", "none")


class TrackerDown(Exception):
    """The tracker did not answer, or not in a way it should (5xx, 429, a network error)."""


class TrackerRefused(Exception):
    """The tracker answered no: a token it does not accept, a project the token cannot see."""

    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status


def plain(value: Any, limit: int) -> str:
    """One line of plain text, cut: what a tracker's users wrote is never trusted markup."""
    if not isinstance(value, str):
        return ""
    text = re.sub(r"[\x00-\x1f\x7f\u2028\u2029]+", " ", value)
    text = re.sub(r"[<>]", "", text)
    return " ".join(text.split())[:limit]


def multiline(value: Any, limit: int) -> str:
    """Text of several lines, cut: control characters out, blank runs shortened. What an
    issue says about itself, handed on only as quoted data."""
    if not isinstance(value, str):
        return ""
    # Bounded before any pattern runs: a few times the limit is room for the blanks cut below.
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f\u2028\u2029]+", " ", value[: limit * 4])
    text = "\n".join(line.rstrip() for line in text.replace("\r", "").split("\n"))
    return re.sub(r"\n{3,}", "\n\n", text).strip()[:limit]


def adf_text(node: Any, limit: int) -> str:
    """The text of an Atlassian document (Jira's description), blocks on their own lines."""
    parts: list[str] = []
    left = [limit * 2]

    def add(text: str) -> None:
        text = text[: left[0]]
        left[0] -= len(text)
        parts.append(text)

    def walk(item: Any, level: int) -> None:
        if level > 20 or not isinstance(item, dict) or left[0] <= 0:
            return
        if item.get("type") == "text" and isinstance(item.get("text"), str):
            add(item["text"])
        elif item.get("type") == "hardBreak":
            add("\n")
        for child in item.get("content") or []:
            walk(child, level + 1)
        if item.get("type") in ("paragraph", "heading", "listItem", "codeBlock", "blockquote"):
            add("\n")

    walk(node, 0)
    return multiline("".join(parts), limit)


def stamp(value: Any) -> str:
    """An ISO moment as the apps read it (UTC, to the second); empty when it is not one."""
    if not isinstance(value, str):
        return ""
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return ""
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=UTC)
    return moment.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def valid_ref(value: Any) -> str:
    if not isinstance(value, str) or not _REF.fullmatch(value):
        raise ValueError("That is not an issue.")
    return value


def clean_site(value: Any) -> str:
    """A Jira Cloud site: ``acme`` or ``acme.atlassian.net`` (or the address of one)."""
    if not isinstance(value, str) or not value.strip():
        raise ValueError("site is required: your-company.atlassian.net.")
    text = value.strip().lower()
    text = re.sub(r"^https?://", "", text).split("/")[0]
    if "." not in text:
        text += ".atlassian.net"
    if not _SITE.fullmatch(text):
        raise ValueError("site is a Jira Cloud address: your-company.atlassian.net.")
    return text


@dataclass(frozen=True)
class Scope:
    """A team (Linear) or a project (Jira) that may be followed."""

    id: str
    key: str
    name: str

    def as_json(self) -> dict[str, str]:
        return {"id": self.id, "key": self.key, "name": self.name}


@dataclass(frozen=True)
class State:
    """A status an issue may move to."""

    id: str
    name: str
    category: str

    def as_json(self) -> dict[str, str]:
        return {"id": self.id, "name": self.name, "category": self.category}


@dataclass(frozen=True)
class Issue:
    ref: str
    key: str
    title: str
    url: str
    status: str
    category: str
    assignee: str
    priority: str
    priority_label: str
    updated: str
    scope: str

    def as_json(self, account: str) -> dict[str, Any]:
        return {
            "id": f"{account}/{self.ref}",
            "account": account,
            "ref": self.ref,
            "key": self.key,
            "title": self.title,
            "url": self.url,
            "status": self.status,
            "category": self.category,
            "assignee": self.assignee or None,
            "priority": self.priority,
            "priority_label": self.priority_label or None,
            "updated": self.updated or None,
            "scope": self.scope,
        }


def account_id(kind: str, host: str) -> str:
    return _ID.sub("-", f"{kind}-{host}".lower()).strip("-")[:80]


class Tracker:
    """One issue tracker. ``kind`` names it in the API."""

    kind: ClassVar[str] = ""
    label: ClassVar[str] = ""
    default_host: ClassVar[str] = ""
    scope_word: ClassVar[str] = ""
    needs_site: ClassVar[bool] = False
    needs_email: ClassVar[bool] = False
    pat_url: ClassVar[str] = ""

    def __init__(
        self, http: httpx.AsyncClient, host: str = "", token: str = "", email: str = ""
    ) -> None:
        self.http = http
        self.host = host or self.default_host
        self.token = token
        self.email = email

    @classmethod
    def describe(cls) -> dict[str, Any]:
        return {
            "kind": cls.kind,
            "label": cls.label,
            "default_host": cls.default_host,
            "scope_word": cls.scope_word,
            "needs_site": cls.needs_site,
            "needs_email": cls.needs_email,
            "token_url": cls.pat_url,
        }

    def headers(self) -> dict[str, str]:
        raise NotImplementedError

    async def call(self, method: str, url: str, *, body: Any = None) -> Any:
        try:
            resp = await self.http.request(
                method,
                url,
                json=body,
                headers={"Accept": "application/json", **self.headers()},
                timeout=TIMEOUT,
                follow_redirects=False,
            )
        except httpx.HTTPError as exc:
            raise TrackerDown(f"{self.label} unavailable: {type(exc).__name__}") from exc
        if resp.status_code >= 500 or resp.status_code == 429:
            raise TrackerDown(f"{self.label} HTTP {resp.status_code}")
        if 300 <= resp.status_code < 400:
            raise TrackerRefused(401, f"{self.label} did not accept the token.")
        if resp.is_error and not (self.kind == "linear" and resp.status_code == 400):
            raise TrackerRefused(resp.status_code, f"{self.label} HTTP {resp.status_code}")
        try:
            return resp.json() if resp.content.strip() else {}
        except ValueError as exc:
            if resp.is_error:
                raise TrackerRefused(
                    resp.status_code, f"{self.label} HTTP {resp.status_code}"
                ) from exc
            raise TrackerDown(f"{self.label} answered oddly.") from exc

    async def whoami(self) -> str:
        raise NotImplementedError

    async def scopes(self) -> list[Scope]:
        raise NotImplementedError

    async def issues(self, scopes: list[str]) -> list[Issue]:
        raise NotImplementedError

    async def states(self, ref: str) -> list[State]:
        raise NotImplementedError

    async def set_status(self, ref: str, state: str) -> Issue | None:
        raise NotImplementedError

    async def read(self, ref: str, text: bool = True) -> tuple[Issue, str]:
        """One issue as it is now, with its description (third-party text, cut) unless
        ``text`` is off, when it is empty and not asked of the tracker."""
        raise NotImplementedError


# --- Linear ----------------------------------------------------------------------------------

LINEAR_API = "https://api.linear.app/graphql"
LINEAR_CATEGORY = {
    "backlog": "todo",
    "unstarted": "todo",
    "triage": "todo",
    "started": "doing",
    "completed": "done",
    "canceled": "done",
}
LINEAR_PRIORITY = {1: "urgent", 2: "high", 3: "medium", 4: "low"}
LINEAR_ISSUE = """
  id identifier title url priority priorityLabel updatedAt
  state { id name type }
  assignee { name displayName }
  team { id key }
"""


class Linear(Tracker):
    kind = "linear"
    label = "Linear"
    default_host = "linear.app"
    scope_word = "team"
    pat_url = "https://linear.app/settings/account/security"

    def headers(self) -> dict[str, str]:
        # A personal API key goes as it is, an OAuth token as a bearer.
        token = self.token
        return {"Authorization": token if token.startswith("lin_api_") else f"Bearer {token}"}

    async def graphql(self, query: str, variables: dict[str, Any] | None = None) -> dict[str, Any]:
        found = await self.call(
            "POST", LINEAR_API, body={"query": query, "variables": variables or {}}
        )
        if not isinstance(found, dict):
            raise TrackerDown("Linear answered oddly.")
        errors = found.get("errors")
        if isinstance(errors, list) and errors:
            first = errors[0] if isinstance(errors[0], dict) else {}
            kind = (first.get("extensions") or {}).get("type") if isinstance(first, dict) else ""
            if kind in ("authentication error", "AUTHENTICATION_ERROR") or "uthenticat" in str(
                kind
            ):
                raise TrackerRefused(401, "Linear did not accept the token.")
            raise TrackerRefused(400, f"Linear: {plain(first.get('message'), 200)}")
        data = found.get("data")
        if not isinstance(data, dict):
            raise TrackerDown("Linear answered oddly.")
        return data

    async def whoami(self) -> str:
        data = await self.graphql("query { viewer { name email } }")
        viewer = data.get("viewer")
        if not isinstance(viewer, dict):
            raise TrackerRefused(401, "Linear did not accept the token.")
        return plain(viewer.get("name") or viewer.get("email"), NAME)

    async def scopes(self) -> list[Scope]:
        data = await self.graphql(f"query {{ teams(first: {PAGE}) {{ nodes {{ id key name }} }} }}")
        return [
            Scope(plain(t["id"], 80), plain(t.get("key"), 20), plain(t.get("name"), NAME))
            for t in _nodes(data.get("teams"))
            if isinstance(t.get("id"), str)
        ]

    async def issues(self, scopes: list[str]) -> list[Issue]:
        if not scopes:
            return []
        data = await self.graphql(
            "query($teams: [ID!]) { issues(first: " + str(PAGE) + ", orderBy: updatedAt, filter: {"
            " team: { id: { in: $teams } },"
            ' state: { type: { nin: ["completed", "canceled"] } } }) { nodes { '
            + LINEAR_ISSUE
            + " } } }",
            {"teams": scopes},
        )
        return [i for i in map(linear_issue, _nodes(data.get("issues"))) if i is not None]

    async def states(self, ref: str) -> list[State]:
        data = await self.graphql(
            "query($id: String!) { issue(id: $id) { team { states { nodes { id name type } } } } }",
            {"id": ref},
        )
        issue = data.get("issue")
        team = issue.get("team") if isinstance(issue, dict) else None
        if not isinstance(team, dict):
            raise TrackerRefused(404, "Linear has no such issue.")
        found = [
            State(
                plain(s["id"], 80),
                plain(s.get("name"), NAME),
                LINEAR_CATEGORY.get(str(s.get("type")), "other"),
            )
            for s in _nodes(team.get("states"))
            if isinstance(s.get("id"), str)
        ]
        order = {c: i for i, c in enumerate(CATEGORIES)}
        return sorted(found, key=lambda s: order[s.category])

    async def set_status(self, ref: str, state: str) -> Issue | None:
        data = await self.graphql(
            "mutation($id: String!, $state: String!) { issueUpdate(id: $id,"
            " input: { stateId: $state }) { success issue { " + LINEAR_ISSUE + " } } }",
            {"id": ref, "state": state},
        )
        done = data.get("issueUpdate")
        if not isinstance(done, dict) or not done.get("success"):
            raise TrackerRefused(400, "Linear did not change the status.")
        issue = done.get("issue")
        return linear_issue(issue) if isinstance(issue, dict) else None

    async def read(self, ref: str, text: bool = True) -> tuple[Issue, str]:
        data = await self.graphql(
            "query($id: String!) { issue(id: $id) { "
            + ("description " if text else "")
            + LINEAR_ISSUE
            + " } }",
            {"id": ref},
        )
        row = data.get("issue")
        found = linear_issue(row) if isinstance(row, dict) else None
        if found is None or not isinstance(row, dict):
            raise TrackerRefused(404, "Linear has no such issue.")
        return found, multiline(row.get("description"), DESCRIPTION) if text else ""


def _nodes(value: Any) -> list[dict[str, Any]]:
    nodes = value.get("nodes") if isinstance(value, dict) else None
    return [n for n in nodes if isinstance(n, dict)] if isinstance(nodes, list) else []


def linear_issue(row: dict[str, Any]) -> Issue | None:
    ref, key, url = row.get("id"), row.get("identifier"), row.get("url")
    if not (isinstance(ref, str) and isinstance(key, str) and isinstance(url, str)):
        return None
    if not _REF.fullmatch(ref) or not url.startswith("https://linear.app/"):
        return None
    state = row.get("state") if isinstance(row.get("state"), dict) else {}
    who = row.get("assignee") if isinstance(row.get("assignee"), dict) else {}
    team = row.get("team") if isinstance(row.get("team"), dict) else {}
    number = row.get("priority")
    return Issue(
        ref=ref,
        key=plain(key, 40),
        title=plain(row.get("title"), TITLE),
        url=url,
        status=plain(state.get("name"), NAME),
        category=LINEAR_CATEGORY.get(str(state.get("type")), "other"),
        assignee=plain(who.get("displayName") or who.get("name"), NAME),
        priority=LINEAR_PRIORITY.get(number, "none") if isinstance(number, int) else "none",
        priority_label=plain(row.get("priorityLabel"), 40) if number else "",
        updated=stamp(row.get("updatedAt")),
        scope=plain(team.get("id"), 80),
    )


# --- Jira Cloud ------------------------------------------------------------------------------

JIRA_CATEGORY = {"new": "todo", "indeterminate": "doing", "done": "done"}
JIRA_PRIORITY = {
    "highest": "urgent",
    "high": "high",
    "medium": "medium",
    "low": "low",
    "lowest": "low",
}
JIRA_FIELDS = "summary,status,assignee,priority,updated,project"


class Jira(Tracker):
    kind = "jira"
    label = "Jira"
    default_host = ""
    scope_word = "project"
    needs_site = True
    needs_email = True
    pat_url = "https://id.atlassian.com/manage-profile/security/api-tokens"

    def headers(self) -> dict[str, str]:
        pair = base64.b64encode(f"{self.email}:{self.token}".encode()).decode()
        return {"Authorization": f"Basic {pair}"}

    @property
    def api(self) -> str:
        return f"https://{self.host}/rest/api/3"

    async def whoami(self) -> str:
        found = await self.call("GET", f"{self.api}/myself")
        if not isinstance(found, dict) or not found.get("accountId"):
            raise TrackerRefused(401, "Jira did not accept the token.")
        return plain(found.get("displayName") or found.get("emailAddress"), NAME)

    async def scopes(self) -> list[Scope]:
        found = await self.call("GET", f"{self.api}/project/search?maxResults={PAGE}&orderBy=name")
        rows = found.get("values") if isinstance(found, dict) else None
        return [
            Scope(plain(p["key"], 40), plain(p["key"], 40), plain(p.get("name"), NAME))
            for p in rows or []
            if isinstance(p, dict) and isinstance(p.get("key"), str) and _KEY.fullmatch(p["key"])
        ]

    async def issues(self, scopes: list[str]) -> list[Issue]:
        keys = [k for k in scopes if _KEY.fullmatch(k)]
        if not keys:
            return []
        jql = (
            f"project in ({','.join(json.dumps(k) for k in keys)})"
            " AND statusCategory != Done ORDER BY updated DESC"
        )
        query = httpx.QueryParams({"jql": jql, "fields": JIRA_FIELDS, "maxResults": PAGE})
        found = await self.call("GET", f"{self.api}/search/jql?{query}")
        rows = found.get("issues") if isinstance(found, dict) else None
        issues = (self.issue(r) for r in rows or [] if isinstance(r, dict))
        return [i for i in issues if i is not None]

    def issue(self, row: dict[str, Any]) -> Issue | None:
        key = row.get("key")
        if not isinstance(key, str) or not _REF.fullmatch(key):
            return None
        fields = row.get("fields") if isinstance(row.get("fields"), dict) else {}
        status = fields.get("status") if isinstance(fields.get("status"), dict) else {}
        category = (
            status.get("statusCategory") if isinstance(status.get("statusCategory"), dict) else {}
        )
        who = fields.get("assignee") if isinstance(fields.get("assignee"), dict) else {}
        priority = fields.get("priority") if isinstance(fields.get("priority"), dict) else {}
        project = fields.get("project") if isinstance(fields.get("project"), dict) else {}
        label = plain(priority.get("name"), 40)
        return Issue(
            ref=key,
            key=key,
            title=plain(fields.get("summary"), TITLE),
            url=f"https://{self.host}/browse/{key}",
            status=plain(status.get("name"), NAME),
            category=JIRA_CATEGORY.get(str(category.get("key")), "other"),
            assignee=plain(who.get("displayName"), NAME),
            priority=JIRA_PRIORITY.get(label.lower(), "none"),
            priority_label=label,
            updated=stamp(_jira_time(fields.get("updated"))),
            scope=plain(project.get("key") or key.rsplit("-", 1)[0], 40),
        )

    async def states(self, ref: str) -> list[State]:
        found = await self.call("GET", f"{self.api}/issue/{ref}/transitions")
        rows = found.get("transitions") if isinstance(found, dict) else None
        out = []
        for row in rows or []:
            if not isinstance(row, dict) or not isinstance(row.get("id"), str):
                continue
            to = row.get("to") if isinstance(row.get("to"), dict) else {}
            category = (
                to.get("statusCategory") if isinstance(to.get("statusCategory"), dict) else {}
            )
            out.append(
                State(
                    plain(row["id"], 40),
                    plain(to.get("name") or row.get("name"), NAME),
                    JIRA_CATEGORY.get(str(category.get("key")), "other"),
                )
            )
        return out

    async def set_status(self, ref: str, state: str) -> Issue | None:
        await self.call(
            "POST", f"{self.api}/issue/{ref}/transitions", body={"transition": {"id": state}}
        )
        found = await self.call("GET", f"{self.api}/issue/{ref}?fields={JIRA_FIELDS}")
        return self.issue(found) if isinstance(found, dict) else None

    async def read(self, ref: str, text: bool = True) -> tuple[Issue, str]:
        fields_asked = JIRA_FIELDS + (",description" if text else "")
        found = await self.call("GET", f"{self.api}/issue/{ref}?fields={fields_asked}")
        issue = self.issue(found) if isinstance(found, dict) else None
        if issue is None or not isinstance(found, dict):
            raise TrackerRefused(404, "Jira has no such issue.")
        if not text:
            return issue, ""
        fields = found.get("fields")
        description = fields.get("description") if isinstance(fields, dict) else None
        if isinstance(description, str):
            return issue, multiline(description, DESCRIPTION)
        return issue, adf_text(description, DESCRIPTION)


def _jira_time(value: Any) -> Any:
    """Jira's ``2026-12-01T10:00:00.000+0100``: an offset without its colon."""
    if isinstance(value, str):
        return re.sub(r"([+-]\d\d)(\d\d)$", r"\1:\2", value)
    return value


TRACKERS: dict[str, type[Tracker]] = {Linear.kind: Linear, Jira.kind: Jira}


def tracker(kind: str, http: httpx.AsyncClient, host: str, token: str, email: str = "") -> Tracker:
    return TRACKERS[kind](http, host, token, email)


# --- The store -------------------------------------------------------------------------------


def utcnow() -> datetime:
    return datetime.now(UTC)


class TrackerStore:
    def __init__(self, folder: Path | str, clock: Callable[[], datetime] = utcnow) -> None:
        self.folder = Path(folder)
        self._clock = clock
        self._lock = threading.RLock()
        self.accounts: list[dict[str, Any]] = []
        self._tokens: dict[str, str] = {}

    def load(self) -> None:
        listed = _read(self.folder / LIST_FILE)
        if listed.get("version") == VERSION:
            self.accounts = [a for a in listed.get("accounts", []) if _is_account(a)]
        found = _read(self.folder / TOKENS_FILE).get("tokens")
        self._tokens = (
            {k: v for k, v in found.items() if isinstance(v, str)}
            if isinstance(found, dict)
            else {}
        )

    def save(self) -> None:
        with self._lock:
            write_atomically(
                self.folder / LIST_FILE, {"version": VERSION, "accounts": self.accounts}
            )
            write_atomically(
                self.folder / TOKENS_FILE, {"version": VERSION, "tokens": self._tokens}
            )

    def account(self, ident: str) -> dict[str, Any] | None:
        return next((a for a in self.accounts if a["id"] == ident), None)

    def token(self, ident: str) -> str:
        return self._tokens.get(ident, "")

    def has_token(self, ident: str) -> bool:
        return bool(self._tokens.get(ident))

    def add_account(
        self, kind: str, *, host: str, email: str, login: str, token: str, write: bool
    ) -> dict[str, Any]:
        with self._lock:
            ident = account_id(kind, host)
            if self.account(ident) is not None:
                raise KeyError(ident)
            if len(self.accounts) >= ACCOUNTS_KEPT:
                raise OverflowError(f"At most {ACCOUNTS_KEPT} tracker accounts.")
            label = TRACKERS[kind].label + (f" ({host})" if kind == "jira" else "")
            account = {
                "id": ident,
                "provider": kind,
                "host": host,
                "email": email,
                "label": label,
                "login": login,
                "paused": False,
                "write": write,
                "scopes": [],
                "error": "",
                "added": self._clock().strftime("%Y-%m-%dT%H:%M:%SZ"),
            }
            self.accounts.append(account)
            self._tokens[ident] = token
            self.save()
            return account

    def update_account(self, ident: str, **changes: Any) -> dict[str, Any]:
        with self._lock:
            account = self.account(ident)
            if account is None:
                raise KeyError(ident)
            account.update({k: v for k, v in changes.items() if v is not None})
            self.save()
            return account

    def set_token(self, ident: str, token: str) -> None:
        with self._lock:
            self._tokens[ident] = token
            self.save()

    def set_followed(self, ident: str, scopes: list[Scope]) -> dict[str, Any]:
        return self.update_account(ident, scopes=[s.as_json() for s in scopes[:SCOPES_KEPT]])

    def remove_account(self, ident: str) -> None:
        with self._lock:
            self.accounts = [a for a in self.accounts if a["id"] != ident]
            self._tokens.pop(ident, None)
            self.save()

    def account_json(self, account: dict[str, Any]) -> dict[str, Any]:
        return {
            "id": account["id"],
            "provider": account["provider"],
            "host": account["host"],
            "email": account.get("email") or None,
            "label": account["label"],
            "login": account.get("login") or None,
            "has_token": self.has_token(account["id"]),
            "paused": bool(account.get("paused")),
            "write": bool(account.get("write")),
            "scopes": list(account.get("scopes", [])),
            "error": account.get("error") or None,
            "added": account.get("added") or None,
        }


def _read(file: Path) -> dict[str, Any]:
    try:
        found = json.loads(file.read_text())
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as exc:
        log.warning("the hub's %s is unreadable (%s): starting empty", file.name, exc)
        return {}
    return found if isinstance(found, dict) else {}


def _is_account(entry: Any) -> bool:
    return (
        isinstance(entry, dict)
        and all(isinstance(entry.get(k), str) for k in ("id", "provider", "host", "label"))
        and entry["provider"] in TRACKERS
        and isinstance(entry.get("scopes", []), list)
    )
