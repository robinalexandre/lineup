"""The one price table behind a coding session's estimated cost (docs/sessions.md, "Cost
and usage"): the API list prices of Anthropic, OpenAI and Google in US dollars per million
tokens, per model, whichever coding agent ran it.

A session on a plan (Claude, ChatGPT, Google) is not billed by the token: the figure says
what the same tokens would cost at list price, so it is always shown as an estimate. A model
missing here stays unpriced (its tokens are counted, its cost is not guessed). To update a
price, change its row; to add a model, add a row. `normalize_model` finds a Claude one from
the ids the agents write (`claude-opus-5-5`, `claude-sonnet-4-5-20250929`,
`claude-3-5-sonnet-20241022`) and any other by its exact id, a provider's prefix and a
release date aside (`openai/gpt-5.4-2026-03-05`): a variant nobody priced is never taken for
its neighbour.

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


def _openai(i: float, o: float, read: float | None = None, write: float | None = None) -> Rates:
    """OpenAI's columns: a model with no cached or cache write price is billed at its input
    price for those; the longer cache write (12 hours) costs 2.5 times the input."""
    long_write = i if write is None else 2.5 * i
    return Rates(i, o, i if read is None else read, i if write is None else write, long_write)


def _openai_long(
    i: float, o: float, read: float | None = None, write: float | None = None
) -> Price:
    """A model with a long-context tier: past 272,000 input tokens (cached ones included),
    the whole request costs twice the input and one and a half times the output."""
    long = _openai(2 * i, 1.5 * o, read and 2 * read, write and 2 * write)
    return Price(_openai(i, o, read, write), long, 272_000)


# https://developers.openai.com/api/docs/pricing, standard tier, read on 2026-12-26.
OPENAI_PRICES: dict[str, Price] = {
    "gpt-6.3-astra": _openai_long(8, 40, 0.4, 10),
    "gpt-6.2-astra": _openai_long(8, 40, 0.4, 10),
    "gpt-6.2-sol": _openai_long(2, 10, 0.1, 2.5),
    "gpt-6.1-sol": _openai_long(2, 10, 0.1, 2.5),
    "gpt-6.1-terra": _openai_long(1, 5, 0.05, 1.25),
    "gpt-6-astra": _openai_long(10, 50, 1, 12.5),
    "gpt-6-sol": _openai_long(2, 10, 0.2, 2.5),
    "gpt-6-luna": _openai_long(0.1, 0.5, 0.01, 0.125),
    "gpt-5.6-sol": _openai_long(5, 30, 0.5, 6.25),
    "gpt-5.6-terra": _openai_long(2, 12, 0.2, 2.5),
    "gpt-5.6-luna": _openai_long(0.2, 1.2, 0.02, 0.25),
    "gpt-5.5": _openai_long(5, 30, 0.5),
    "gpt-5.5-pro": _openai_long(30, 180),
    "gpt-5.4": _openai_long(2.5, 15, 0.25),
    "gpt-5.4-pro": _openai_long(30, 180),
    "gpt-5.4-mini": Price(_openai(0.75, 4.5, 0.075)),
    "gpt-5.4-nano": Price(_openai(0.2, 1.25, 0.02)),
    "gpt-5.3-codex": Price(_openai(1.75, 14, 0.175)),
    "gpt-5.2": Price(_openai(1.75, 14, 0.175)),
    "gpt-5.2-pro": Price(_openai(21, 168)),
    "gpt-5.1": Price(_openai(1.25, 10, 0.125)),
    "gpt-4.1": Price(_openai(2, 8, 0.5)),
    "gpt-4.1-mini": Price(_openai(0.4, 1.6, 0.1)),
}


def _gemini(i: float, o: float, read: float) -> Rates:
    """Google bills a cache write as plain input (the storage of an explicit cache, by the
    hour, is not in a session's tokens)."""
    return Rates(i, o, read, i, i)


_GEMINI_FLASH = Price(_gemini(1.5, 7.5, 0.15))

# https://cloud.google.com/vertex-ai/generative-ai/pricing, standard tier, global endpoint,
# text, read on 2026-12-26. Gemini 3.6, 3.7 and 3.8 Flash are at half price until the end of
# 2026: the prices below are those from 2027-01-01.
GEMINI_PRICES: dict[str, Price] = {
    "gemini-3.8-flash": _GEMINI_FLASH,
    "gemini-3.7-flash": _GEMINI_FLASH,
    "gemini-3.6-flash": _GEMINI_FLASH,
    "gemini-3.5-flash": Price(_gemini(1.5, 9, 0.15)),
    "gemini-3.5-flash-lite": Price(_gemini(0.3, 2.5, 0.03)),
    "gemini-3.1-pro-preview": Price(_gemini(2, 12, 0.2), _gemini(4, 18, 0.4), 200_000),
    "gemini-3.1-flash-lite": Price(_gemini(0.25, 1.5, 0.025)),
    # Its output price: https://blog.google/products/gemini/gemini-3-flash/.
    "gemini-3-flash-preview": Price(_gemini(0.5, 3, 0.05)),
    "gemini-2.5-pro": Price(_gemini(1.25, 10, 0.125), _gemini(2.5, 15, 0.25), 200_000),
    "gemini-2.5-flash": Price(_gemini(0.3, 2.5, 0.03)),
    "gemini-2.5-flash-lite": Price(_gemini(0.1, 0.4, 0.01)),
}

PRICES |= OPENAI_PRICES | GEMINI_PRICES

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

# What an agent adds to a provider's id: a release date, and Cursor's settings in brackets.
_SUFFIX = re.compile(r"(?:-\d{4}-\d{2}-\d{2}|-\d{8})?(?:\[[^\]]*\])?$")


def normalize_model(model: str | None) -> str | None:
    """The table's key for a model id an agent wrote, or None when it has no price."""
    if not model:
        return None
    exact = _SUFFIX.sub("", model.lower().strip().rpartition("/")[2], count=1)
    if exact in OPENAI_PRICES or exact in GEMINI_PRICES:
        return exact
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
