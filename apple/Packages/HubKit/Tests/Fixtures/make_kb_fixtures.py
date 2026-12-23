"""Writes responses/kb-graph.json: a synthetic knowledge graph of 262 invented fiches in
11 groups, shaped like `GET /kb/graph` (docs/hub-api.md §14.4).

The first 20 fiches are the hand-written ones the API tests and kb-note.json rely on; they
keep their ids, edges and places. Everything else is generated from a fixed seed, so the
file is the same on every run. No real note is used.

    python3 apple/Packages/HubKit/Tests/Fixtures/make_kb_fixtures.py
"""

from __future__ import annotations

import hashlib
import json
import math
import random
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "responses" / "kb-graph.json"
TOTAL = 262

# id, label topics, space, root, folder, project, target size, centroid, radius, title pieces.
GROUPS = [
    (
        "c1",
        ["release", "ci"],
        "pro",
        "memory-repos",
        "github.com/acme/widgets",
        "widgets",
        37,
        (0.55, 0.20, -0.30),
        0.22,
        [
            "Release train",
            "Canary rollout",
            "Changelog",
            "Build cache",
            "Tag naming",
            "Hotfix branch",
            "Version bump",
            "Signing step",
            "Artifact upload",
            "Nightly build",
            "Flaky job",
            "Matrix build",
            "Runner image",
        ],
    ),
    (
        "c2",
        ["search", "shop"],
        "pro",
        "memory-repos",
        "github.com/acme/shop",
        "shop",
        31,
        (-0.50, 0.35, 0.25),
        0.21,
        [
            "Search ranking",
            "Synonym list",
            "Facet counts",
            "Typo tolerance",
            "Autocomplete",
            "Index rebuild",
            "Query cache",
            "Stop words",
            "Price filter",
            "Sort order",
            "Result paging",
        ],
    ),
    (
        "c3",
        ["security", "infra"],
        "pro",
        "knowledge",
        "",
        "knowledge",
        41,
        (0.10, -0.55, 0.45),
        0.24,
        [
            "Token scope",
            "Firewall rule",
            "Audit log",
            "Key rotation",
            "TLS renewal",
            "Secret store",
            "Login throttle",
            "Backup encryption",
            "SSH access",
            "Dependency audit",
            "Session expiry",
            "CSP header",
        ],
    ),
    (
        "c4",
        ["cooking", "health"],
        "perso",
        "knowledge",
        "",
        "knowledge",
        14,
        (-0.25, -0.30, -0.60),
        0.19,
        [
            "Batch cooking",
            "Protein snack",
            "Bread starter",
            "Spice drawer",
            "Soup base",
            "Oven timing",
            "Tea ritual",
        ],
    ),
    (
        "c5",
        ["api", "pagination"],
        "pro",
        "memory-repos",
        "github.com/acme/api",
        "api",
        29,
        (0.70, -0.20, 0.35),
        0.20,
        [
            "Cursor paging",
            "Rate limit header",
            "Error envelope",
            "Idempotency key",
            "Webhook retry",
            "Version prefix",
            "Field naming",
            "Bulk endpoint",
            "ETag check",
            "Timeout budget",
        ],
    ),
    (
        "c6",
        ["mobile", "offline"],
        "pro",
        "memory-repos",
        "github.com/acme/mobile",
        "mobile",
        26,
        (-0.15, 0.65, -0.40),
        0.20,
        [
            "Offline queue",
            "Sync conflict",
            "Push token",
            "Background fetch",
            "Image cache",
            "Deep link",
            "Widget refresh",
            "Launch time",
            "Dark mode",
            "Haptic pattern",
        ],
    ),
    (
        "c7",
        ["data", "backups"],
        "pro",
        "memory-folders",
        "Projects/Atlas",
        "atlas",
        24,
        (-0.70, -0.25, 0.10),
        0.20,
        [
            "Nightly dump",
            "Restore drill",
            "Retention rule",
            "Schema change",
            "Migration step",
            "Vacuum job",
            "Replica lag",
            "Export format",
            "Disk alert",
        ],
    ),
    (
        "c8",
        ["design", "typography"],
        "pro",
        "memory-folders",
        "Projects/Atlas",
        "atlas",
        20,
        (0.30, 0.70, 0.30),
        0.18,
        [
            "Type scale",
            "Spacing grid",
            "Icon weight",
            "Colour token",
            "Empty state",
            "Motion curve",
            "Dark palette",
            "Focus ring",
        ],
    ),
    (
        "c9",
        ["agents", "prompts"],
        "pro",
        "memory",
        "",
        "memory",
        18,
        (0.05, 0.10, 0.85),
        0.18,
        [
            "Prompt length",
            "Tool budget",
            "Review loop",
            "Handoff note",
            "Memory file",
            "Context limit",
            "Plan first",
        ],
    ),
    (
        "c10",
        ["garden", "watering"],
        "perso",
        "knowledge",
        "",
        "knowledge",
        10,
        (-0.45, -0.70, -0.20),
        0.16,
        ["Tomato stakes", "Drip line", "Compost turn", "Seed tray", "Frost cover", "Mulch layer"],
    ),
    (
        "c11",
        ["sailing", "weather"],
        "pro",
        "memory-folders",
        "Projects/Harbor",
        "harbor",
        12,
        (0.60, 0.45, -0.65),
        0.17,
        [
            "Tide table",
            "Wind window",
            "Mooring check",
            "Sail repair",
            "Forecast source",
            "Crew list",
        ],
    ),
]

