"""Writes the JSON fixtures of HubKit (one per API response, docs/hub-api.md) by running
the real Hub routes of lineup on synthetic data with a frozen clock, so every
field, null and ordering is the server's own.

Run it from an lineup checkout that holds the backend
(``src/lineup_agent/hub*.py`` and its ``tests``), with the project's virtualenv:

    .venv/bin/python apple/Packages/HubKit/Tests/Fixtures/make_fixtures.py \
        apple/Packages/HubKit/Tests/Fixtures

The JSON goes to ``responses/``, the guide images and meal photos the fixtures name to
``images/`` and ``meal-photos/``, as ``MockHubClient`` serves them.

It reuses the backend's test doubles (a fake GitHub holding the config repo, the fake
GitHub REST API of ``tests/test_hub_github.py`` for the host actions, the shapes of the
pr-watch samples of ``tests/samples/pr_watch``, rewritten with realistic titles). The data
is invented: no real note, PR or session. The clock is 2026-11-26 14:30 UTC (15:30 in
Paris, a Thursday). A second, empty world gives the empty answers.

The fixtures of autonomy, chat, followups, kb, location, main-channels, sentinel, portrait
and dreams are written by hand (kb-graph by make_kb_fixtures.py): this script leaves them
as they are.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import io
import json
import random
import re
import secrets
import shutil
import sys
import tempfile
from datetime import UTC, datetime, timedelta
from pathlib import Path
from types import SimpleNamespace
from zoneinfo import ZoneInfo

ROOT = Path.cwd()
sys.path[:0] = [str(ROOT), str(ROOT / "src")]

import httpx  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402
from pydantic import SecretStr  # noqa: E402

# Loaded first, as the app and the tests do: hub_cache imported first reaches hub_location
# through the tools package while hub_cache is still half loaded.
import lineup_agent.tools  # noqa: E402, F401
from lineup_agent import guides as guides_module  # noqa: E402
from lineup_agent import (  # noqa: E402
    hub_assistant,
    hub_dev,
    hub_notes,
    hub_overview,
    hub_prs,
    hub_push,
)
from lineup_agent import meals as meals_module  # noqa: E402
from lineup_agent.guides import GuideStore, validate_guide  # noqa: E402
from lineup_agent.hub import install, open_hub  # noqa: E402
from lineup_agent.hub_assistant import AssistantRequests  # noqa: E402
from lineup_agent.hub_assistant import router as assistant_router  # noqa: E402
from lineup_agent.hub_cache import HubCache  # noqa: E402
from lineup_agent.hub_cache import router as cache_router  # noqa: E402
from lineup_agent.hub_dev import PrSnapshot, open_dev  # noqa: E402
from lineup_agent.hub_dev import router as dev_router  # noqa: E402
from lineup_agent.hub_github import GitHubHost, HubGitHub, pull_ref  # noqa: E402
from lineup_agent.hub_github import router as github_router  # noqa: E402
from lineup_agent.hub_guides import router as guides_router  # noqa: E402
from lineup_agent.hub_meals import router as meals_router  # noqa: E402
from lineup_agent.hub_notes import router as notes_router  # noqa: E402
from lineup_agent.hub_overview import router as overview_router  # noqa: E402
from lineup_agent.hub_push import router as push_router  # noqa: E402
from lineup_agent.hub_sessions import SessionStore  # noqa: E402
from lineup_agent.hub_sessions import router as sessions_router  # noqa: E402
from lineup_agent.hub_signing import HandoffKey  # noqa: E402
from lineup_agent.hub_space import SpaceSettings  # noqa: E402
from lineup_agent.hub_space import router as space_router  # noqa: E402
from lineup_agent.meals import MealStore  # noqa: E402
from lineup_agent.tools.assistant_notes import NotesRepo  # noqa: E402
from tests.test_hub_cache import CRYPT  # noqa: E402
from tests.test_hub_dev import DATA, Repo, sample_files  # noqa: E402
from tests.test_hub_github import FakeHost  # noqa: E402

BASE = "/hub/v1"
NOW = datetime(2026, 11, 26, 14, 30, tzinfo=UTC)
PARIS = ZoneInfo("Europe/Paris")
AGENT_TOKEN = "fixture-agent-token"  # noqa: S105 - the test server's own token
# The user of these fixtures made their coding work Pro (HUB_PRO_KINDS).
PRO_KINDS = ["pr", "review", "build", "issue", "session", "handoff"]


# --- A frozen, reproducible world --------------------------------------------------------


class Frozen(datetime):
    @classmethod
    def now(cls, tz=None):
        return NOW.astimezone(tz) if tz else NOW.replace(tzinfo=None)


# Moved forward for the stale answers, generated last.
SHIFT = [timedelta(0)]


def clock() -> datetime:
    return NOW + SHIFT[0]


# Seeded so ids, codes and tokens come out the same on every run.
_random = random.Random(20261126)  # noqa: S311


def _hex(nbytes: int | None = 16) -> str:
    return "".join(_random.choice("0123456789abcdef") for _ in range(2 * (nbytes or 16)))


def _urlsafe(nbytes: int | None = 32) -> str:
    alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    return "".join(_random.choice(alphabet) for _ in range(int((nbytes or 32) * 4 / 3) + 1))


def freeze() -> None:
    secrets.token_hex = _hex
    secrets.token_urlsafe = _urlsafe
    secrets.choice = _random.choice
    guides_module.datetime = Frozen
    meals_module.datetime = Frozen
    hub_assistant.datetime = Frozen
    hub_dev.utcnow = clock
    hub_notes.current_time = lambda zone: clock().astimezone(zone)


# --- The config repo ---------------------------------------------------------------------


def note(body: str = "", **fields: str) -> str:
    head = "".join(f"{key.rstrip('_')}: {value}\n" for key, value in fields.items())
    return f"---\n{head}---\n\n{body}"


HANDOFF_BODY = """## Goal
Import the November bank statements without shifting the dates by one day.

## Where it stands
The parser reads the CSV; dates are parsed as UTC and land on the previous day.

## Next steps
- Parse the dates in Europe/Paris.
- Add a test with a statement exported at 23:30.
"""

RUN_REPORT = """

## Run on windows (2026-11-26 15:05)
The tests pass with the dates in Europe/Paris. One question before pushing:

