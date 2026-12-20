"""What a live run of the iPhone app against a real GitHub sandbox found (December 2026)."""

from types import SimpleNamespace

import httpx

from lineup_agent import hub_github, hub_prs, hub_repos, hub_sessions_remote
from lineup_agent.dev_providers import ProviderBlocked, ProviderRefused, address_refused


def _pull(mergeable_state: str) -> dict:
    repo = {"full_name": "me/sandbox"}
    return {
        "title": "feat: add power",
        "state": "open",
        "user": {"login": "me"},
        "head": {"ref": "feat/power", "sha": "abc", "repo": repo},
        "base": {"ref": "main", "repo": repo},
        "mergeable_state": mergeable_state,
        "updated_at": "2026-12-20T20:00:00Z",
    }


GREEN = {"test": {"name": "test", "state": "passed", "required": True}}


def test_a_nat64_address_is_judged_by_the_ipv4_address_inside():
    # An IPv6-only network writes api.github.com's 140.82.121.5 as 64:ff9b::8c52:7905.
    assert address_refused("64:ff9b::8c52:7905", False) is None
    assert address_refused("64:ff9b::7f00:1", False) is not None
    assert address_refused("64:ff9b::a9fe:a9fe", False) is not None
    assert address_refused("64:ff9b::a00:1", False) == "a private address"


def test_a_clean_pr_waits_for_the_merge_without_an_approval():
    seen = hub_github.seen_from(_pull("clean"), [], [], [], GREEN)
    assert seen["mergeable"] is True
    assert hub_github.waiting_for(seen) == "the merge"
    assert hub_prs.waiting_for(seen) == "the merge"


def test_a_pr_whose_rules_ask_a_review_still_waits_for_one():
    seen = hub_github.seen_from(_pull("blocked"), [], [], [], GREEN)
    assert "mergeable" not in seen
    assert hub_github.waiting_for(seen) == "a review"
    assert hub_prs.waiting_for(seen) == "a review"


def test_a_refused_write_says_what_github_refused():
    resp = httpx.Response(
        422,
        json={
            "message": "Unprocessable Entity",
            "errors": ["Can not approve your own pull request"],
        },
    )
    assert hub_github._message(resp) == "HTTP 422: Can not approve your own pull request"
    plain = httpx.Response(422, json={"message": "Validation Failed"})
    assert hub_github._message(plain) == "HTTP 422: Validation Failed"


def test_the_servers_own_refusal_to_call_a_host_is_not_a_refused_token():
    assert hub_repos._token_refused(ProviderRefused(401, "bad token"))
    assert not hub_repos._token_refused(ProviderBlocked(403, "reserved address"))
    assert hub_repos._host_error(ProviderBlocked(403, "x"), "w").code == "host_refused"


def _request_with(seen: dict | None, monkeypatch) -> object:
    states = {} if seen is None else {"sandbox-3-x": SimpleNamespace(seen=seen)}
    view = SimpleNamespace(status={"states": states})
    from lineup_agent import hub_dev

    monkeypatch.setattr(hub_dev, "dev_view_now", lambda request: view)
    monkeypatch.setattr(hub_prs, "record_name", lambda url: "sandbox-3-x")
    return object()


def test_a_pr_the_hub_read_as_a_branch_of_its_own_repo_is_not_a_fork(monkeypatch):
    request = _request_with({"fork": False}, monkeypatch)
    assert (
        hub_sessions_remote._fork_by_record(request, "https://github.com/me/sandbox/pull/3")
        is False
    )


def test_a_pr_from_a_fork_or_without_a_record_stays_untrusted(monkeypatch):
    url = "https://github.com/me/sandbox/pull/3"
    assert hub_sessions_remote._fork_by_record(_request_with({"fork": True}, monkeypatch), url)
    assert hub_sessions_remote._fork_by_record(_request_with({}, monkeypatch), url)
    assert hub_sessions_remote._fork_by_record(_request_with(None, monkeypatch), url)


def test_without_a_dev_activity_a_pr_stays_untrusted(monkeypatch):
    from lineup_agent import hub_dev

    def broken(request):
        raise RuntimeError("no dev activity")

    monkeypatch.setattr(hub_dev, "dev_view_now", broken)
    assert hub_sessions_remote._fork_by_record(object(), "https://github.com/me/sandbox/pull/3")