SUFFIXES = [
    "needs a review first",
    "is owned by the platform team",
    "runs before the deploy",
    "stays under two minutes",
    "is checked every morning",
    "keeps its own log",
    "has a manual fallback",
    "waits for green CI",
    "is documented in the wiki",
    "must not block the release",
    "is tracked in the weekly notes",
    "uses the shared preset",
    "is the source of truth",
    "follows the naming rule",
    "is retried three times",
    "breaks on large inputs",
    "is cheaper in batches",
    "was simplified in March",
    "is behind a feature flag",
    "needs a second pair of eyes",
]

PERSO_SUFFIXES = [
    "works best on Sundays",
    "keeps a week",
    "needs a cool spot",
    "starts the night before",
    "is done in a big pot",
    "takes twenty minutes",
    "goes in the blue box",
    "is better in the morning",
    "needs a fresh batch",
    "follows the season",
    "is written on the fridge",
    "uses the small pan",
]

TYPES = (
    ["project"] * 38
    + ["feedback"] * 27
    + ["fact"] * 12
    + ["reference"] * 12
    + ["decision"] * 9
    + ["howto", "event"]
)
EXTRA_TOPICS = {
    "c1": ["build", "deploy", "changelog"],
    "c2": ["ranking", "index"],
    "c3": ["tokens", "audit", "tls"],
    "c4": ["meal-prep", "breakfast"],
    "c5": ["http", "webhooks", "errors"],
    "c6": ["sync", "push", "widgets"],
    "c7": ["postgres", "restore"],
    "c8": ["tokens", "colour", "motion"],
    "c9": ["review", "memory"],
    "c10": ["compost", "seeds"],
    "c11": ["tides", "forecast"],
}


# The edges of the 20 hand-written fiches (their nodes are read back from the file).
BASE_LINKS = [
    (0, 1),
    (1, 2),
    (3, 0),
    (4, 2),
    (5, 1),
    (6, 7),
    (6, 8),
    (9, 10),
    (11, 12),
    (14, 11),
    (13, 14),
    (16, 17),
    (18, 16),
    (12, 3),
]
BASE_SIMILAR = [(8, 7, 0.71), (17, 19, 0.58), (4, 0, 0.63), (15, 11, 0.6)]


def rev(text: str) -> str:
    return hashlib.sha256(text.encode()).hexdigest()[:12]


def slug(text: str) -> str:
    out = "".join(c if c.isalnum() else "-" for c in text.lower())
    while "--" in out:
        out = out.replace("--", "-")
    return out.strip("-")