- Should the old statements be imported again, or only the new ones?
"""

NOTES = {
    # Reminders
    "reminders/2026-11-20-appeler-le-comptable.md": note(
        "Le bilan de l'année et la TVA de novembre.",
        title="Appeler le comptable",
        on="2026-11-26 09:00",
    ),
    "reminders/2026-11-01-vitamines.md": note(
        "", title="Prendre les vitamines", on="2026-11-01", every="day", times="08:00, 20:00"
    ),
    "reminders/2026-11-03-arroser-les-plantes.md": note(
        "Le ficus du salon a besoin de moins d'eau en hiver.",
        title="Arroser les plantes",
        on="2026-11-03",
        every="monday, thursday",
    ),
    "reminders/2026-11-24-sortir-les-poubelles.md": note(
        "", title="Sortir les poubelles", on="2026-11-26 19:30"
    ),
    "reminders/2026-11-02-point-equipe.md": note(
        "Relire les PR de la veille avant le point.",
        title="Préparer le point d'équipe",
        on="2026-11-02 09:15",
        every="weekday",
        where="dev/shop-api",
        done="2026-11-26",
        space="pro",
    ),
    "reminders/2026-11-25-point-work.md": note(
        "Ordre du jour : migration des pipelines.",
        title="Point mensuel travail",
        on="2026-12-01 10:00",
        group="Travail",
        space="pro",
    ),
    "reminders/2026-11-22-assurance-auto.md": note(
        "Comparer avec deux autres devis.",
        title="Renouveler l'assurance auto",
        on="2026-12-05",
        until="2026-12-12",
        group="Maison",
    ),
    "reminders/2026-11-26-xcode.md": note(
        "",
        title="Installer la mise à jour de Xcode",
        on="2026-11-28 18:00",
        machine="mac",
        space="pro",
    ),
    "reminders/2026-11-04-releve-compteurs.md": note(
        "", title="Relever les compteurs", on="2026-11-04", every="month", group="Maison"
    ),
    "reminders/2026-11-10-controle-technique.md": note(
        "", title="Réserver le contrôle technique", on="2026-11-10", until="2026-11-20"
    ),
    "reminders/past/2026-11-18-dossier-banque.md": note(
        "",
        title="Envoyer le dossier à la banque",
        on="2026-11-24 10:00",
        closed="2026-11-24 17:02",
    ),
    # Handoffs
    "handoffs/2026-11-26-fix-the-importer.md": note(
        HANDOFF_BODY + RUN_REPORT,
        title="Fix the statement importer",
        from_="mac",
        date="2026-11-26 10:00",
        repo="acme/widgets",
        branch="fix/importer/paris-dates",
        for_="windows",
        run="now",
        scope="edit",
        status="needs-you",
        run_by="windows",
        started="2026-11-26 14:40",
        ended="2026-11-26 15:05",
    ),
    "handoffs/2026-11-26-upgrade-deps.md": note(
        "## Goal\nUpgrade the test dependencies and keep CI green.\n",
        title="Mettre à jour les dépendances de test",
        from_="mac",
        date="2026-11-26 13:10",
        repo="acme/widgets",
        branch="chore/deps/test-tools",
        for_="windows",
        run="now",
        scope="push",
        status="running",
        run_by="windows",
        started="2026-11-26 15:20",
    ),
    "handoffs/2026-11-26-flaky-e2e.md": note(
        "## Goal\nFind why the checkout end-to-end test fails one run in three.\n\n"
        "## Run on windows (2026-11-26 12:40)\nFailed: the test database container did not "
        "start (`port 5432 already in use`). Nothing was changed.\n",
        title="Stabiliser le test e2e du paiement",
        from_="mac",
        date="2026-11-26 11:30",
        repo="contoso/shop-api",
        branch="test/checkout/flaky-e2e",
        for_="windows",
        run="now",
        scope="edit",
        status="failed",
        run_by="windows",
        started="2026-11-26 12:05",
        ended="2026-11-26 12:40",
        signed_by="mac",
        signature="ed25519:fixture-signature",
    ),
    "handoffs/2026-11-25-payments-review.md": note(
        "## Goal\nFinish the review of the refunds module.\n\n"
        "## Where it stands\nThe happy path is read; the partial refunds are not.\n\n"
        "## Next steps\n- Read `refunds/partial.py`.\n- Answer Jane's question on rounding.\n",
        title="Continuer la revue des remboursements",
        from_="windows",
        date="2026-11-25 18:40",
        repo="contoso/shop-api",
        branch="feat/payments/refunds",
    ),
    "handoffs/2026-11-25-ops-notes.md": note(
        "## Goal\nWrite the operator notes.\n\n## Run on windows (2026-11-25 22:10)\nDone: "
        "`docs/operations.md` is written and pushed.\n",
        title="Rédiger la doc d'exploitation",
        from_="mac",
        date="2026-11-25 21:00",
        repo="acme/widgets",
        run="now",
        scope="push",
        status="done",
        run_by="windows",
        started="2026-11-25 21:30",
        ended="2026-11-25 22:10",
    ),
    "handoffs/2026-11-26-nightly-cleanup.md": note(
        "## Goal\nDelete the merged branches of last month.\n",
        title="Nettoyer les branches fusionnées",
        from_="mac",
        date="2026-11-26 12:00",
        repo="acme/widgets",
        for_="windows",
        run="2026-11-27 08:00",
        scope="push",
    ),
    "handoffs/2026-11-24-salon-ideas.md": note(
        "## Goal\nNoter les idées pour le salon.\n\n## Next steps\n- Mesurer le mur.\n",
        title="Idées pour le salon",
        from_="iphone",
        date="2026-11-24 20:15",
        space="perso",
    ),
    "handoffs/done/2026-11-20-release-notes.md": note(
        "## Goal\nWrite the release notes of 2.4.\n",
        title="Write the 2.4 release notes",
        from_="windows",
        date="2026-11-20 09:00",
        repo="acme/widgets",
        closed="2026-11-21 11:30",
    ),
    "handoffs/done/2026-11-19-old-spike.md": note(
        "## Goal\nTry the new cache.\n",
        title="Essai du nouveau cache",
        from_="mac",
        date="2026-11-19 16:00",
        closed="2026-11-20 09:00",
        canceled="yes",
    ),
}

TASKS = {
    "assistant/tasks/2026-11-01-briefing.md": note(
        "Météo, agenda, colis et rappels du jour.",
        title="Briefing du matin",
        on="2026-11-01 08:00",
        every="day",
        digest="yes",
    ),
    "assistant/tasks/2026-11-01-meteo.md": note(
        "La météo de la journée.", title="Météo du jour", on="2026-11-01 08:00", every="day"
    ),
    "assistant/tasks/2026-11-01-colis.md": note(
        "Suivre les colis en cours.", title="Colis en attente", on="2026-11-01 08:00", every="day"
    ),
    "assistant/tasks/2026-11-02-veille.md": note(
        "Veille React, Swift et outils de code.",
        title="Veille techno",
        on="2026-11-02 07:30",
        every="monday",
        space="pro",
    ),
    "assistant/tasks/2026-11-26-gateau.md": note(
        "Chez le pâtissier du quartier.",
        title="Commander le gâteau d'anniversaire",
        on="2026-11-26 18:00",
    ),
    "assistant/tasks/2026-11-01-journal.md": note(
        "Résumer la journée.", title="Bilan du soir", on="2026-11-01 21:30", every="day"
    ),
    "assistant/tasks/past/2026-11-15-impots.md": note(
        "", title="Vérifier l'avis d'impôt", on="2026-11-15 09:00", closed="2026-11-15 09:02"
    ),
}


# A note without front matter: its title is its file name. Added once the lists are read,
# so the main fixtures show only well-formed reminders.
PLAIN_REMINDER = ("reminders/acheter-du-lait.md", "Acheter du lait et des œufs.\n")


# --- pr-watch's records, with realistic titles -------------------------------------------

# The backend's pr-watch samples cover every state; their words are test words. Each one
# below is replaced wherever it appears (records, lists, the shared snapshot).
PR_WORDS = {
    # widgets (GitHub)
    "fix(deps): bump foo": "fix(importer): read the statement dates in Europe/Paris",
    "fix/deps/bump-foo": "fix/importer/paris-dates",
    "feat: use foo": "feat(importer): show the statement day in the list",
    "feat/use-foo": "feat/importer/statement-day",
    "docs: readme": "docs: document the CSV import formats",
    "docs/readme": "docs/import-formats",
    "refactor: split": "refactor(pricing): split the discount rules",
    "refactor/split": "refactor/pricing/discount-rules",
    "feat: big one": "feat(dashboard): drag the cards to reorder them",
    "feat/big": "feat/dashboard/reorder-cards",
    "chore: tidy": "chore(settings): remove the legacy preferences screen",
    "chore: tidy (old)": "chore(settings): remove the legacy preferences screen",
    "chore/tidy": "chore/settings/legacy-preferences",
    "fix: typo": "fix(onboarding): typo on the welcome screen",
    "fix/typo": "fix/onboarding/welcome-typo",
    "feat: first": "feat(importer): import the Boursorama statements",
    "feat/first": "feat/importer/boursorama",
    # gadgets (GitHub), review requests
    "feat: gizmo": "feat(dials): haptic feedback when a dial snaps",
    "old github request": "fix(dials): clamp the value on release",
    # shop-api (Azure DevOps)
    "Feature/77 orders": "Paginate the order history",
    "feature/orders": "feature/order-history-pages",
    "Feature/78 basket": "Keep the basket across sessions",
    "feature/basket": "feature/persistent-basket",
    "Feature/79 search": "Search the products by reference",
    "feature/search": "feature/search-by-reference",
    "Feature/80 export": "Export the orders as CSV",
    "feature/export": "feature/orders-csv-export",
    "Feature/81 cart": "Apply promo codes in the cart",
    "Feature/70 old": "Remove the legacy checkout flag",
    # Issues
    "Crash on start": "Crash on start when the statements folder is empty",
    "Docs": "Document the CSV columns of the export",
    "Dismissed": "Dark mode for the export dialog",
    # Comments and the lines that quote them
    "please rename this": "Could you rename parse_day to parse_local_day?",
    "new comment by jane on src/a.py: please rename this": (
        "new comment by jane on src/importer/statements.py: "
        "Could you rename parse_day to parse_local_day?"
    ),
    "src/a.py": "src/importer/statements.py",
    "done": "Renamed, thanks.",
    "LGTM\nnice": "LGTM, nice catch on the 23:30 case.\nShip it once CI is green.",
    "Looks good": "Looks good to me.",
    "One more thing": "One more thing: the search should ignore accents.",
    "ok": "Fixed in the last commit.",
    "still\nbroken": "Still crashing on 2.4.1\nwith an empty folder.",
    "older": "Same here on macOS.",
    "/src/search.ts": "/src/search/reference.ts",
    # Pipelines
    "CI": "Tests",
    "deploy": "Deploy shop-api",
    # The user's own notes
    "after the release": "après la mise en production",
    "waiting for a decision": "en attente de la décision produit",
    "known": "connu, ticket ouvert",
}
# Words that are pr-watch's own vocabulary, kept as they are wherever they appear.
PR_KEEP = {"waiting", "status"}

PR_DESCRIPTIONS = {
    "https://github.com/acme/widgets/pull/412": (
        "The statement dates were parsed as UTC, so a statement exported at 23:30 landed on "
        "the previous day. They are now read in Europe/Paris, with a test at 23:30."
    ),
    "https://github.com/acme/widgets/pull/433": (
        "Adds a CSV export of the imported statements, one file per account."
    ),
    "https://dev.azure.com/contoso/Shop/_git/shop-api/pullrequest/77": (
        "The order history loads 50 orders at a time instead of all of them."
    ),
}

BUILD_COMMITS = {
    "https://dev.azure.com/contoso/Shop/_build/results?buildId=101": "Paginate the order history",
    "https://dev.azure.com/contoso/Shop/_build/results?buildId=100": (
        "Keep the basket across sessions"
    ),
    "https://dev.azure.com/contoso/Shop/_build/results?buildId=99": "Bump the payment SDK to 5.2",
    "https://dev.azure.com/contoso/Shop/_build/results?buildId=90": "Add the refunds migration",
    "https://dev.azure.com/contoso/Shop/_build/results?buildId=98": "Log the slow checkout calls",
    "https://github.com/acme/widgets/actions/runs/501": "chore(release): 2.5.0",
    "https://github.com/acme/widgets/actions/runs/500": (
        "fix(importer): read the statement dates in Europe/Paris"
    ),
    "https://github.com/acme/widgets/actions/runs/499": "docs: document the CSV import formats",
}

# A PR ready to merge that nobody acknowledged: the green "Prête à fusionner" row.
READY_URL = "https://github.com/acme/widgets/pull/433"
READY = {
    "url": READY_URL,
    "note": "opened by you",
    "auto": "opened",
    "added": "2026-11-24T08:00Z",
    "checked": "2026-11-26T14:00Z",
    "seen": {
        "title": "feat(export): CSV export of the statements",
        "description": "",
        "status": "open",
        "target": "main",
        "source": "feat/export/statements-csv",
        "conflicts": False,
        "votes": {"jane": "approved"},
        "comments": {},
        "updated": "2026-11-26T11:40Z",
        "checks": {
            "build": {
                "state": "passed",
                "required": None,
                "link": "https://github.com/acme/widgets/actions/runs/4/job/44",
                "run": 44,
            }
        },
    },
}


def realistic(value, key: str = ""):
    """The samples' value with its test words replaced (see PR_WORDS)."""
    if isinstance(value, dict):
        shown = {k: realistic(v, k) for k, v in value.items()}
        if shown.get("url") in BUILD_COMMITS and "commit" in shown:
            shown["commit"] = BUILD_COMMITS[shown["url"]]
        if isinstance(shown.get("seen"), dict) and shown.get("url") in PR_DESCRIPTIONS:
            shown["seen"]["description"] = PR_DESCRIPTIONS[shown["url"]]
        return shown
    if isinstance(value, list):
        return [realistic(v, key) for v in value]
    if isinstance(value, str) and key not in PR_KEEP:
        return PR_WORDS.get(value, value)
    return value


def pr_watch_files() -> dict[str, str]:
    files = {}
    for path, text in sample_files().items():
        if path.endswith(".json"):
            text = json.dumps(realistic(json.loads(text)), indent=1, ensure_ascii=False) + "\n"
        files[path] = text
    ready = {**READY, "seen": {**READY["seen"], "description": PR_DESCRIPTIONS[READY_URL]}}
    files[f"pr-watch/{hub_prs.record_name(READY_URL)}.json"] = json.dumps(ready, indent=1) + "\n"
    return files


def pr_watch_snapshot() -> bytes:
    snapshot = realistic(json.loads((DATA / "snapshot.json").read_text()))
    for url, entry in snapshot["sections"]["github"]["prs"].items():
        if url in PR_DESCRIPTIONS:
            entry["seen"]["description"] = PR_DESCRIPTIONS[url]
    return json.dumps(snapshot, ensure_ascii=False).encode()


