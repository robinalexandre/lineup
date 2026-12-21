"""The one price table behind a coding session's estimated cost (docs/sessions.md, "Cost
and usage"): Anthropic's API list prices in US dollars per million tokens, per model.

A session on a Claude plan is not billed by the token: the figure says what the same tokens
would cost at list price, so it is always shown as an estimate. A model missing here stays
unpriced (its tokens are counted, its cost is not guessed). To update a price, change its
row; to add a model, add a row: `normalize_model` finds it from the ids Claude Code writes
(`claude-opus-5-5`, `claude-sonnet-4-5-20250929`, `claude-3-5-sonnet-20241022`).

The table, the model-id parsing and the long-context rule are ported from Orca (MIT,
stablyai/orca, src/main/claude-usage/claude-model-pricing.ts).
"""

from __future__ import annotations

import re
from dataclasses import dataclass


@dataclass(frozen=True, slots=True)
class Rates:
    """Dollars per million tokens. ``cache_write`` is the 5-minute cache write."""

    input: float
    output: float
    cache_read: float
    cache_write: float
    cache_write_1h: float


@dataclass(frozen=True, slots=True)
class Price:
    rates: Rates
    # A request whose prompt (input, cache read and cache write) is over the threshold is
    # billed whole at the long-context rates.
    long_context: Rates | None = None
    long_context_threshold: int | None = None


def _rates(i: float, o: float, read: float, write: float, write_1h: float) -> Rates:
    return Rates(i, o, read, write, write_1h)


_FABLE_5_2 = Price(_rates(8, 40, 0.2, 10, 16))
_FABLE_5_1 = Price(_rates(10, 50, 0.25, 12.5, 20))
_FABLE_5 = Price(_rates(10, 50, 1, 12.5, 20))
_OPUS_5_5 = Price(_rates(4, 20, 0.2, 5, 8))
_OPUS_5 = Price(_rates(5, 25, 0.5, 6.25, 10))
_OPUS_4_1 = Price(_rates(15, 75, 1.5, 18.75, 30))
_SONNET_5_5 = Price(_rates(2, 10, 0.1, 2.5, 4))
_SONNET_4 = Price(_rates(3, 15, 0.3, 3.75, 6), _rates(6, 22.5, 0.6, 7.5, 12), 200_000)
_SONNET_3 = Price(_rates(3, 15, 0.3, 3.75, 6))

PRICES: dict[str, Price] = {
    "claude-fable-5-2": _FABLE_5_2,
    "claude-mythos-5-2": _FABLE_5_2,
    "claude-fable-5-1": _FABLE_5_1,
    "claude-mythos-5-1": _FABLE_5_1,
    "claude-fable-5": _FABLE_5,
    "claude-mythos-5": _FABLE_5,
    "claude-opus-5-6": _OPUS_5_5,
    "claude-opus-5-5": _OPUS_5_5,
    "claude-opus-5": _OPUS_5,
    "claude-sonnet-5-6": _SONNET_5_5,
    "claude-sonnet-5-5": _SONNET_5_5,
    "claude-sonnet-5": Price(_rates(2, 10, 0.2, 2.5, 4)),
    "claude-opus-4-8": _OPUS_5,
    "claude-opus-4-7": _OPUS_5,
    "claude-opus-4-6": _OPUS_5,
    "claude-opus-4-5": _OPUS_5,
    "claude-opus-4-1": _OPUS_4_1,
    "claude-opus-4": _OPUS_4_1,
    "claude-sonnet-4-6": _SONNET_3,
    "claude-sonnet-4-5": _SONNET_4,
    "claude-sonnet-4": _SONNET_4,
    "claude-sonnet-3-7": _SONNET_3,
    "claude-sonnet-3-5": _SONNET_3,
    "claude-haiku-5-5": Price(
        _rates(0.1, 0.5, 0.01, 0.125, 0.2), _rates(0.5, 2.5, 0.05, 0.625, 1), 100_000
    ),
    "claude-haiku-4-5": Price(_rates(1, 5, 0.1, 1.25, 2)),
    "claude-haiku-3-5": Price(_rates(0.8, 4, 0.08, 1, 1.6)),
    "claude-haiku-3": Price(_rates(0.25, 1.25, 0.03, 0.3, 0.5)),
}