def main() -> None:
    original = json.loads(OUT.read_text())["graph"]
    base_nodes = original["nodes"][:20]
    base_links = BASE_LINKS
    base_similar = BASE_SIMILAR

    rng = random.Random(20261126)  # noqa: S311 - seeded on purpose: the fixture stays stable
    nodes = [dict(node) for node in base_nodes]
    for node in nodes:
        # One fiche with a picture: the mock serves a drawing for it.
        node["media"] = ["image"] if node["id"] == "lentil-curry" else []
    used = {node["id"] for node in nodes}
    members: dict[str, list[int]] = {g[0]: [] for g in GROUPS}
    for index, node in enumerate(nodes):
        members[node["cluster"]].append(index)

    day0 = 20_000  # 2024-10-05
    for group in GROUPS:
        gid, topics, space, root, folder, project, size, centroid, radius, pieces = group
        suffixes = PERSO_SUFFIXES if space == "perso" else SUFFIXES
        while len(members[gid]) < size:
            title = f"{rng.choice(pieces)} {rng.choice(suffixes)}"
            ident = slug(title)
            if ident in used or "tuesday" in ident or "runbook" in ident:
                continue
            used.add(ident)
            kind = "reference" if space == "perso" and rng.random() < 0.4 else rng.choice(TYPES)
            extra = EXTRA_TOPICS[gid]
            node_topics = [topics[0]] + rng.sample(topics[1:] + extra, k=rng.randint(0, 2))
            spread = radius * 0.62
            pos = [round(centroid[i] + rng.gauss(0, spread), 4) for i in range(3)]
            created_day = day0 + rng.randint(240, 780)
            created = _date(created_day)
            expired = rng.random() < 0.025
            valid_until = (
                _date(created_day + rng.randint(60, 400))
                if expired or rng.random() < 0.06
                else None
            )
            if valid_until and not expired and valid_until <= "2026-11-26":
                valid_until = "2027-03-01"
            if expired:
                valid_until = _date(min(created_day + 90, day0 + 770))
            trust = (
                "agent"
                if rng.random() < 0.35
                else ("third-party" if rng.random() < 0.04 else "user")
            )
            nodes.append(
                {
                    "id": ident,
                    "title": title[0].upper() + title[1:],
                    "type": kind,
                    "space": space,
                    "trust": trust,
                    "root": root,
                    "folder": folder,
                    "project": project,
                    "topics": node_topics,
                    "created": created,
                    "valid_until": valid_until,
                    "expired": expired,
                    "chars": rng.randint(180, 4200),
                    "rev": rev(ident + title),
                    "degree": 0,
                    "weight": 0.0,
                    "cluster": gid,
                    "pos": pos,
                }
            )
            members[gid].append(len(nodes) - 1)

    assert len(nodes) == TOTAL, len(nodes)
    # acme-deploy-window and protein-targets: their neighbours are asserted by tests.
    frozen = {0, 16}
    links = set(base_links)
    similar: dict[tuple[int, int], float] = {(a, b): s for a, b, s in base_similar}

    def free(i: int) -> bool:
        return i not in frozen

    for indices in members.values():
        pool = [i for i in indices if free(i)]
        for i in pool:
            if i < 20 and rng.random() < 0.5:
                continue
            for _ in range(rng.choice([0, 1, 1, 2, 2])):
                j = rng.choice(pool)
                if j != i and (j, i) not in links:
                    links.add((i, j))
    cross = [i for i in range(20, TOTAL)]
    for _ in range(26):
        i, j = rng.sample(cross, 2)
        if nodes[i]["cluster"] != nodes[j]["cluster"]:
            links.add((i, j))

    def distance(i: int, j: int) -> float:
        return math.dist(nodes[i]["pos"], nodes[j]["pos"])

    linked = {frozenset(pair) for pair in links}
    for i in range(20, TOTAL):
        nearest = sorted((distance(i, j), j) for j in range(TOTAL) if j != i and free(j))[:3]
        for d, j in nearest:
            key = (min(i, j), max(i, j))
            if frozenset(key) in linked or key in similar or (key[1], key[0]) in similar:
                continue
            score = round(max(0.55, min(0.9, 0.93 - d * 1.6 + rng.uniform(-0.04, 0.04))), 2)
            if rng.random() < 0.62:
                similar[key] = score

    degree = [0] * TOTAL
    for a, b in links:
        degree[a] += 1
        degree[b] += 1
    sim_count = [0] * TOTAL
    for a, b in similar:
        sim_count[a] += 1
        sim_count[b] += 1
    raw = [math.sqrt(degree[i] + 0.5 * sim_count[i]) for i in range(TOTAL)]
    top = max(raw)
    for i, node in enumerate(nodes):
        node["degree"] = degree[i]
        node["weight"] = round(raw[i] / top, 2)

    clusters = []
    for group in GROUPS:
        gid, topics = group[0], group[1]
        indices = members[gid]
        centre = [
            round(sum(nodes[i]["pos"][k] for i in indices) / len(indices), 2) for k in range(3)
        ]
        spread = sorted(math.dist(nodes[i]["pos"], centre) for i in indices)
        radius = round(spread[int(len(spread) * 0.8) - 1], 2)
        counts: dict[str, int] = {}
        for i in indices:
            for topic in nodes[i]["topics"]:
                counts[topic] = counts.get(topic, 0) + 1
        third = [
            t for t, _ in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0])) if t not in topics
        ][:1]
        spaces: dict[str, int] = {}
        for i in indices:
            spaces[nodes[i]["space"]] = spaces.get(nodes[i]["space"], 0) + 1
        clusters.append(
            {
                "id": gid,
                "label": " · ".join(topics),
                "topics": topics + third,
                "size": len(indices),
                "centroid": centre,
                "radius": radius,
                "spaces": spaces,
            }
        )

    types: dict[str, int] = {}
    spaces_total: dict[str, int] = {}
    folders: dict[tuple[str, str, str], int] = {}
    topics_total: dict[str, int] = {}
    for node in nodes:
        types[node["type"]] = types.get(node["type"], 0) + 1
        spaces_total[node["space"]] = spaces_total.get(node["space"], 0) + 1
        key = (node["root"], node["folder"], node["project"])
        folders[key] = folders.get(key, 0) + 1
        for topic in node["topics"]:
            topics_total[topic] = topics_total.get(topic, 0) + 1

    graph = {
        "rev": rev(json.dumps(nodes, sort_keys=True)),
        "layout": original["layout"],
        "nodes": nodes,
        "links": sorted([list(pair) for pair in links]),
        "similar": sorted([[a, b, s] for (a, b), s in similar.items()]),
        "clusters": clusters,
        "facets": {
            "types": dict(sorted(types.items(), key=lambda kv: -kv[1])),
            "spaces": spaces_total,
            "folders": [
                {"root": r, "folder": f, "project": p, "notes": n}
                for (r, f, p), n in sorted(folders.items(), key=lambda kv: -kv[1])
            ],
            "topics": [
                {"topic": t, "notes": n}
                for t, n in sorted(topics_total.items(), key=lambda kv: (-kv[1], kv[0]))
            ],
        },
        "counts": {
            "notes": TOTAL,
            "links": len(links),
            "similar": len(similar),
            "dangling": 4,
            "skipped": 0,
        },
    }
    answer = {
        "graph": graph,
        "sources": {
            "kb": {
                "refreshed_at": "2026-11-26T14:26:00Z",
                "refreshed_by": "kb",
                "stale": False,
                "notes": TOTAL,
                "errors": [],
            }
        },
    }
    OUT.write_text(json.dumps(answer, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(
        f"{OUT.name}: {TOTAL} fiches, {len(links)} liens, {len(similar)} proches,"
        f" {len(clusters)} groupes"
    )


def _date(day: int) -> str:
    import datetime

    return (datetime.date(1970, 1, 1) + datetime.timedelta(days=day)).isoformat()


if __name__ == "__main__":
    main()