def repo_files() -> Repo:
    repo = Repo({**pr_watch_files(), **NOTES})
    repo.snapshot = pr_watch_snapshot()
    for path, text in TASKS.items():
        repo.set(path, text, encrypted=True)
    return repo


def github_host(repo: Repo) -> FakeHost:
    """GitHub's REST API holding the GitHub PRs as pr-watch last saw them: the record, or
    the shared snapshot when it is newer."""
    host = FakeHost()
    host.pulls.clear()
    host.issue_comments.clear()
    host.check_runs.clear()
    shared = json.loads(repo.snapshot)["sections"]["github"] if repo.snapshot else {}
    snapshot = shared.get("prs", {})
    conclusions = {"passed": "success", "failed": "failure", "skipped": "neutral"}
    requested = list(shared.get("reviews", []))
    if "pr-watch/reviews.json" in repo.files:
        requested += json.loads(repo.files["pr-watch/reviews.json"])["reviews"]
    for row in requested:
        ref = pull_ref(row["url"])
        if ref is not None:
            source = f"feat/{ref.repo}-{ref.number}"
            host.pulls[(ref.owner, ref.repo, ref.number)] = host._pull(row["title"], source)
    for path, text in repo.files.items():
        if not path.startswith("pr-watch/") or not path.endswith(".json"):
            continue
        entry = json.loads(text)
        ref = pull_ref(entry.get("url", "")) if isinstance(entry, dict) else None
        if ref is None:
            continue
        shared_pr = snapshot.get(entry["url"], {})
        newer = hub_prs.moment(shared_pr.get("at")) and hub_prs.moment(
            shared_pr.get("at")
        ) > hub_prs.moment(entry.get("checked"))
        seen = shared_pr["seen"] if newer else entry["seen"]
        number = ref.number
        sha = f"{number:040x}"
        merged = seen["status"] == "merged"
        host.pulls[(ref.owner, ref.repo, number)] = {
            "title": seen["title"],
            "body": seen.get("description", ""),
            "state": "closed" if seen["status"] in ("merged", "closed") else "open",
            "merged_at": "2026-11-26T13:00:00Z" if merged else None,
            "base": {"ref": seen["target"]},
            "head": {"ref": seen["source"], "sha": sha},
            "mergeable_state": "dirty" if seen["conflicts"] else "clean",
            "updated_at": seen["updated"].replace("Z", ":00Z"),
        }
        host.issue_comments[number] = [
            {"id": int(key.partition("/")[2]), "user": {"login": c["author"]}, "body": c["text"]}
            for key, c in seen["comments"].items()
            if key.startswith("issue/")
        ]
        host.reviews[number] = [
            {"id": 100 + i, "user": {"login": who}, "state": vote.upper().replace(" ", "_")}
            for i, (who, vote) in enumerate(seen["votes"].items())
        ]
        host.check_runs[sha] = [
            {
                "name": name,
                "status": "completed" if check["state"] in conclusions else "in_progress",
                "conclusion": conclusions.get(check["state"]),
                "html_url": check.get("link"),
                "id": check.get("run") or 9000 + i,
            }
            for i, (name, check) in enumerate(seen["checks"].items())
        ]
        for check in seen["checks"].values():
            job = re.fullmatch(
                r"https://github\.com/[^/]+/[^/]+/actions/runs/(\d+)/job/(\d+)",
                check.get("link") or "",
            )
            if job is not None:
                run, job_id = int(job[1]), int(job[2])
                host.jobs[job_id] = {"id": job_id, "run_id": run, "head_sha": sha}
    return host


# An Actions job's log as GitHub serves it: a timestamp per line, colours, step groups.
JOB_LOG = "\n".join(
    f"2026-11-26T09:2{i // 20}:{i % 60:02d}.4183210Z {line}"
    for i, line in enumerate(
        [
            "Current runner version: '2.321.0'",
            "##[group]Operating System",
            "Ubuntu",
            "24.04.1",
            "##[endgroup]",
            "##[group]Run actions/checkout@v4",
            "with:",
            "  repository: acme/widgets",
            "##[endgroup]",
            "Syncing repository: acme/widgets",
            "##[group]Run actions/setup-python@v5",
            "with:",
            "  python-version: 3.12",
            "##[endgroup]",
            "Successfully set up CPython (3.12.7)",
            "##[group]Run pytest -q",
            "\x1b[36;1mpytest -q\x1b[0m",
            "shell: /usr/bin/bash -e {0}",
            "##[endgroup]",
            "............................F.........                                   [100%]",
            "=================================== FAILURES ===================================",
            "\x1b[31m\x1b[1m_____________________ test_parses_paris_dates"
            " _____________________\x1b[0m",
            "",
            "    def test_parses_paris_dates():",
            '        row = parse_row("26/11/2026;Boulangerie;-4,20")',
            ">       assert row.date == date(2026, 11, 26)",
            "\x1b[1m\x1b[31mE       AssertionError: assert datetime.date(2026, 26, 11) == "
            "datetime.date(2026, 11, 26)\x1b[0m",
            "",
            "tests/test_import.py:42: AssertionError",
            "=========================== short test summary info ============================",
            "FAILED tests/test_import.py::test_parses_paris_dates - AssertionError: assert ...",
            "\x1b[31m========================= 1 failed, 37 passed in 2.81s"
            " =========================\x1b[0m",
            "##[error]Process completed with exit code 1.",
            "Post job cleanup.",
            "Cleaning up orphan processes",
        ]
    )
)


def actions_job(job: dict, name: str, failed: bool) -> dict:
    """The job ``github_host`` holds, with what GitHub's ``actions/jobs/{id}`` adds."""
    steps = [
        ("Set up job", "success"),
        ("Run actions/checkout@v4", "success"),
        ("Run actions/setup-python@v5", "success"),
        (
            "Run pytest -q" if name == "build" else "Run ruff check .",
            "failure" if failed else "success",
        ),
        ("Upload coverage", "skipped" if failed else "success"),
        ("Post Run actions/checkout@v4", "success"),
        ("Complete job", "success"),
    ]
    return {
        **job,
        "name": name,
        "status": "completed",
        "conclusion": "failure" if failed else "success",
        "started_at": "2026-11-26T09:20:00Z",
        "completed_at": "2026-11-26T09:22:41Z",
        "html_url": f"https://github.com/acme/widgets/actions/runs/{job['run_id']}/job/{job['id']}",
        "steps": [
            {
                "number": number,
                "name": step,
                "status": "completed",
                "conclusion": conclusion,
                "started_at": f"2026-11-26T09:2{number // 4}:{number * 7:02d}.000Z",
                "completed_at": f"2026-11-26T09:2{number // 4}:{number * 7 + 5:02d}.000Z",
            }
            for number, (step, conclusion) in enumerate(steps, start=1)
        ],
    }


# --- Guides, logs, meals -----------------------------------------------------------------


def picture(size: tuple[int, int], background: str, blobs: list[tuple[str, tuple]]) -> bytes:
    image = Image.new("RGB", size, background)
    draw = ImageDraw.Draw(image)
    for color, box in blobs:
        draw.ellipse(box, fill=color)
    out = io.BytesIO()
    image.save(out, "JPEG", quality=82)
    return out.getvalue()


def faces() -> list[bytes]:
    """The two pictures the mock's image provider makes for the assistant's face: a round
    fictional character, then the same one in other colours."""
    return [
        picture(
            (768, 768),
            background,
            [
                (body, (134, 170, 634, 670)),
                (cheek, (204, 330, 564, 650)),
                ("#FFFFFF", (264, 330, 364, 430)),
                ("#FFFFFF", (404, 330, 504, 430)),
                ("#2B2D42", (296, 356, 346, 406)),
                ("#2B2D42", (422, 356, 472, 406)),
                ("#2B2D42", (354, 460, 414, 500)),
            ],
        )
        for background, body, cheek in (
            ("#DCE6F5", "#E07A3F", "#F4B27E"),
            ("#F3E3EC", "#5B7FBF", "#A9C1E8"),
        )
    ]


def plank_png() -> bytes:
    image = Image.new("RGB", (480, 320), "#EEF0FA")
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle((40, 250, 440, 262), 6, fill="#C9CCE0")
    draw.line((110, 205, 380, 170), fill="#4B4FC4", width=22)
    draw.ellipse((376, 140, 420, 184), fill="#4B4FC4")
    draw.line((110, 205, 96, 248), fill="#4B4FC4", width=16)
    draw.line((350, 176, 340, 248), fill="#4B4FC4", width=16)
    out = io.BytesIO()
    image.save(out, "PNG")
    return out.getvalue()


def workout(image: str) -> dict:
    return {
        "kind": "workout",
        "id": "programme-haut-du-corps",
        "title": "Programme haut du corps",
        "description": "Trois séances par semaine, 40 minutes, au poids du corps et haltères.",
        "equipment": "Haltères 2 × 12 kg, tapis",
        "sessions": [
            {
                "name": "Séance A",
                "notes": "Échauffement 5 minutes avant.",
                "circuits": [
                    {
                        "name": "Échauffement",
                        "rounds": 1,
                        "rest_between_exercises": 10,
                        "rest_after": 30,
                        "exercises": [
                            {"name": "Rotations des épaules", "duration": 45},
                            {"name": "Jumping jacks", "duration": 45},
                        ],
                    },
                    {
                        "name": "Circuit principal",
                        "rounds": 3,
                        "rest_between_exercises": 20,
                        "rest_between_rounds": 90,
                        "rest_after": 60,
                        "notes": "Garder le dos droit.",
                        "exercises": [
                            {"name": "Pompes", "reps": "12", "instructions": "Coudes à 45°."},
                            {"name": "Rowing haltère", "reps": "10 par bras", "load": "12 kg"},
                            {
                                "name": "Gainage",
                                "duration": 40,
                                "instructions": "Bassin aligné, regard vers le sol.",
                                "image": image,
                            },
                            {
                                "name": "Développé épaules",
                                "reps": "10",
                                "load": "10 kg",
                                "rest": 30,
                            },
                        ],
                    },
                ],
            },
            {
                "name": "Séance B",
                "notes": "",
                "circuits": [
                    {
                        "name": "Force",
                        "rounds": 4,
                        "rest_between_exercises": 30,
                        "rest_between_rounds": 120,
                        "exercises": [
                            {"name": "Tractions australiennes", "reps": "8"},
                            {"name": "Dips sur chaise", "reps": "12"},
                            {"name": "Curl biceps", "reps": "12", "load": "10 kg"},
                        ],
                    }
                ],
            },
        ],
    }