# The prompt sizes past which some model bills a request at its long-context rates.
LONG_CONTEXT_THRESHOLDS: tuple[int, ...] = tuple(
    sorted({p.long_context_threshold for p in PRICES.values() if p.long_context_threshold})
)

_FAMILIES = "fable|mythos|opus|sonnet|haiku"
_FAMILY_FIRST = re.compile(
    rf"(?:^|[^a-z])(?P<family>{_FAMILIES})-(?P<major>\d{{1,2}})"
    r"(?:-(?P<minor>\d{1,2})(?![0-9a-z]))?(?![0-9])"
)
_VERSION_FIRST = re.compile(
    rf"(?:^|[^0-9a-z])(?P<major>\d{{1,2}})(?:-(?P<minor>\d{{1,2}}))?-(?P<family>{_FAMILIES})(?![a-z])"
)


def normalize_model(model: str | None) -> str | None:
    """The table's key for a model id Claude Code wrote, or None when it has no price."""
    if not model:
        return None
    lower = model.lower().strip().replace(".", "-")
    found = _FAMILY_FIRST.search(lower) or _VERSION_FIRST.search(lower)
    if not found:
        return None
    family, major, minor = found.group("family"), found.group("major"), found.group("minor")
    key = (
        f"claude-{family}-{major}"
        if minor is None or minor == "0"
        else f"claude-{family}-{major}-{minor}"
    )
    return key if key in PRICES else None


@dataclass(slots=True)
class Tokens:
    input: int = 0
    output: int = 0
    cache_read: int = 0
    cache_write: int = 0
    cache_write_1h: int = 0

    def add(self, other: Tokens) -> None:
        self.input += other.input
        self.output += other.output
        self.cache_read += other.cache_read
        self.cache_write += other.cache_write
        self.cache_write_1h += other.cache_write_1h


def _priced(rates: Rates, tokens: Tokens) -> float:
    one_hour = min(max(tokens.cache_write_1h, 0), tokens.cache_write)
    return (
        tokens.input * rates.input
        + tokens.output * rates.output
        + tokens.cache_read * rates.cache_read
        + (tokens.cache_write - one_hour) * rates.cache_write
        + one_hour * rates.cache_write_1h
    ) / 1_000_000


def estimate(
    model: str | None, tokens: Tokens, over: dict[int, Tokens] | None = None
) -> float | None:
    """The list price of ``tokens`` on ``model``, in dollars; None when the model has no
    price. ``over`` holds, per threshold of LONG_CONTEXT_THRESHOLDS, the part of the tokens
    from requests whose prompt was over it."""
    key = normalize_model(model)
    if key is None:
        return None
    price = PRICES[key]
    threshold = price.long_context_threshold
    if price.long_context is None or threshold is None or not over or threshold not in over:
        return _priced(price.rates, tokens)
    long = over[threshold]
    short = Tokens(
        tokens.input - long.input,
        tokens.output - long.output,
        tokens.cache_read - long.cache_read,
        tokens.cache_write - long.cache_write,
        tokens.cache_write_1h - long.cache_write_1h,
    )
    return _priced(price.rates, short) + _priced(price.long_context, long)


# What a response of a model missing from the table weighs in a quota split.
_UNPRICED_WEIGHT = _SONNET_3.rates


def weight(model: str | None, tokens: Tokens) -> float:
    """One response's list price, the weight it carries when a rise of the plan's gauge is
    split across the responses that caused it: an Opus answer counts more than a Haiku
    one. A model without a price weighs as a mid-range one rather than nothing."""
    prompt = tokens.input + tokens.cache_read + tokens.cache_write
    over = {threshold: tokens for threshold in LONG_CONTEXT_THRESHOLDS if prompt > threshold}
    price = estimate(model, tokens, over)
    return price if price is not None else _priced(_UNPRICED_WEIGHT, tokens)