RECIPE = {
    "kind": "recipe",
    "id": "poulet-riz-brocoli",
    "title": "Poulet, riz et brocoli",
    "description": "Le batch du dimanche : quatre boîtes pour la semaine.",
    "servings": "4 boîtes",
    "duration_minutes": 45,
    "ingredients": [
        {"name": "Filets de poulet", "quantity": "800 g", "group": "Protéines"},
        {"name": "Riz basmati", "quantity": "320 g", "group": "Féculents"},
        {"name": "Brocoli", "quantity": "2 têtes", "group": "Légumes"},
        {"name": "Huile d'olive", "quantity": "2 c. à soupe", "group": ""},
        {"name": "Paprika fumé", "quantity": "1 c. à café", "group": ""},
    ],
    "steps": [
        {"title": "Préchauffer", "text": "Préchauffer le four à 200 °C."},
        {
            "title": "Riz",
            "text": "Rincer le riz, puis le cuire dans deux fois son volume d'eau.",
            "timer": 660,
            "timer_label": "Riz",
        },
        {
            "title": "Poulet",
            "text": "Couper le poulet en dés, l'assaisonner et l'enfourner.",
            "timer": 1200,
            "timer_label": "Poulet au four",
        },
        {
            "title": "Brocoli",
            "text": "Cuire le brocoli à la vapeur, croquant.",
            "timer": 300,
            "timer_label": "Brocoli",
        },
        {"title": "Boîtes", "text": "Répartir dans quatre boîtes et laisser refroidir."},
    ],
}

COFFEE = {
    "kind": "guide",
    "id": "detartrer-la-machine-a-cafe",
    "title": "Détartrer la machine à café",
    "description": "Tous les deux mois, avec le détartrant liquide.",
    "duration_minutes": 30,
    "ingredients": [{"name": "Détartrant", "quantity": "1 dose", "group": ""}],
    "steps": [
        {"text": "Vider le bac et remplir le réservoir d'eau et de détartrant."},
        {"text": "Lancer le programme de détartrage.", "timer": 1200, "timer_label": "Détartrage"},
        {"text": "Rincer deux fois à l'eau claire."},
    ],
}

# What the assistant saves after « Propose-moi une recette avec : courgette, feta, citron ».
ASSISTANT_RECIPE = {
    "kind": "recipe",
    "id": "salade-de-courgettes-feta-citron",
    "title": "Salade de courgettes, feta et citron",
    "description": "Fraîche, en 15 minutes, sans cuisson.",
    "servings": "2 personnes",
    "duration_minutes": 15,
    "ingredients": [
        {"name": "Courgettes", "quantity": "2"},
        {"name": "Feta", "quantity": "150 g"},
        {"name": "Citron", "quantity": "1"},
        {"name": "Menthe", "quantity": "quelques feuilles"},
    ],
    "steps": [
        {"text": "Tailler les courgettes en rubans à l'économe."},
        {"text": "Émietter la feta, ajouter le zeste et le jus du citron."},
        {"text": "Mélanger, laisser reposer au frais.", "timer": 600, "timer_label": "Repos"},
    ],
}


def a_log(day: str, at: str, session: str, feeling: int, done_rounds: int, rpe: list[int]):
    start = datetime.fromisoformat(f"{day}T{at}:00").replace(tzinfo=PARIS)
    end = start + timedelta(minutes=38)
    efforts = [{"round": i + 1, "rpe": r, "note": ""} for i, r in enumerate(rpe)]
    if session == "Séance A":
        circuits = [
            {
                "name": "Échauffement",
                "rounds_done": 1,
                "rounds_planned": 1,
                "exercises": [
                    {
                        "name": "Rotations des épaules",
                        "reps": "",
                        "load": "",
                        "done": True,
                        "efforts": [],
                    },
                    {"name": "Jumping jacks", "reps": "", "load": "", "done": True, "efforts": []},
                ],
            },
            {
                "name": "Circuit principal",
                "rounds_done": done_rounds,
                "rounds_planned": 3,
                "exercises": [
                    {"name": "Pompes", "reps": "12", "load": "", "done": True, "efforts": efforts},
                    {
                        "name": "Rowing haltère",
                        "reps": "10 par bras",
                        "load": "12 kg",
                        "done": True,
                        "efforts": [],
                    },
                    {"name": "Gainage", "reps": "40 s", "load": "", "done": True, "efforts": []},
                    {
                        "name": "Développé épaules",
                        "reps": "10",
                        "load": "10 kg",
                        "done": done_rounds == 3,
                        "efforts": [],
                    },
                ],
            },
        ]
    else:
        circuits = [
            {
                "name": "Force",
                "rounds_done": done_rounds,
                "rounds_planned": 4,
                "exercises": [
                    {
                        "name": "Tractions australiennes",
                        "reps": "8",
                        "load": "",
                        "done": True,
                        "efforts": efforts,
                    },
                    {
                        "name": "Dips sur chaise",
                        "reps": "12",
                        "load": "",
                        "done": True,
                        "efforts": [],
                    },
                    {
                        "name": "Curl biceps",
                        "reps": "12",
                        "load": "10 kg",
                        "done": True,
                        "efforts": [],
                    },
                ],
            }
        ]
    return {
        "source": "timer",
        "session": session,
        "started_at": start.astimezone(UTC).isoformat().replace("+00:00", "Z"),
        "finished_at": end.astimezone(UTC).isoformat().replace("+00:00", "Z"),
        "duration_seconds": 38 * 60,
        "completed": done_rounds == (3 if session == "Séance A" else 4),
        "feeling": feeling,
        "notes": "Bonne séance, les pompes passent mieux." if feeling >= 4 else "",
        "circuits": circuits,
        "tz": "Europe/Paris",
        "local_day": day,
        "local_time": at,
    }


LOGS = [
    ("2026-11-03", "18:30", "Séance A", 3, 3, [6, 7, 8]),
    ("2026-11-05", "18:45", "Séance B", 4, 4, [6, 7, 7, 8]),
    ("2026-11-10", "07:15", "Séance A", 4, 3, [6, 7, 7]),
    ("2026-11-12", "18:30", "Séance B", 3, 3, [7, 8, 9]),
    ("2026-11-14", "18:20", "Séance A", 5, 3, [5, 6, 7]),
    ("2026-11-17", "18:40", "Séance B", 4, 4, [6, 7, 7, 8]),
    ("2026-11-19", "07:30", "Séance A", 4, 3, [6, 6, 7]),
    ("2026-11-21", "18:30", "Séance B", 2, 2, [8, 9]),
    ("2026-11-24", "18:35", "Séance A", 4, 3, [6, 7, 7]),
]

MEALS = [
    # date, time, moment, text, estimate (protein, kcal, fat, carbs, comment) or None, photo
    (
        "2026-11-20",
        "12:30",
        "lunch",
        "Saumon, quinoa, courgettes",
        (38, 640, 24, 55, "Saumon 150 g, quinoa 150 g cuit."),
        False,
    ),
    (
        "2026-11-20",
        "20:00",
        "dinner",
        "Omelette 3 œufs, salade",
        (24, 420, 30, 6, "Trois œufs et un filet d'huile."),
        False,
    ),
    (
        "2026-11-21",
        "08:00",
        "breakfast",
        "Skyr, flocons d'avoine, myrtilles",
        (27, 390, 6, 52, "Skyr 250 g, avoine 40 g."),
        False,
    ),
    (
        "2026-11-21",
        "13:00",
        "lunch",
        "Burger maison et frites",
        (35, 980, 48, 88, "Steak 150 g, pain brioché."),
        False,
    ),
    (
        "2026-11-22",
        "12:15",
        "lunch",
        "Lentilles corail, riz, yaourt",
        (29, 710, 12, 110, "Dahl de lentilles, une portion."),
        False,
    ),
    (
        "2026-11-23",
        "19:45",
        "dinner",
        "Pâtes au thon, parmesan",
        (42, 820, 22, 98, "Pâtes 120 g sec, thon 140 g."),
        False,
    ),
    (
        "2026-11-24",
        "08:10",
        "breakfast",
        "Skyr, flocons d'avoine, myrtilles",
        (27, 390, 6, 52, "Skyr 250 g, avoine 40 g."),
        False,
    ),
    (
        "2026-11-24",
        "12:40",
        "lunch",
        "Poulet, riz basmati, brocoli",
        (46, 690, 14, 82, "Une boîte du batch."),
        False,
    ),
    (
        "2026-11-24",
        "20:10",
        "dinner",
        "Soupe de légumes, pain, comté",
        (18, 560, 24, 58, "Comté 40 g."),
        False,
    ),
    (
        "2026-11-25",
        "12:35",
        "lunch",
        "Poulet, riz basmati, brocoli",
        (46, 690, 14, 82, "Une boîte du batch."),
        False,
    ),
    ("2026-11-25", "16:30", "snack", "Shaker de whey", (24, 130, 2, 4, "Une dose de 30 g."), False),
    (
        "2026-11-26",
        "08:05",
        "breakfast",
        "Skyr, flocons d'avoine, myrtilles",
        (27, 390, 6, 52, "Skyr 250 g, avoine 40 g, myrtilles."),
        False,
    ),
    (
        "2026-11-26",
        "12:40",
        "lunch",
        "Poulet, riz basmati, brocoli",
        (37.5, 790, 16, 98, "Poulet 150 g, riz 200 g cuit, brocoli."),
        True,
    ),
    ("2026-11-26", "15:10", "snack", "Pomme et une poignée d'amandes", None, False),
]


ADVICE = {
    "balanced": False,
    "headline": "Il manque encore une trentaine de grammes de protéines",
    "summary": (
        "Le petit-déjeuner et le déjeuner sont solides, avec des féculents et du brocoli. "
        "La collation reste légère en protéines, le dîner peut compléter la journée."
    ),
    "suggestions": [
        {"text": "Un skyr ou un fromage blanc avec la collation", "recipe": None},
        {"text": "Une belle portion de légumes verts au dîner", "recipe": None},
        {"text": "Ce soir, une portion de poulet, riz et brocoli", "recipe": "poulet-riz-brocoli"},
    ],
}


def meal_photo() -> bytes:
    return picture(
        (1200, 900),
        "#E9DFD1",
        [
            ("#FFFFFF", (190, 60, 1010, 880)),
            ("#F4F1EC", (250, 120, 950, 820)),
            ("#F5EBD7", (330, 230, 640, 560)),
            ("#C98B4B", (560, 250, 830, 480)),
            ("#B57638", (600, 470, 860, 690)),
            ("#4F8A3C", (360, 520, 560, 730)),
            ("#5E9C45", (450, 600, 620, 760)),
        ],
    )


# --- Sessions ----------------------------------------------------------------------------


def sessions_payloads() -> list[tuple[str, dict]]:
    """(machine, ingest body) for each stream to upload."""

    def at(start: datetime, minutes: float) -> str:
        return (start + timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%S.000Z")

    def stream(sid, start, lines, **fields):
        messages = []
        for n, (minutes, kind, payload) in enumerate(lines, 1):
            message = {"line": n, "uuid": f"{sid[:8]}-{n}", "ts": at(start, minutes)}
            if kind == "prompt":
                message |= {"role": "user", "kind": "prompt", "text": payload, "origin": "human"}
            elif kind == "command":
                message |= {"role": "user", "kind": "command", "text": payload, "origin": "human"}
            elif kind == "text":
                message |= {
                    "role": "assistant",
                    "kind": "text",
                    "text": payload,
                    "message_id": f"msg_{n}",
                    "block": 0,
                }
            elif kind in ("question", "plan"):
                message |= {
                    "role": "assistant",
                    "kind": kind,
                    "text": payload,
                    "message_id": f"msg_{n}",
                    "block": 0,
                }
            elif kind == "tool":
                tool_id, name, label = payload
                message |= {
                    "role": "assistant",
                    "kind": "tool",
                    "message_id": f"msg_{n}",
                    "block": 0,
                    "tool": {"id": tool_id, "name": name, "label": label},
                }
            elif kind == "result":
                tool_id, ok = payload
                message |= {"role": "tool", "kind": "result", "tool_use_id": tool_id, "ok": ok}
            elif kind == "turn":
                message |= {"role": "marker", "kind": "turn", "duration_ms": payload}
            elif kind == "compact":
                message |= {"role": "marker", "kind": "compact", "text": payload}
            messages.append(message)
        session = {
            "id": sid,
            "stream": "main",
            "parent_id": None,
            "agent": None,
            "cwd": "/Users/me/dev/widgets",
            "repo": "widgets",
            "worktree": None,
            "branch": "main",
            "entrypoint": "cli",
            "version": "2.1.3",
            "title": None,
            "title_source": None,
            "last_prompt": None,
            "prs": [],
            "scripted_hint": False,
        } | fields
        return {
            "session": session,
            "from_line": 0,
            "to_line": len(messages),
            "messages": messages,
        }

    hub = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
    day = datetime(2026, 11, 26, 13, 2, tzinfo=UTC)
    main_lines = [
        (0, "prompt", "Les dates des relevés importés sont décalées d'un jour, tu peux regarder ?"),
        (0.5, "tool", ("toolu_01", "Grep", "Find where the statement dates are parsed")),
        (0.6, "result", ("toolu_01", True)),
        (0.8, "tool", ("toolu_02", "Read", "src/importer/statements.py")),
        (0.9, "result", ("toolu_02", True)),
        (
            1.4,
            "text",
            "Les dates sont lues en UTC : un relevé exporté à 23:30 tombe la veille. "
            "Je les lis dans `Europe/Paris` et j'ajoute un test.\n\n```python\n"
            "moment = datetime.fromisoformat(raw).replace(tzinfo=PARIS)\n```",
        ),
        (2.0, "tool", ("toolu_03", "Edit", "src/importer/statements.py")),
        (2.1, "result", ("toolu_03", True)),
        (2.5, "tool", ("toolu_04", "Bash", "Run the importer tests")),
        (3.4, "result", ("toolu_04", False)),
        (3.6, "tool", ("toolu_05", "Edit", "tests/test_statements.py")),
        (3.7, "result", ("toolu_05", True)),
        (
            3.8,
            "tool",
            (
                "toolu_05b",
                "mcp__plugin_engineering_atlassian__complete_authentication",
                "Sign in to read the importer ticket",
            ),
        ),
        (3.9, "result", ("toolu_05b", True)),
        (4.0, "tool", ("toolu_06", "Bash", "Run the importer tests")),
        (4.9, "result", ("toolu_06", True)),
        (5.1, "text", "Corrigé : les 14 tests passent, dont le nouveau à 23:30."),
        (5.2, "turn", 312000),
        (9.0, "prompt", "Parfait. Lance un agent pour vérifier les autres imports."),
        (9.3, "tool", ("toolu_07", "Agent", "Check the other importers for the same bug")),
        (12.8, "result", ("toolu_07", True)),
        (
            13.0,
            "text",
            "L'agent a relu les trois autres imports : seul celui des relevés avait le problème.",
        ),
        (13.1, "turn", 246000),
        (20.0, "command", "/compact"),
        (20.2, "compact", "Conversation compacted"),
        (21.0, "prompt", "Ouvre la PR."),
        (21.4, "tool", ("toolu_08", "Bash", "Open the pull request")),
        (22.0, "result", ("toolu_08", True)),
        (22.2, "text", "La PR #412 est ouverte : https://github.com/acme/widgets/pull/412"),
    ]
    out = [
        (
            "mac",
            stream(
                hub,
                day,
                main_lines,
                title="Fix the statement importer dates",
                title_source="ai",
                branch="fix/importer/paris-dates",
                last_prompt="Ouvre la PR.",
                prs=[
                    {
                        "repo": "acme/widgets",
                        "number": 412,
                        "url": "https://github.com/acme/widgets/pull/412",
                    }
                ],
            ),
        ),
    ]
    agent = stream(
        hub,
        day + timedelta(minutes=9.3),
        [
            (0, "prompt", "Check the other importers for the same timezone bug."),
            (0.4, "tool", ("toolu_a1", "Grep", "Find fromisoformat in the importers")),
            (0.5, "result", ("toolu_a1", True)),
            (3.0, "text", "Only `statements.py` parsed dates without a zone."),
        ],
    )
    agent["session"] |= {
        "stream": "agent-a7c1",
        "parent_id": hub,
        "agent": {
            "type": "Explore",
            "description": "Check the other importers",
            "tool_use_id": "toolu_07",
        },
    }
    out.append(("mac", agent))

    def simple(sid, start, prompt, answer, machine="mac", **fields):
        lines = [
            (0, "prompt", prompt),
            (0.4, "tool", (f"toolu_{sid[:4]}", "Read", "README.md")),
            (0.5, "result", (f"toolu_{sid[:4]}", True)),
            (2, "text", answer),
            (2.1, "turn", 126000),
        ]
        return machine, stream(sid, start, lines, last_prompt=prompt[:140], **fields)

    out += [
        simple(
            "8b1c2d3e-4f5a-4b6c-8d7e-9f0a1b2c3d4e",
            datetime(2026, 11, 26, 9, 12, tzinfo=UTC),
            "Lis DESIGN.md et propose la liste des écrans de l'app.",
            "Voici les écrans, par onglet : Aujourd'hui, Pro, Perso, Recherche.",
            cwd="/Users/me/dev/lineup/.claude/worktrees/hub-app",
            repo="lineup",
            worktree="hub-app",
            branch="feat/hub/native-app",
            title="Lineup screens",
            title_source="custom",
        ),
        simple(
            "c4d5e6f7-0a1b-4c2d-8e3f-4a5b6c7d8e9f",
            datetime(2026, 11, 25, 16, 40, tzinfo=UTC),
            "Revois la PR des remboursements partiels.",
            "Deux remarques sur l'arrondi des centimes, le reste est bon.",
            machine="windows",
            cwd="C:\\Users\\me\\dev\\shop-api",
            repo="shop-api",
            branch="feat/payments/refunds",
            prs=[
                {
                    "repo": "contoso/shop-api",
                    "number": 78,
                    "url": "https://dev.azure.com/contoso/Shop/_git/shop-api/pullrequest/78",
                }
            ],
        ),
        simple(
            "d1e2f3a4-b5c6-4d7e-8f9a-0b1c2d3e4f5a",
            datetime(2026, 11, 24, 10, 5, tzinfo=UTC),
            "Pourquoi le déploiement de lundi a échoué ?",
            "L'étape de migration attendait une variable absente du pipeline.",
            branch="main",
        ),
        simple(
            "e5f6a7b8-c9d0-4e1f-8a2b-3c4d5e6f7a8b",
            datetime(2026, 11, 23, 18, 30, tzinfo=UTC),
            "Écris le test de bout en bout du panier.",
            "Le test couvre l'ajout, la quantité et le paiement refusé.",
            branch="test/cart/e2e",
        ),
        simple(
            "f9a0b1c2-d3e4-4f5a-8b6c-7d8e9f0a1b2c",
            datetime(2026, 11, 26, 5, 30, tzinfo=UTC),
            "Run the nightly dependency audit.",
            "No vulnerable dependency found.",
            entrypoint="sdk-cli",
            scripted_hint=True,
            title="Nightly dependency audit",
            title_source="custom",
        ),
    ]
    # A resumed session whose upload holds no prompt: the server has no title for it.
    out.append(
        (
            "windows",
            stream(
                "b7c8d9e0-f1a2-4b3c-8d4e-5f6a7b8c9d0e",
                datetime(2026, 11, 26, 13, 40, tzinfo=UTC),
                [
                    (0, "text", "Je reprends : la migration des remboursements est appliquée."),
                    (0.2, "turn", 48000),
                ],
                cwd="C:\\Users\\me\\dev\\shop-api",
                repo="shop-api",
                branch="feat/payments/refunds",
            ),
        )
    )
    # A question and a plan in one more interactive session.
    out.append(
        (
            "mac",
            stream(
                "a2b3c4d5-e6f7-4a8b-9c0d-1e2f3a4b5c6d",
                datetime(2026, 11, 22, 14, 0, tzinfo=UTC),
                [
                    (0, "prompt", "On ajoute le mode hors ligne aux rappels ?"),
                    (1, "question", "Faut-il garder les rappels terminés hors ligne aussi ?"),
                    (3, "prompt", "Oui, 60 jours."),
                    (4, "plan", "1. Cache des rappels\n2. File d'envoi\n3. Écran Données"),
                    (6, "text", "Plan prêt, je commence par le cache."),
                    (6.1, "turn", 360000),
                ],
                cwd="/Users/me/dev/lineup",
                repo="lineup",
                branch="feat/reminders/offline",
                last_prompt="Oui, 60 jours.",
            ),
        )
    )
    return out


# --- Running the routes ------------------------------------------------------------------


class World:
    def __init__(self, tmp: Path) -> None:
        self.tmp = tmp
        self.fixtures: dict[str, object] = {}

    def keep(self, name: str, answer: httpx.Response, status: int) -> dict:
        assert answer.status_code == status, f"{name}: {answer.status_code} {answer.text}"
        body = answer.json() if answer.content else None
        self.fixtures[name] = body
        return body


class FixtureJobs:
    """``JobRunner.start`` without a coder: every job is ``3f2a``."""

    async def start(self, title, request, repo="", branch="", complexity="normal", **_):
        return SimpleNamespace(id="3f2a", title=title)


async def build(tmp: Path, github: Repo) -> tuple[FastAPI, httpx.AsyncClient, FakeHost]:
    host = github_host(github)

    async def handle(request: httpx.Request) -> httpx.Response:
        if request.url.path.startswith("/repos/me/config/"):
            return await github.handle(request)
        return await host.handle(request)

    git_http = httpx.AsyncClient(transport=httpx.MockTransport(handle))
    writer = NotesRepo(git_http, "ghp_test", "me/config", crypt=CRYPT)
    app = FastAPI()
    install(app)
    for router in (
        space_router,
        cache_router,
        notes_router,
        dev_router,
        github_router,
        overview_router,
        sessions_router,
        guides_router,
        meals_router,
        push_router,
        assistant_router,
    ):
        app.include_router(router)
    app.state.settings = SimpleNamespace(
        agent_api_token=SecretStr(AGENT_TOKEN),
        public_url="https://hub.example.com",
        timezone="Europe/Paris",
        language="fr",
        assistant_name="l’assistant",
        hub_github_actions=True,
        hub_dir=str(tmp / "hub"),
    )
    # A fixed signing key: ed25519 signs deterministically, so the signed notes' revs hold.
    (tmp / "hub").mkdir(parents=True, exist_ok=True)
    (tmp / "hub" / "handoff-key").write_text(base64.b64encode(bytes(range(32))).decode())
    app.state.handoff_key = HandoffKey(tmp / "hub" / "handoff-key")
    store = open_hub(app, str(tmp / "hub"))
    store.now = clock
    app.state.hub_space = SpaceSettings(
        tmp / "hub" / "settings.json",
        "Europe/Paris",
        pro_groups=["work"],
        pro_kinds=PRO_KINDS,
        now=clock,
    )
    cache = HubCache(
        writer,
        tmp / "hub" / "cache.json",
        tasks_path="assistant/tasks",
        clock=clock,
        pr_watch=True,
    )
    await cache.refresh("startup")
    app.state.hub_cache = cache
    open_dev(app, cache, str(tmp / "hub"))
    app.state.hub_pr_snapshot = PrSnapshot(writer, tmp / "hub" / "pr-snapshot.json", clock)
    # The server's GitHub with a token that may act (HUB_GITHUB_ACTIONS on).
    app.state.hub_github = HubGitHub(
        GitHubHost(git_http, "ghp_test"), cache, writer, tmp / "hub" / "github.json", True, clock
    )
    app.state.hub_refreshers = {"github": app.state.hub_github}
    app.state.hub_refresh_skips = {"sessions": "uploaded", "ado": "pc_only"}
    app.state.hub_sessions = SessionStore(tmp / "hub" / "sessions.sqlite", now=clock)
    guides = GuideStore(tmp / "guides", timezone="Europe/Paris")
    meals = MealStore(tmp / "meals", targets={"protein_g": (100, 125), "kcal": (2300, 2500)})
    app.state.agent = SimpleNamespace(tools=SimpleNamespace(guides=guides, meals=meals))
    app.state.guides, app.state.meals = guides, meals

    async def assistant_answers(text: str) -> None:
        # The assistant answers in WhatsApp and saves what she proposed (save_guide).
        guides.save(validate_guide(ASSISTANT_RECIPE))

    app.state.assistant_requests = AssistantRequests(assistant_answers, guides=guides)
    app.state.hub_push = SimpleNamespace(
        enabled=True, transport=SimpleNamespace(topic="org.example.lineup")
    )
    app.state.jobs = FixtureJobs()
    transport = httpx.ASGITransport(app=app)
    client = httpx.AsyncClient(transport=transport, base_url="https://hub.example.com")
    return app, client, host


async def run(out: Path) -> None:
    tmp = Path(tempfile.mkdtemp(prefix="hub-fixtures-"))
    world = World(tmp)
    try:
        github = repo_files()
        app, client, host = await build(tmp / "main", github)
        await generate(world, app, client, github, host, out)
        SHIFT[0] = timedelta(0)
        empty = Repo({})
        empty.snapshot = None
        app, client, _ = await build(tmp / "empty", empty)
        await generate_empty(world, client)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    responses = out / "responses"
    responses.mkdir(exist_ok=True)
    for name, body in world.fixtures.items():
        text = json.dumps(body, ensure_ascii=False, indent=2) + "\n"
        (responses / f"{name}.json").write_text(text)
    print(f"{len(world.fixtures)} fixtures written to {out}")


def auth(token: str, **extra: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}", **extra}


async def generate(
    world: World, app: FastAPI, client: httpx.AsyncClient, github: Repo, host: FakeHost, out: Path
) -> None:
    keep = world.keep
    agent = {"Authorization": f"Bearer {AGENT_TOKEN}"}

    # Pairing and devices (API §2)
    code = keep(
        "pairing-code",
        await client.post(
            f"{BASE}/pairing-codes", json={"kind": "app", "name": "iPhone"}, headers=agent
        ),
        201,
    )
    paired = keep(
        "device-pair",
        await client.post(
            f"{BASE}/devices/pair",
            json={
                "code": code["code"],
                "name": "iPhone",
                "platform": "ios",
                "machine": None,
                "app_version": "1.0 (1)",
            },
        ),
        201,
    )
    phone = paired["token"]

    async def pair(kind: str, name: str, platform: str, machine: str | None) -> str:
        minted = (
            await client.post(f"{BASE}/pairing-codes", json={"kind": kind}, headers=agent)
        ).json()
        body = {
            "code": minted["code"],
            "name": name,
            "platform": platform,
            "machine": machine,
            "app_version": "1.0 (1)",
        }
        answer = await client.post(f"{BASE}/devices/pair", json=body)
        assert answer.status_code == 201, answer.text
        return answer.json()["token"]

    mac = await pair("app", "Mac", "macos", "mac")
    mac_uploader = await pair("uploader", "Uploader mac", "macos", "mac")
    pc_uploader = await pair("uploader", "Uploader windows", "windows", "windows")
    old_ipad = await pair("app", "iPad", "ios", None)
    me = auth(phone)

    async def get(fixture: str, path: str, status: int = 200, headers=None, **params) -> dict:
        answer = await client.get(f"{BASE}{path}", params=params, headers=headers or me)
        return keep(fixture, answer, status)

    async def call(name: str | None, method: str, path: str, body=None, status=200, headers=None):
        answer = await client.request(method, f"{BASE}{path}", json=body, headers=headers or me)
        if name is None:
            assert answer.status_code == status, f"{path}: {answer.status_code} {answer.text}"
            return answer.json() if answer.content else None
        return keep(name, answer, status)

    await get("device-me", "/devices/me")
    await call("device-update", "PATCH", "/devices/me", {"name": "iPhone Duo"})
    await call(
        "device-push",
        "PUT",
        "/devices/me/push",
        {
            "apns_token": "5c1e" * 16,
            "environment": "sandbox",
            "bundle_id": "org.example.lineup",
            "locale": "fr-FR",
            "categories": {"meal_estimated": False},
            "hide_work_titles": True,
            "badge": "pro",
        },
    )

    # Sessions (API §8)
    uploaders = {"mac": mac_uploader, "windows": pc_uploader}
    for machine, body in sessions_payloads():
        answer = await client.post(
            f"{BASE}/sessions/ingest",
            json={"machine": machine, **body},
            headers=auth(uploaders[machine]),
        )
        assert answer.status_code == 200, answer.text
    world.fixtures["sessions-ingest"] = answer.json()
    open_answer = await client.put(
        f"{BASE}/sessions/open",
        json={"machine": "mac", "open": ["3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"]},
        headers=auth(mac_uploader),
    )
    assert open_answer.status_code in (200, 204), open_answer.text
    if open_answer.content:
        world.fixtures["sessions-open"] = open_answer.json()

    hub_session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
    await get("sessions", "/sessions")
    await get("sessions-automation", "/sessions", kind="automation")
    await get("sessions-facets", "/sessions/facets")
    await get("session", f"/sessions/{hub_session}")
    await get("session-messages", f"/sessions/{hub_session}/messages")
    await get("session-messages-agent", f"/sessions/{hub_session}/messages", stream="agent-a7c1")
    await get("sessions-search", "/sessions/search", q="importer")
    await get("sessions-search-empty", "/sessions/search", q="introuvable")

    # Guides, logs, meals (API §9)
    tools = app.state.agent.tools
    image = tools.guides.keep_image(plank_png(), "image/png")
    for raw in (workout(image), RECIPE, COFFEE):
        tools.guides.save(validate_guide(raw))
    log_ids = []
    for day, at, session, feeling, rounds, rpe in LOGS:
        answer = await call(
            None,
            "POST",
            "/guides/programme-haut-du-corps/logs",
            a_log(day, at, session, feeling, rounds, rpe),
            201,
        )
        log_ids.append(answer["log"]["id"])
    world.fixtures["log-created"] = answer
    await get("guides", "/guides")
    await get("guide-workout", "/guides/programme-haut-du-corps")
    await get("guide-recipe", "/guides/poulet-riz-brocoli")
    await get("guide-steps", "/guides/detartrer-la-machine-a-cafe")
    await get("logs", "/logs", **{"from": "2026-11-23", "to": "2026-11-29"})
    await get("logs-empty", "/logs", **{"from": "2026-12-07", "to": "2026-12-13"})
    await get("log", f"/logs/{log_ids[-1]}")
    edited = a_log(*LOGS[-1])
    edited |= {"feeling": 5, "notes": "Gainage tenu 45 s sur la dernière série."}
    await call("log-updated", "PUT", f"/logs/{log_ids[-1]}", edited)
    await get(
        "exercise-history", "/exercises/history", name="Pompes", guide_id="programme-haut-du-corps"
    )

    meal_ids = []
    photo = "data:image/jpeg;base64," + base64.b64encode(meal_photo()).decode()
    for day, at, moment, text, estimate, with_photo in MEALS:
        body = {
            "date": day,
            "time": at,
            "moment": moment,
            "text": text,
            "photo": photo if with_photo else "",
            "tz": "Europe/Paris",
        }
        created = await call(None, "POST", "/meals", body, 201)
        meal_id = created["meal"]["id"]
        meal_ids.append(meal_id)
        if estimate:
            protein, kcal, fat, carbs, comment = estimate
            fields = {
                "protein_g": protein,
                "kcal": kcal,
                "fat_g": fat,
                "carbs_g": carbs,
                "comment": comment,
            }
            tools.meals.estimate(meal_id, meals_module.validate_estimate(fields), by="assistant")
    world.fixtures["meal-created"] = created
    await get("meals", "/meals", date="2026-11-26")
    await get("meals-empty", "/meals", date="2026-11-10")
    tools.meals._estimating[meal_ids[-1]] = asyncio.get_running_loop().create_future()
    await get("meals-estimating", "/meals", date="2026-11-26")
    tools.meals._estimating.clear()
    await call(
        "meal-estimate-corrected",
        "PUT",
        f"/meals/{meal_ids[-3]}/estimate",
        {"protein_g": 30, "kcal": 410, "comment": "Skyr 300 g en fait."},
    )
    # A new time keeps the estimate; new words would drop it.
    await call(
        "meal-updated",
        "PUT",
        f"/meals/{meal_ids[-1]}",
        {"date": "2026-11-26", "time": "15:30", "moment": "snack", "text": MEALS[-1][3]},
    )

    # Asking again: the old figures stay, marked failed when the new estimate fails.
    async def unavailable(meal, photo):
        raise RuntimeError("the model did not answer")

    tools.meals.estimator = unavailable
    await call("meal-estimating", "POST", f"/meals/{meal_ids[-2]}/estimate", status=202)
    await asyncio.gather(*list(tools.meals._tasks))
    tools.meals.estimator = None
    await get("meals-estimate-failed", "/meals", date="2026-11-26")

    # The day's advice: asked, written, then outdated by a change while a new one is made.
    recipes = [
        {"id": g["id"], "title": g["title"]}
        for g in tools.guides.guides().values()
        if g.get("kind") == "recipe"
    ]
    tools.meals.recipes = lambda: recipes
    hold = asyncio.Event()

    async def adviser(prompt: str) -> str:
        if not hold.is_set():
            await hold.wait()
        return json.dumps(ADVICE, ensure_ascii=False)

    tools.meals.adviser = adviser
    await call("meal-advice-asked", "POST", "/meals/advice?date=2026-11-26", status=202)
    hold.set()
    await asyncio.gather(*list(tools.meals._tasks))
    await get("meals-advised", "/meals", date="2026-11-26")
    hold.clear()
    moved = {"date": "2026-11-26", "time": "08:30", "moment": "breakfast", "text": MEALS[-3][3]}
    await call(None, "PUT", f"/meals/{meal_ids[-3]}", moved)
    await get("meals-advice-stale", "/meals", date="2026-11-26")
    hold.set()
    await call(None, "PUT", f"/meals/{meal_ids[-3]}", moved | {"time": MEALS[-3][1]})
    await asyncio.gather(*list(tools.meals._tasks), return_exceptions=True)
    tools.meals.adviser = None

    # Overview first: the writes below change the notes.
    await get("settings", "/settings")
    await get("overview", "/overview")
    await get("overview-pro", "/overview", space="pro")
    await get("overview-perso", "/overview", space="perso")
    await get("overview-mac", "/overview", headers=auth(mac))
    dev_sections = hub_overview.dev_sections

    def dev_down(view, ctx):
        raise RuntimeError("the pr-watch records could not be read")

    hub_overview.dev_sections = dev_down
    await get("overview-dev-down", "/overview")
    hub_overview.dev_sections = dev_sections

    # Reminders (API §6.1)
    reminders = await get("reminders", "/reminders", include="past")
    first = next(r for r in reminders["reminders"] if r["id"] == "2026-11-20-appeler-le-comptable")
    await get("reminder", f"/reminders/{first['id']}")
    github.set(*PLAIN_REMINDER)
    await app.state.hub_cache.refresh("webhook")
    plain = await get("reminder-plain", "/reminders/acheter-du-lait")
    await call(
        "reminder-updated",
        "PUT",
        "/reminders/2026-11-22-assurance-auto",
        {
            "title": "Renouveler l'assurance auto",
            "on": "2026-12-03 18:00",
            "until": "2026-12-12",
            "group": "Maison",
            "details": "Comparer avec deux autres devis, dont celui de la banque.",
        },
    )
    created = await call(
        "reminder-created",
        "POST",
        "/reminders",
        {
            "title": "Rappeler le garage",
            "on": "2026-11-27 10:00",
            "group": "Maison",
            "space": "perso",
        },
        201,
    )
    await call(
        "reminder-snoozed",
        "POST",
        f"/reminders/{created['reminder']['id']}/snooze",
        {"on": "2026-11-30 09:00"},
    )
    done = await call(
        "reminder-done", "POST", f"/reminders/{created['reminder']['id']}/done", {"stop": False}
    )
    await call("reminder-restored", "POST", f"/reminders/{done['reminder']['id']}/restore")
    repeating = next(r for r in reminders["reminders"] if r["every"] == "day")
    await call("reminder-done-today", "POST", f"/reminders/{repeating['id']}/done", {"stop": False})
    await call(
        "error-changed-elsewhere",
        "PUT",
        f"/reminders/{first['id']}",
        {"title": "Appeler le comptable demain", "on": "2026-11-27 09:00"},
        412,
        headers=auth(phone, **{"If-Match": '"0000000000000000000000000000000000000000"'}),
    )
    await call("error-invalid", "POST", "/reminders", {"title": "", "on": "2026-11-27"}, 422)
    await call(
        "error-not-editable",
        "PUT",
        f"/reminders/{plain['reminder']['id']}",
        {"title": "Acheter du lait", "on": "2026-11-27"},
        422,
    )
    await call("error-not-found", "GET", "/reminders/no-such-reminder", status=404)

    # Handoffs and tasks (API §6.2, §6.3)
    handoffs = await get("handoffs", "/handoffs", include="done")
    await get("handoffs-mac", "/handoffs", headers=auth(mac))
    by_id = {h["id"]: h for h in handoffs["handoffs"]}
    await get("handoff", "/handoffs/2026-11-26-fix-the-importer")
    await call(
        "handoff-replied",
        "POST",
        "/handoffs/2026-11-26-fix-the-importer/reply",
        {"text": "Only the new ones, from November."},
    )
    await call(
        "error-runs-by-itself",
        "PUT",
        "/handoffs/2026-11-26-upgrade-deps",
        {"title": "x", "body": "y"},
        409,
    )
    new = await call(
        "handoff-created",
        "POST",
        "/handoffs",
        {
            "title": "Relire le module de paiement",
            "repo": "contoso/shop-api",
            "branch": "feat/payments/refunds",
            "goal": "Relire les remboursements partiels.",
            "where_it_stands": "Le cas simple est relu.",
            "next_steps": "Relire `partial.py`.",
            "for": "windows",
            "space": "pro",
        },
        201,
    )
    await call("handoff-done", "POST", f"/handoffs/{new['handoff']['id']}/done")
    assert "2026-11-25-payments-review" in by_id
    await call(
        "handoff-sent-to-assistant", "POST", "/handoffs/2026-11-25-payments-review/assistant"
    )
    salon = "2026-11-24-salon-ideas"
    await call(
        "handoff-updated",
        "PUT",
        f"/handoffs/{salon}",
        {
            "title": "Idées pour le salon",
            "body": "## Goal\nNoter les idées pour le salon.\n\n## Next steps\n"
            "- Mesurer le mur.\n- Choisir la couleur des étagères.\n",
        },
    )
    await call("handoff-canceled", "POST", f"/handoffs/{salon}/cancel")
    restored = await call("handoff-restored", "POST", f"/handoffs/{salon}/restore")
    await call(
        "handoff-launched",
        "POST",
        f"/handoffs/{salon}/launch",
        {"for": "mac", "scope": "edit"},
        headers={**me, "If-Match": restored["handoff"]["rev"]},
    )
    # A run the hub signed whose computer stopped because push did not allow the work, then
    # the user's go with ops. Deleted after, so the other answers stay as they were.
    run = await call(
        None,
        "POST",
        "/handoffs",
        {
            "title": "Ajouter deux secrets en prd",
            "goal": "Ajouter les deux secrets puis redéployer.",
            "next_steps": "Redéployer.",
            "for": "mac",
            "run": "now",
            "scope": "push",
        },
        201,
    )
    run_id = run["handoff"]["id"]
    run_path = f"handoffs/{run_id}.md"
    came_back = (
        github.files[run_path]
        .decode()
        .replace("run: now", "run: now\nstatus: needs-you\nrun_by: mac\nended: 2026-11-26 15:20")
    )
    github.set(
        run_path,
        came_back + "\n## Run on mac, 2026-11-26 15:20 · needs-you\n\nLa portée push "
        "n'autorise pas la production : il faut la note signée de nouveau en ops.\n",
    )
    await app.state.hub_cache.refresh_paths([run_path])
    rescopable = await get("handoff-rescopable", f"/handoffs/{run_id}")
    assert rescopable["handoff"]["rescopable"], rescopable
    await call(
        "handoff-rescoped",
        "POST",
        f"/handoffs/{run_id}/scope",
        {"scope": "ops", "text": "Vas-y, tu as le droit."},
        headers={**me, "If-Match": rescopable["handoff"]["rev"]},
    )
    copied = await call(
        "handoff-copied",
        "POST",
        f"/handoffs/{run_id}/copy",
        {"repo": "sam/lineup-db", "scope": "push"},
        201,
    )
    github.set(
        run_path, github.files[run_path].decode().replace("status: queued", "status: failed")
    )
    await app.state.hub_cache.refresh_paths([run_path])
    failed = await call(None, "GET", f"/handoffs/{run_id}")
    moved = await call(
        "handoff-moved",
        "POST",
        f"/handoffs/{run_id}/scope",
        {"repo": "sam/lineup-api", "branch": "main"},
        headers={**me, "If-Match": failed["handoff"]["rev"]},
    )
    assert moved["replaces"] == run_id, moved
    await get("repos", "/repos")
    for note_id in (copied["handoff"]["id"], moved["handoff"]["id"], run_id):
        await call(None, "DELETE", f"/handoffs/{note_id}", status=204)
    dev = await get("dev", "/dev")
    pr = next(p for p in dev["prs"] if p["attention"])
    await call(
        "handoff-draft",
        "POST",
        "/handoffs/draft",
        {"about": {"kind": "pr", "id": pr["id"]}, "mode": "fix", "for": "windows", "scope": "edit"},
    )
    await get("tasks", "/tasks", include="past")
    tasks = world.fixtures["tasks"]["tasks"]
    repeating_task = next(t for t in tasks if t["every"] == "day" and t["state"] != "past")
    await call("task-skipped", "POST", f"/tasks/{repeating_task['id']}/skip")
    await call("task-canceled", "POST", "/tasks/2026-11-26-gateau/cancel")
    await call("task-moved", "PUT", "/tasks/2026-11-02-veille/space", {"space": "perso"})

    # Dev activity (API §7)
    build = next((b for b in dev["builds"] if b.get("has_steps")), dev["builds"][0])
    await get("dev-build", f"/dev/builds/{build['id']}")
    other = next((b for b in dev["builds"] if not b.get("has_steps")), None)
    if other is not None:
        await get("dev-build-no-steps", f"/dev/builds/{other['id']}")
    await call(
        "dev-pr-acked",
        "PUT",
        f"/dev/prs/{pr['id']}/ack",
        {"until": "2026-12-02", "note": "après la démo"},
    )
    await call("dev-pr-unacked", "DELETE", f"/dev/prs/{pr['id']}/ack")
    await call(
        "dev-pr-parked", "PUT", f"/dev/prs/{pr['id']}/park", {"why": "en attente d'une décision"}
    )
    await call("dev-pr-read", "POST", f"/dev/prs/{pr['id']}/read")
    await call("dev-pr-unparked", "DELETE", f"/dev/prs/{pr['id']}/park")
    # Parked without a reason: `why` is null.
    other_pr = next(p for p in dev["prs"] if p["attention"] and p["id"] != pr["id"])
    await call("dev-pr-parked-no-reason", "PUT", f"/dev/prs/{other_pr['id']}/park", {})
    await call(None, "DELETE", f"/dev/prs/{other_pr['id']}/park")
    await call("dev-prs-ack-all", "POST", "/dev/prs/ack-all", {"repo": pr["repo"]})
    if dev["builds"]:
        first_build = dev["builds"][0]["id"]
        await call("dev-build-acked", "PUT", f"/dev/builds/{first_build}/ack", {"note": "connu"})
        await call("dev-build-unacked", "DELETE", f"/dev/builds/{first_build}/ack")

    # Host actions (API §7.3), on GitHub only.
    by_number = {(p["repo"], p["number"]): p for p in dev["prs"]}
    failing = by_number[("widgets", 412)]
    assert any(c["can_rerun"] for c in failing["checks"]), failing["checks"]
    rerun = next(c for c in failing["checks"] if c["can_rerun"])
    for name, fixture in ((rerun["name"], "dev-check-job"), ("lint", "dev-check-job-passed")):
        check = next(c for c in failing["checks"] if c["name"] == name)
        job_id = int(check["link"].rpartition("/")[2])
        failed = check["state"] == "failed"
        host.jobs[job_id] = actions_job(host.jobs[job_id], name, failed)
        host.logs[job_id] = JOB_LOG
        await get(fixture, f"/dev/prs/{failing['id']}/checks/{name}")
    work_check = next(p for p in dev["prs"] if p["host"] == "ado")
    await get(
        "error-not-github",
        f"/dev/prs/{work_check['id']}/checks/{work_check['checks'][0]['name']}",
        409,
    )
    await call(
        "dev-check-rerun",
        "POST",
        f"/dev/prs/{failing['id']}/checks/rerun",
        {"name": rerun["name"]},
        202,
    )
    await call("dev-pr-approved", "POST", f"/dev/prs/{by_number[('widgets', 431)]['id']}/approve")
    ready = by_number[("widgets", 433)]
    assert ready["can_merge"] and ready["tone"] == "ok" and ready["ack"] is None, ready
    await call("dev-pr-merged", "POST", f"/dev/prs/{ready['id']}/merge", {"method": "squash"})
    failed_run = next(b for b in dev["builds"] if b["host"] == "github" and b["status"] == "failed")
    await call("dev-build-rerun", "POST", f"/dev/builds/{failed_run['id']}/rerun", status=202)
    work_pr = next(p for p in dev["prs"] if p["host"] == "ado")
    await call("error-host-unreachable", "POST", f"/dev/prs/{work_pr['id']}/approve", status=409)
    changes_asked = by_number[("widgets", 430)]
    await call("error-host-refused", "POST", f"/dev/prs/{changes_asked['id']}/merge", status=409)
    app.state.hub_github.actions = False
    await call("error-disabled", "POST", f"/dev/prs/{failing['id']}/approve", status=503)
    app.state.hub_github.actions = True
    host.down = True
    await call("error-upstream", "POST", f"/dev/prs/{failing['id']}/approve", status=502)
    host.down = False
    if dev["issues"]:
        await call("dev-issue-read", "POST", f"/dev/issues/{dev['issues'][0]['id']}/read")
    if dev["reviews"]:
        await call(
            "dev-review-tracked",
            "POST",
            f"/dev/reviews/{dev['reviews'][0]['id']}/track",
            status=201,
        )
    ado = next(p for p in dev["prs"] if p["host"] == "ado")

    # Freshness, settings, notifications
    await call("settings-updated", "PUT", "/settings", {"pro_groups": ["work", "acme"]})
    work = app.state.hub.add_notification(
        "pr.attention",
        ado["id"],
        "pro",
        f"{ado['repo']} #{ado['number']}",
        ado["title"],
        "Conflit à résoudre",
        url=f"hub://pr/{ado['id']}",
    )
    await get("notification", f"/notifications/{work.id}")
    revoked = (await call(None, "GET", "/devices/me", headers=auth(old_ipad)))["device"]
    await call(None, "DELETE", f"/devices/{revoked['id']}", status=204)
    await get("devices", "/devices")
    await call(
        "error-unauthorized", "GET", "/devices/me", headers=auth("hub_" + "x" * 43), status=401
    )

    # The push payloads (API §11.2), made by the server's own code.
    prefs = hub_push.Prefs.of({})
    french = hub_push.strings("fr")
    world.fixtures["push-alert"] = hub_push.alert_payload(
        hub_push._pr_event(
            "pr.attention",
            SimpleNamespace(
                id=failing["id"], repo="widgets", host="github", url=failing["url"], space="perso"
            ),
            "widgets #412",
            hub_push._checks_failed(("build",), french),
            failing["title"],
        ),
        "n_" + _hex(12),
        prefs,
        3,
        french,
    )
    world.fixtures["push-alert-work"] = hub_push.alert_payload(
        hub_push._pr_event(
            "pr.attention",
            SimpleNamespace(
                id=ado["id"], repo=ado["repo"], host="ado", url=ado["url"], space="pro"
            ),
            "",
            "",
        ),
        work.id,
        hub_push.Prefs.of({"hide_work_titles": False}),
        4,
        french,
    )
    world.fixtures["push-silent"] = hub_push.silent_payload(
        ["dev", "reminders", "handoffs"], [work.id]
    )

    # Errors no route above meets.
    await call(
        "error-too-large",
        "POST",
        "/reminders",
        {"title": "Trop long", "on": "2026-11-27", "details": "x" * 40_000},
        413,
    )
    machine, later = sessions_payloads()[-1]
    for message in later["messages"]:
        message["line"] += 40
    later |= {"from_line": 40, "to_line": 40 + len(later["messages"])}
    await call(
        "error-gap",
        "POST",
        "/sessions/ingest",
        {"machine": machine, **later},
        409,
        headers=auth(uploaders[machine]),
    )
    for _ in range(20):
        answer = await client.post(f"{BASE}/devices/pair", json={"code": "WRONG-CODE"})
        if answer.status_code == 429:
            keep("error-rate-limited", answer, 429)
            break
    assert "error-rate-limited" in world.fixtures

    # The server's own refresh: notes from the config repo, GitHub live with its token.
    await call("refresh", "POST", "/refresh", {"sources": ["notes", "github", "ado"]}, 202)

    # Recipe actions, last so the ids drawn for the other fixtures stay the same: an edit
    # and one made on the version before, a delete and its restore, a meal of a recipe, a
    # request to Assistant.
    recipe = world.fixtures["guide-recipe"]["guide"]
    edit = {k: recipe[k] for k in ("title", "description", "duration_minutes", "steps")}
    edit |= {
        "servings": "5 boîtes",
        "ingredients": [*recipe["ingredients"], {"name": "Citron", "quantity": "1", "group": ""}],
    }
    first = {"If-Match": f'"{recipe["rev"]}"'}
    revised = await call(
        "guide-updated", "PUT", f"/guides/{recipe['id']}", edit, headers=auth(phone, **first)
    )
    await call(
        "error-guide-changed",
        "PUT",
        f"/guides/{recipe['id']}",
        edit,
        412,
        headers=auth(phone, **first),
    )
    await call(
        None,
        "DELETE",
        f"/guides/{recipe['id']}",
        status=204,
        headers=auth(phone, **{"If-Match": f'"{revised["guide"]["rev"]}"'}),
    )
    await call("guide-restored", "POST", f"/guides/{recipe['id']}/restore")
    await call(
        "meal-from-recipe",
        "POST",
        "/meals",
        {
            "date": "2026-11-24",
            "time": "12:30",
            "moment": "lunch",
            "text": "",
            "photo": "",
            "tz": "Europe/Paris",
            "recipe": {"id": recipe["id"], "portions": 1.5},
        },
        201,
    )
    asked = await call(
        "assistant-request",
        "POST",
        "/assistant/requests",
        {"text": "Propose-moi une recette avec : courgette, feta, citron. 30 min max."},
        202,
    )
    await asyncio.gather(*list(app.state.assistant_requests._tasks))
    await get("assistant-request-done", f"/assistant/requests/{asked['request']['id']}")

    # Three days later, with the shared PR snapshot unreadable: every source is stale and
    # GitHub's says why, the computers' last uploads are days old.
    SHIFT[0] = timedelta(days=3)
    github.snapshot_down = True
    await get("overview-stale", "/overview")
    await get("dev-stale", "/dev")

    # Images, copied beside the fixtures for MockHubClient.
    images = out / "images"
    images.mkdir(exist_ok=True)
    for path in tools.guides.images_dir.glob("*"):
        shutil.copy(path, images / path.name)
    for face in faces():
        (images / f"{hashlib.sha256(face).hexdigest()}.jpg").write_bytes(face)
    photos = out / "meal-photos"
    photos.mkdir(exist_ok=True)
    for path in tools.meals.photos_dir.glob("*"):
        shutil.copy(path, photos / path.name)


async def generate_empty(world: World, client: httpx.AsyncClient) -> None:
    """A server with nothing yet: no note, no PR, no session, no guide, no meal."""
    agent = {"Authorization": f"Bearer {AGENT_TOKEN}"}
    code = (await client.post(f"{BASE}/pairing-codes", json={"kind": "app"}, headers=agent)).json()
    body = {"code": code["code"], "name": "iPhone", "platform": "ios", "app_version": "1.0 (1)"}
    token = (await client.post(f"{BASE}/devices/pair", json=body)).json()["token"]
    for name, path in (
        ("overview-empty", "/overview"),
        ("dev-empty", "/dev"),
        ("reminders-empty", "/reminders"),
        ("handoffs-empty", "/handoffs"),
        ("tasks-empty", "/tasks"),
        ("sessions-empty", "/sessions"),
        ("guides-empty", "/guides"),
    ):
        world.keep(name, await client.get(f"{BASE}{path}", headers=auth(token)), 200)


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    out = Path(sys.argv[1]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    freeze()
    asyncio.run(run(out))


if __name__ == "__main__":
    main()
