#!/usr/bin/env python3
"""Sends this computer's Claude Code transcripts to the Hub (docs/hub-api.md §8).

Hook entry points (they never block a session: a time budget, a watchdog one second past
it, errors go to a log, exit 0):

    upload --hook       Stop hook: sends what the transcripts gained since the last run.
    open --hook         SessionStart / SessionEnd hook: the sessions open now.
    live --hook         UserPromptSubmit, PermissionRequest, Notification, Stop… hooks:
                        what the session does now (working, needs you, done, failed).

By hand:

    pair --url URL --code CODE   stores this computer's uploader token.
    hooks install | uninstall    adds this script's hooks to settings.json, or takes them
                                 out; the user's own hooks stay.
    backfill --days N            sends the history of the last N days.
    status [--check] [--json]    what was sent, what waits, the last error.
    preview TRANSCRIPT           prints what would be sent for one transcript.

Only messages and tool names leave the computer: no tool output, no thinking, no image.
Every text is redacted here first ([secret]); the server redacts again.

Each coding agent is read by its own adapter, all sent in the same message shape: Claude
Code's transcripts (``~/.claude/projects``), Codex CLI's rollouts (``$CODEX_HOME/sessions``,
``~/.codex`` by default), and the sessions of Gemini CLI, GitHub Copilot CLI, Cursor and
OpenCode. None of them is needed. Only Claude Code calls the hooks above: for the others the
background program (``session_remote.py run``, kept running by ``service install``) looks for
what changed and says what each session does (``AgentWatch``).

Standard library only, Python 3.9 or later, on macOS, Linux and Windows (Git Bash).
"""

from __future__ import annotations

import argparse
import binascii
import bisect
import contextlib
import copy
import gzip
import hashlib
import io
import json
import math
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
from collections.abc import Iterator
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

VERSION = "1.9"
BUDGET_SECONDS = 5.0
MAX_TEXT = 20_000
# How much of one user line is read for framing and command tags; the rest is dropped.
SCAN_LIMIT = 1 << 20
MAX_LABEL = 120
MAX_LAST_PROMPT = 140
MAX_BRANCHES = 20
MAX_BATCH_MESSAGES = 2000
# Uncompressed JSON per request; the server takes 32 MiB inflated, 8 MiB compressed.
MAX_BATCH_BYTES = 6 * 1024 * 1024
FIRST_RUN_WINDOW = 24 * 3600
LOG_LIMIT = 256 * 1024
LOCK_STALE_SECONDS = 120
MAX_GAP_RETRIES = 3
HEAD_BYTES = 4096
USER_AGENT = f"session-upload/{VERSION}"
URL_OVERRIDE = "SESSION_UPLOAD_HUB_URL"
# A hook command is ended this long after its budget, whatever it is doing.
HARD_DEADLINE_GRACE = 1.0
MIN_SOCKET_TIMEOUT = 0.25
CHECK_EVERY_LINES = 200
STATE_EVERY_SECONDS = 2.0
MAX_FAILURES = 3
FAILURE_BACKOFF = 24 * 3600
# An ingest that answers this fast lets a batch shrunk by a timeout grow again.
FAST_POST_SECONDS = 1.0
# After two runs in a row that could not reach the Hub, the next runs wait 1 to 5 minutes.
UNREACHABLE_PAUSE = 60.0
MAX_UNREACHABLE_PAUSE = 300.0
# The Hub ingests only transcripts named by a lower-case UUID (hub_sessions._INGEST_SESSION_ID).
SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
# A response's tokens and an edit's lines, as the Hub takes them (API §8.2).
MAX_TOKENS = 10**9
MAX_EDIT_LINES = 10**7
# The plan's windows (API §8.6): sent when they changed, at most once a minute, and again
# every ten minutes while Claude Code keeps showing them, so the Hub knows they are fresh.
LIMIT_WINDOWS = ("five_hour", "seven_day")
LIMITS_MIN_GAP = 60.0
LIMITS_REFRESH = 600.0
# A Hub without the route (404) is asked again a day later.
LIMITS_UNSUPPORTED_PAUSE = 24 * 3600.0
# The live state (API §8.7): a change is sent at once, the same state again as a
# heartbeat only (working every two minutes, a wait or an end every ten), never more than
# a request a second on average; a Hub without the route is asked again a day later. A
# hook works for two seconds at most.
LIVE_HEARTBEAT = 120.0
LIVE_REPEAT = 600.0
LIVE_PER_MINUTE = 60
LIVE_UNSUPPORTED_PAUSE = 24 * 3600.0
LIVE_BUDGET = 2.0


# --- Redaction -------------------------------------------------------------------------

# The rules are src/lineup_agent/redaction.py's, the server's own:
# scripts/vendor_redaction.py copies them here and tests/test_redaction.py checks both
# copies are the same.

# --- shared redaction: begin (byte for byte in clients/session_upload/session_upload.py) ---

MASK = "[secret]"
# How many more times a text a mask was written into is read again.
_PASSES = 3
# What the rules write while they run: a Unicode noncharacter, dropped from the input first,
# so a mask already in the text (from the uploader, or an earlier pass) is told apart from
# one written now, and `holds_secret` knows whether any rule fired.
_HOLD = "\ufdd0"
_MASKS = frozenset({MASK, "[redacted]", _HOLD})
# Called with the error when a text could not be redacted and was masked whole.
_FAILURE_HOOKS: list = []

# What the rules read (`_seen`): control and format characters dropped but blanks and ESC
# (an ANSI colour stays readable), compatibility forms folded (a no-break space, a
# full-width colon), and Greek or Cyrillic look-alikes inside a Latin word read as Latin.
_HIDDEN_ASCII = re.compile(r"[\x00-\x08\x0e-\x1a\x7f]")
_IGNORED = frozenset("\u034f\u115f\u1160\u17b4\u17b5\u180b\u180c\u180d\u180e\u180f\u3164\uffa0")
# A colour or cursor sequence (`ESC[01;31m`, `ESC[K`): read as nothing, so it never parts a
# name from its sign or splits a token (`grep --color`).
_CSI = re.compile(r"\x1b\[[0-9;?]{0,32}[ -/]{0,4}[@-~]")
# Spellings that write a character another way: Markdown's `\_`, a percent escape, an HTML
# entity, JSON's `\u0022`. The rules also read the text with them written out.
_ENCODED = re.compile(
    r"\\[_*\-]|%(?:3[DdFfAa]|2[02267CcDdEe]|5[Ff]|7[BbDd]|0[AaDd])"
    r"|&(?:#[0-9]{1,5}|#[xX][0-9A-Fa-f]{1,4}|quot|apos|amp|lt|gt|equals|lowbar|colon|hyphen);"
    r"|\\u00[0-7][0-9A-Fa-f]|\\x0[AaDd]"
)
_ENTITIES = {
    "quot": '"',
    "apos": "'",
    "amp": "&",
    "lt": "<",
    "gt": ">",
    "equals": "=",
    "lowbar": "_",
    "colon": ":",
    "hyphen": "-",
}
_LOOK_ALIKES = str.maketrans(
    "аеорсухіјѕԁԛԝАВЕКМНОРСТХІЈЅαοριυνΑΒΕΖΗΙΚΜΝΟΡΤΥΧ",
    "aeopcyxijsdqwABEKMHOPCTXIJSaopiuvABEZHIKMNOPTYX",
)
_LETTER_RUN = re.compile(r"[A-Za-z\u0370-\u03ff\u0400-\u052f]+")
# A run of blanks is read as at most this long (a wide column of aligned output), so the
# rules' bounded runs reach what comes after any run, and no run is long enough to cost.
_BLANK_RUN = 32
_LONG_BLANKS = re.compile(rf"([^\S\r\n]{{{_BLANK_RUN}}})[^\S\r\n]+")

# A private key block, whole: up to its END line; without one, the header and the lines
# right after it that read as a key's (base64, PEM's own fields), written out or escaped
# (`\n` in JSON), quoted (`> `), numbered, or folded on one line, so a text that only names
# the header keeps the rest. A run of dashes is tried only where it starts: from each dash
# inside it, it is quadratic.
_DASHES = r"(?:(?<![-–—])-{3,}|(?<![-–—])[-–—]*[–—][-–—]*)"
_PEM_KEY = r"(?i:PRIVATE(?:[ \t]{1,4}|[ \t]*\r?\n[ \t]*)KEY(?: BLOCK)?)[-–—]*"
_PEM_BEGIN = rf"{_DASHES}[ \t]?(?i:BEGIN)[A-Za-z0-9 ]{{0,40}}?{_PEM_KEY}"
_PEM_END_LINE = rf"{_DASHES}[ \t]?(?i:END)[A-Za-z0-9 ]{{0,40}}?{_PEM_KEY}"
_KEY_BREAK = r"(?:\r?\n|(?:\\{1,3}r)?\\{1,3}n|<br[ \t]*/?>|%0[dD]?%0[aA])"
_KEY_PREFIX = r"(?:>[ \t>]*|[0-9]{1,6}[ \t]*[:|\t][ \t]*|//[ \t]*|#[ \t]*)?"
_PEM_HEAD = re.compile(_PEM_BEGIN)
_PEM_END = re.compile(_PEM_END_LINE)
_KEY_LINES = re.compile(
    rf"(?:[ \t]+[A-Za-z0-9+/=]{{16,}})*(?:(?:{_KEY_BREAK}[ \t]*{_KEY_PREFIX}"
    rf"(?:[A-Za-z0-9+/]+={{0,2}}|(?:Proc-Type|DEK-Info|Comment):[^\n\\]*)?"
    rf"|[ \t]+(?=[A-Za-z0-9+/]{{40}})[A-Za-z0-9+/]+={{0,2}})"
    rf"[ \t\r]*(?={_KEY_BREAK}|\Z|[\"'`<]|[ \t]+[A-Za-z0-9+/]{{40}}))*"
)
_BASE64_LINE = re.compile(r"[ \t]*[A-Za-z0-9+/=]+[ \t\r]*")
_BASE64_CHARS = frozenset("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=\\")
# PuTTY's private lines, up to the MAC line.
_PPK = re.compile(r"Private-Lines:[ \t]*[0-9]+[\s\S]*?(?:Private-MAC:[^\n]*|\Z)")
# A PEM block written in base64 (`LS0tLS1CRUdJTi` is `-----BEGIN`): a kubeconfig's
# `client-key-data`, a key file piped to `base64 -d`. Only a private one is masked.
_B64_PEM = re.compile(r"LS0tLS1CRUdJTi[A-Za-z0-9+/]*={0,2}")
# Where a token may start: not inside a longer run of letters and digits, but right after
# an escape (`\n` in JSON), a percent escape (`%20`, `%3D`), an ANSI colour (`ESC[1m`) or
# an underscore. Shapes with a prefix no word holds start anywhere.
_GLUE = r"(?:(?<![A-Za-z0-9])|(?<=\\[nrt])|(?<=%[0-9A-Fa-f]{2})|(?<=[0-9]m))"
# A line break inside a wrapped token: written out, escaped, after a shell's backslash, and
# the quote marks of a quoted reply.
_BREAK = r"(?:(?:\\{1,2}r)?\\{1,2}n|\\?\r?\n)[ \t>]*"
_JWT_RUN = rf"[A-Za-z0-9_\-]+(?:{_BREAK}[A-Za-z0-9_\-]+)*"
# The header is bounded: tried from each `eyJ` of a long run without a dot, an open run is
# quadratic. A longer header (an `x5c` chain, public) leaves its payload and signature to
# `_JWT_BODY`, which starts on the payload's `eyJ` right after a header's dot.
_JWT_HEAD = (
    rf"eyJ[A-Za-z0-9_\-]{{8,200}}(?:{_BREAK}[A-Za-z0-9_\-]{{1,200}}){{0,16}}"
    rf"(?:{_BREAK})?\.(?:{_BREAK})?"
)
# The signature, and a JWE's further parts (`header.key.iv.ciphertext.tag`).
_JWT_TAIL = rf"(?:(?:{_BREAK})?\.[A-Za-z0-9_\-]*(?:{_BREAK}[A-Za-z0-9_\-]{{16,}})*){{1,3}}"
_JWT_BODY = rf"(?<=[A-Za-z0-9_\-]{{8}}\.)eyJ[A-Za-z0-9_\-]{{8}}{_JWT_RUN}{_JWT_TAIL}"
# A JWE with no encrypted key (`dir`, Auth0's opaque access tokens): `header..iv.ct.tag`.
_JWE_DIRECT = rf"eyJ[A-Za-z0-9_\-]{{8,200}}\.\.[A-Za-z0-9_\-]{{8,}}{_JWT_TAIL}"
# An OpenSSH private key's body (`openssh-key-v1`) without its header, its first characters
# maybe wrapped.
_OPENSSH_BODY = (
    "b3Bl" + "".join(f"(?:{_BREAK})?{ch}" for ch in "bnNzaC1rZXktdjE") + "[A-Za-z0-9+/=]{20,}"
)
# The first run of an unmistakable prefix may be cut by a wrap.
_EARLY_BREAK = rf"(?:[A-Za-z0-9_\-]{{0,19}}{_BREAK})"
_PAIRING_CODE = "[23456789ABCDEFGHJKMNPQRSTWXYZ]{5}-?[23456789ABCDEFGHJKMNPQRSTWXYZ]{5}"
_TOKENS = re.compile(
    "|".join(
        (
            r"sk-ant-[A-Za-z0-9_\-]{8,}",
            r"sk-(?:proj|svcacct|admin)-[A-Za-z0-9_\-]{20,}",
            # A digit or a capital in the body: a kebab name (`sk-learn-…`) is no key.
            _GLUE + r"sk-(?=[A-Za-z0-9_\-]*[0-9A-Z])[A-Za-z0-9_\-]{20,}",
            _GLUE + r"gh[pousr]_[A-Za-z0-9]{8,}",
            r"gh[pousr]_[A-Za-z0-9]{30,}",
            r"github_pat_[A-Za-z0-9_]{8,}",
            r"gl(?:pat|rt|dt|ptt|ft|cbt|imt|soat|oas|agent)-[A-Za-z0-9_\-]{20,}",
            r"xox[a-z]-[A-Za-z0-9\-%]{8,}",
            r"xapp-[0-9]{1,10}-[A-Za-z0-9\-]{10,}",
            r"AGE-SECRET-KEY-1[0-9A-Z]{50,}",
            r"pdl_(?:live|sdbx)_apikey_[A-Za-z0-9_]{20,}",
            r"GOCSPX-[A-Za-z0-9_\-]{20,}",
            _GLUE + r"AKIA[A-Za-z0-9_\-]{8,}",
            r"AKIA[0-9A-Z]{16}",
            r"(?<![A-Z])ASIA[0-9A-Z]{16}(?![0-9A-Z])",
            r"AIza[0-9A-Za-z_\-]{30,}",
            r"1//0[A-Za-z0-9_\-]{30,}",
            r"ya29\.[A-Za-z0-9_\-]{20,}",
            r"(?:sk|rk|pk)_(?:live|test)_[0-9A-Za-z]{16,}",
            r"whsec_[A-Za-z0-9+/=]{20,}",
            r"dp\.(?:pt|st|sa|ct|scim|audit)\.(?:[A-Za-z0-9_\-]+\.)?[A-Za-z0-9]{20,}",
            _GLUE + r"hub_(?=[A-Za-z0-9_\-]*[0-9A-Z])[A-Za-z0-9_\-]{40,}",
            # The Hub's own device token: `hub_` and 43 characters of base64url.
            r"hub_(?=[A-Za-z0-9_\-]{0,42}[0-9A-Z])[A-Za-z0-9_\-]{43}(?![A-Za-z0-9_\-])",
            r"npm_[A-Za-z0-9]{36}(?![A-Za-z0-9])",
            r"hf_[A-Za-z0-9]{30,}",
            r"pypi-[A-Za-z0-9_\-]{40,}",
            r"do[opr]_v1_[a-f0-9]{64}(?![A-Za-z0-9])",
            r"tskey-[A-Za-z0-9\-]{16,}",
            # A JWT's payload is JSON too: `eyJ….eyJ…` is one wherever it starts.
            _JWT_HEAD + rf"eyJ{_JWT_RUN}{_JWT_TAIL}",
            _GLUE + _JWT_HEAD + rf"(?=[A-Za-z0-9_\-]{{8}}){_JWT_RUN}{_JWT_TAIL}",
            _JWT_BODY,
            _GLUE + _JWE_DIRECT,
            rf"(?:sk-ant-|sk-(?:proj|svcacct|admin)-|gh[pousr]_|github_pat_|xox[a-z]-|glpat-)"
            rf"{_EARLY_BREAK}(?=[A-Za-z0-9_\-]{{0,40}}[0-9])[A-Za-z0-9_\-]{{8,}}",
            _OPENSSH_BODY,
            r"dckr_pat_[A-Za-z0-9_\-]{20,}",
            r"glsa_[A-Za-z0-9_]{20,}",
            _GLUE + r"glc_(?=[A-Za-z0-9+/=_\-]{0,80}[0-9])[A-Za-z0-9+/=_\-]{30,}",
            _GLUE + r"nfp_[A-Za-z0-9]{30,}",
            r"pscale_(?:tkn|pw|oauth)_[A-Za-z0-9_.\-]{20,}",
            r"NRAK-[A-Z0-9]{20,}",
            _GLUE + r"pul-[a-f0-9]{40}(?![A-Za-z0-9])",
            r"HRKU-[A-Za-z0-9_\-]{20,}",
            r"CFPAT-[A-Za-z0-9_\-]{30,}",
            r"sq0(?:atp|csp)-[A-Za-z0-9_\-]{20,}",
            _GLUE + r"ATBB[A-Za-z0-9_\-=.]{28,}",
            _GLUE + r"sl\.(?=[A-Za-z0-9_\-=]{0,80}[0-9])[A-Za-z0-9_\-=]{60,}",
            _GLUE + r"re_(?=[A-Za-z0-9_]{0,60}[0-9])(?=[A-Za-z0-9_]{0,60}[A-Z])[A-Za-z0-9_]{30,}",
            r"dt0c01\.[A-Za-z0-9]{20,}\.[A-Za-z0-9]{20,}",
            _GLUE + r"[sp]k\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}",
            # Grafana's legacy API key and a Cloudflare tunnel token: base64 JSON.
            r"eyJ[rh]Ijoi[A-Za-z0-9+/=_\-]{20,}",
            r"hooks\.slack\.com/(?:services|workflows|triggers)/[A-Za-z0-9_/\-]{10,}",
            r"discord(?:app)?\.com/api/webhooks/[0-9]{5,}/[A-Za-z0-9_\-]{20,}",
            r"(?<![A-Za-z0-9\-])[A-Za-z0-9\-]+\.webhook\.office\.com/webhookb2/[^\s\"'<>]{20,}",
            r"outlook\.office(?:365)?\.com/webhook/[^\s\"'<>]{20,}",
            r"(?<![0-9])[0-9]{6,12}:AA[A-Za-z0-9_\-]{30,}",
            r"x(?:keysib|smtpsib)-[A-Za-z0-9\-]{20,}",
            _GLUE + r"SG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}",
            r"SG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}(?![A-Za-z0-9_\-])",
            r"[A-Za-z0-9]{76}AZDO[A-Za-z0-9]{4}(?![A-Za-z0-9])",
            r"lin_(?:api|oauth)_[A-Za-z0-9]{32,}",
            _GLUE + r"ntn_[A-Za-z0-9]{40,}",
            _GLUE + r"secret_[A-Za-z0-9]{43}(?![A-Za-z0-9])",
            r"figd_[A-Za-z0-9_\-]{20,}",
            r"AT[AC]TT3x[A-Za-z0-9_\-=]{20,}",
            r"sntry[su]_[A-Za-z0-9+/=_\-]{20,}",
            _GLUE + r"gsk_[A-Za-z0-9]{20,}",
            _GLUE + r"r8_[A-Za-z0-9]{20,}",
            _GLUE + r"pplx-[A-Za-z0-9]{20,}",
            _GLUE + r"xai-[A-Za-z0-9]{20,}",
            _GLUE + r"sk_[0-9a-f]{48}(?![0-9a-f])",
            r"shp(?:at|ss|ca|pa)_[a-fA-F0-9]{32}",
            _GLUE + r"sbp_[a-f0-9]{40}",
            r"sb_secret_[A-Za-z0-9_\-]{20,}",
            _GLUE + r"fm[12]_[A-Za-z0-9+/=_\-]{20,}",
            r"PMAK-[a-f0-9]{24}-[a-f0-9]{34}",
            _GLUE + r"dapi[a-f0-9]{32}(?:-[0-9])?(?![A-Za-z0-9])",
            _GLUE + r"hv[sbr]\.[A-Za-z0-9_\-]{20,}",
            _GLUE + r"tk_[a-z0-9]{29}(?![A-Za-z0-9])",
            _GLUE + r"key-[0-9a-f]{32}(?![0-9a-f])",
            _GLUE + r"SK[0-9a-f]{32}(?![0-9a-f])",
            r"v1\.0-[a-f0-9]{24}-[a-f0-9]{146}",
            r"/api/webhook/[A-Za-z0-9_\-]{8,}",
            # The Hub's pairing link and code (hub_store._SECRETS).
            r"hub://pair\?[^\s\"'<>]*?code=[A-Za-z0-9\-]{10,11}[^\s\"'<>]*",
            rf"(?<=Code : ){_PAIRING_CODE}(?![A-Za-z0-9])",
        )
    )
)
# Literal parts every `_TOKENS` match holds, so plain prose skips the pattern.
_TOKEN_HINTS = tuple(
    (
        "sk- ghp_ gho_ ghu_ ghs_ ghr_ github_pat_ glpat- glrt- gldt- glptt- glft- glcbt- "
        "glimt- glsoat- gloas- glagent- xox xapp- AGE-SECRET pdl_ GOCSPX- AKIA ASIA AIza 1//0 "
        "ya29. k_live_ k_test_ whsec_ dp. hub_ npm_ hf_ pypi- _v1_ tskey- eyJ hooks.slack "
        "/api/webhooks/ .webhook.office office.com/webhook office365.com/webhook :AA "
        "xkeysib- xsmtpsib- SG. AZDO b3BlbnNzaC1rZXktdjE lin_api_ lin_oauth_ ntn_ secret_ "
        "figd_ TT3x sntrys_ sntryu_ gsk_ r8_ pplx- xai- sk_ shpat_ shpss_ shpca_ shppa_ sbp_ "
        "fm1_ fm2_ PMAK- dapi hvs. hvb. hvr. tk_ key- SK v1.0- /api/webhook/ hub://pair "
        "b3Bl dckr_pat_ glsa_ glc_ nfp_ pscale_ NRAK- pul- HRKU- CFPAT- sq0 ATBB sl. re_ "
        "dt0c01. k.eyJ"
    ).split()
) + ("Code : ",)
# The Hub's pairing code after its label, whatever its spacing (`Code: …`, `le code est …`).
_PAIRING_LABEL = re.compile(
    r"(\b(?i:code)(?:[ \t]{0,4}:[ \t]{0,4}|[ \t]{1,4}(?:(?i:est|is)[ \t]{1,4}(?::[ \t]{0,4})?)?))"
    rf"(?=[A-Z2-9\-]{{0,10}}[0-9])({_PAIRING_CODE})(?![A-Za-z0-9])"
)
# Shapes with no literal part: a Discord bot token, an Azure storage key (64 bytes).
_LOOSE_TOKENS = re.compile(
    _GLUE + r"[MNO][A-Za-z0-9_\-]{23,27}\.[A-Za-z0-9_\-]{6}\.[A-Za-z0-9_\-]{27,40}"
    r"(?![A-Za-z0-9_\-])|(?<![A-Za-z0-9+/\-:])[A-Za-z0-9+/]{86}==(?![A-Za-z0-9+/=])"
)
# The rest of a token wrapped onto the next lines (a run with a digit), once its head is
# masked, behind what a quote, a table or a numbered listing puts before each line; the last
# line may be short when it stands alone.
_WRAP_BREAK = (
    rf"-?(?:[ \t]{{0,4}}[|\u2502])?{_BREAK}"
    rf"(?:[|\u2502][ \t]{{0,4}}|[0-9]{{1,6}}(?:[ \t]{{1,8}}|\u2192))?"
)
_WRAPPED = re.compile(
    rf"\ufdd0(?:{_WRAP_BREAK}(?=[A-Za-z0-9_\-+/=]*[0-9])[A-Za-z0-9_\-+/=]{{16,}}"
    r"(?=[\s\"'`,;)\]}|]|\\|\Z))*"
    rf"(?:{_WRAP_BREAK}(?=[A-Za-z0-9_\-+/=]{{0,15}}[0-9])(?=[A-Za-z0-9_\-+/=]{{0,15}}[A-Za-z])"
    r"[A-Za-z0-9_\-+/=]{4,15}(?=[ \t]{0,4}[|\u2502]?[ \t]{0,4}(?:\r?\n|\Z)))?"
)
# An AWS secret access key right after its key id (masked first), or further on its line
# or the next one, mixing capitals and small letters.
_AWS_PAIR = re.compile(
    r"\ufdd0([\s,:;=\"'|]{1,8})(?=[A-Za-z0-9/+]{0,39}[/+0-9])[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+=])"
)
_AWS_LATER = re.compile(
    r"(?<![A-Za-z0-9/+=])(?=[A-Za-z0-9/+]{0,39}[A-Z])(?=[A-Za-z0-9/+]{0,39}[a-z])"
    r"(?=[A-Za-z0-9/+]{0,39}[/+0-9])[A-Za-z0-9/+]{40}(?![A-Za-z0-9/+=])"
)
# Azure DevOps' older personal access tokens: 52 characters of lower-case base32, also
# glued to a few characters of their alphabet (`\n`, `ESC[1m`, `id`).
_ADO_PAT = re.compile(r"(?<![a-z2-7])[a-z2-7]{52,56}(?![a-z2-7])")
# Every pattern that starts on a run of name characters starts only where the run starts (a
# lookbehind, not `\b`): `\b` before an open repetition rescans the run from each boundary
# inside it, which is quadratic on a base64 blob or a dotted line. A URL's scheme may be
# written with escaped slashes (`https:\/\/`); its password runs to the `@` before the host
# (a `/` or an `@` inside it included) and is never quoted.
_SCHEME = (
    r"(?:(?<![A-Za-z0-9+.\-])[a-zA-Z][a-zA-Z0-9+.\-]{0,30}:(?:\\{0,2}/){2}"
    r"|(?<![A-Za-z0-9+.\-:/\\])//)"
)
# Bounded, as tried from each scheme of a long run with no `@` an open run is quadratic. A
# password may hold a quote or `<`, never a blank or a double quote.
_URL_PASSWORD = r"((?:[^\s@\"]|@(?=[^\s@/\"]{0,1024}@)){0,1024})"  # noqa: S105
# The user part may be an e-mail address or a Windows domain user (`CORP\jane`).
_URL_USER_PART = r"(?:[^/\\\s:@\"]|\\{1,2}(?![/\\])|@(?=[^/\\\s:@\"]{1,256}:))*"
_URL_CREDENTIALS = re.compile(rf"({_SCHEME}{_URL_USER_PART}:){_URL_PASSWORD}(@)")
# A port and a path, not a password (`https://host:8080/a@b`).
_URL_PORT = re.compile(r"[0-9]{1,5}\\{0,2}/")
# A token used as the whole user part (`https://<PAT>@dev.azure.com/…`).
_URL_USER = re.compile(rf"({_SCHEME})([^/\\\s:@]+)(@)")
# What a token used as the user is given as its password: nothing, or a fixed word.
_DUMMY_PASSWORDS = {"", "x", "x-oauth-basic", "x-token-auth", "oauth2", "pat", "token"}
# The same URL percent-encoded (`redirect=https%3A%2F%2Fjane%3A…%40host`), bounded like
# `_URL_PASSWORD`; a password never runs into the next encoded URL.
_URL_ENCODED = re.compile(
    r"((?i:%3A%2F%2F)(?:(?!%3[Aa]|%40|%2[Ff])[^\s/&@#?]){0,256}(?i:%3A))"
    r"((?:(?!%40|(?i:%3A%2F%2F))[^\s&#?\"']){1,512})((?i:%40))"
)
# `user:password@host` with no scheme (`http_proxy=jane:…@proxy:8080`).
_BARE_CREDENTIALS = re.compile(
    r"(?<![A-Za-z0-9_.%+\-/@:\\])([A-Za-z0-9_.~+\-]{1,64})(:)([^\s:@/\"'`<>]{1,256})(@)"
    r"(?=(?:[A-Za-z0-9\-]+\.)+[A-Za-z]{2,}|localhost\b|[A-Za-z0-9\-]+:[0-9]{2,5}(?![0-9A-Za-z])"
    r"|[0-9]{1,3}(?:\.[0-9]{1,3}){3})"
)
# What stands before `:x@host` when it is a label and an address, not a user.
_NOT_USERS = set(
    (
        "mailto email e-mail mail courriel from to cc bcc reply-to contact author by user "
        "login username account sip sips xmpp tel im owner maintainer assignee reviewer "
        "committer"
    ).split()
)
# Oracle's `user/password@//host` and `sqlplus user/password@db`.
_ORACLE = re.compile(
    r"((?<![A-Za-z0-9_.\-/])[A-Za-z][A-Za-z0-9_$#]{0,30}/(?=[^\s/@\"']+@//)"
    r"|jdbc:oracle:[A-Za-z0-9]{1,10}:[A-Za-z][A-Za-z0-9_$#]{0,30}/)([^\s/@\"']+)(?=@)"
    r"|(\b(?:sqlplus|sqlldr|expdp|impdp|rman|dgmgrl)(?:[ \t]+-[A-Za-z]+)*[ \t]+[\"']?"
    r"[A-Za-z][A-Za-z0-9_$#]{0,30}/)([^\s/@\"']+)"
)
_QUERY_LEAD = r"(?:[?&;#]|\\u0026|%26)"
_QUERY_LEAD_AT = re.compile(_QUERY_LEAD, re.I)
_URL_QUERY = re.compile(
    rf"(?i)({_QUERY_LEAD}(?:sig|signature|x-amz-signature|x-amz-security-token|"
    r"x-amz-credential|x-goog-signature|x-goog-credential|[a-z_\-]*token|[a-z_\-]*secret|"
    r"password|passwd|pwd|api_?key|key|code|jwt|session|session_?id|sid|phpsessid|jsessionid|"
    r"sessid|t)=)([^&;\s\"'#<>\\]+)"
)
_LOOSE_QUERY_NAMES = ("key", "code", "session", "sid", "t", "session_id", "sessionid")
# A topic on ntfy.sh is the secret that lets anyone read or send on it.
_NTFY = re.compile(r"(\bntfy\.sh/)([A-Za-z0-9_\-]{1,64})(?![A-Za-z0-9_\-])")
_NTFY_PAGES = {"docs", "app", "subscribe", "account", "login", "signup", "pricing", "v1"}
_HEADER = re.compile(
    r"(?im)\b(x-api-key|api-key|x-auth-token|x-access-token|"
    r"private-token|x-goog-api-key|x-vault-token|x-amz-security-token|"
    r"ocp-apim-subscription-key|x-hub-signature(?:-256)?)"
    r"([\"'`]?\]?[^\S\r\n]{0,32}[:=][^\S\r\n]{0,32}[\"'`]?)"
    r"(?:(bearer|basic|token|digest)[ \t]{1,32})?([^\s\"',;`]+)"
)
# An Authorization header's credentials run to the closing quote, or to the end of the line:
# whatever its scheme, and its value may hold spaces (`Basic $(echo -n user:pass | base64)`).
_AUTH_HEADER = re.compile(
    r"(?im)\b((?:proxy-)?authorization)"
    r"([\"'`]?\]?[^\S\r\n]*[:=][^\S\r\n]*(?:[rRbBuUfF]{1,2}(?=[\"'`]))?[\"'`]?)"
    r"(?:(bearer|basic|token|digest|apikey|api-key|bot|oauth|ssws|negotiate|ntlm|sso-key|"
    r"aws4-hmac-sha256|hmac|hawk|key)(?=[ \t])([ \t]+))?"
    r"([^\r\n]*)"
)
_AUTH_SCHEMES = {"bearer", "basic", "token", "digest", "apikey", "bot", "oauth", "negotiate"}
_QUOTE_CHARS = "\"'`"
# A header a server or a proxy sets (`proxy_set_header X-Api-Key …;`, Apache's
# `RequestHeader set`).
_HEADER_DIRECTIVE = re.compile(
    r"(?i)(\b(?:proxy_set_header|add_header|grpc_set_header|more_set_(?:input_)?headers|"
    r"fastcgi_param|uwsgi_param|scgi_param|requestheader[ \t]+(?:set|append|add|merge)|"
    r"header[ \t]+(?:set|append|add))[ \t]+[\"']?([A-Za-z0-9_\-]+)[\"']?:?[ \t]+)"
    r"(\"[^\"\n]*\"|'[^'\n]*'|[^\s;]+)"
)
# `<password>…</password>` (Maven, .NET, plists written as XML), also as CDATA.
_XML_ELEMENT = re.compile(r"<([A-Za-z_][A-Za-z0-9_.:\-]*)(?:[ \t][^<>\n]{0,200})?>([^<\n]+)</\1>")
_XML_CDATA = re.compile(
    r"<([A-Za-z_][A-Za-z0-9_.:\-]*)(?:[ \t][^<>\n]{0,200})?>[ \t]*<!\[CDATA\[([^\]\n]{0,2000})"
    r"\]\]>[ \t]*</\1>"
)
# A label in markup, then its value: `<b>Password:</b> …`, `<td>Password</td><td>…</td>`,
# a plist's `<key>password</key><string>…</string>`.
# Every blank run is bounded and follows a literal, so a label then a long run of blanks
# stays linear; the value runs to the next tag or the end of its line, and `_markup_label`
# cuts it at a CDATA end and before trailing blanks.
_MARKUP_LABEL = re.compile(
    r"(?im)(<(b|strong|em|i|u|code|span|td|th|dt|key|label|p|li)\b[^<>\n]{0,100}>[ \t]{0,16}"
    r"([A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ0-9 _.'’()\-]{0,60}?)(?:[ \t]{0,16}:)?[ \t]{0,16}</\2>"
    r"(?:[ \t]{0,16}:)?\s{0,40}"
    r"(?:<(?:td|dd|string|data|value|code|span|b|strong|p|li|th)\b[^<>\n]{0,100}>[ \t]{0,16})?"
    r"(?:<!\[CDATA\[)?)([^<\s][^<\n]*)"
)
# `<add key="ApiKey" value="…"/>`, `{"name": "DB_PASSWORD", "value": "…"}`, also escaped,
# and a YAML comment line between the name and the value.
_ANY_QUOTE = r"(?:\\{0,8}[\"'])?"
# Another field between the name and the value (`"slotSetting": false,`).
_OTHER_FIELD = (
    rf"{_ANY_QUOTE}[A-Za-z_][A-Za-z0-9_]{{0,40}}{_ANY_QUOTE}[ \t]*:[ \t]*"
    r"(?:\\{0,8}\"[^\"\n\\]{0,80}\\{0,8}\"|[A-Za-z0-9_.\-]{1,40})[ \t]*,\s{0,8}"
)
_NAME_VALUE = re.compile(
    rf"(?i)\b(?:key|name){_ANY_QUOTE}[ \t]*[=:][ \t]*{_ANY_QUOTE}([A-Za-z0-9_.\-]+)"
    rf"{_ANY_QUOTE}[ \t]*,?(?:[ \t]*\r?\n[ \t]*#[^\n]*)*\s{{0,40}}?(?:{_OTHER_FIELD}){{0,3}}"
    rf"(?:-[ \t]+)?{_ANY_QUOTE}"
    rf"val(?:ue)?{_ANY_QUOTE}[ \t]*[=:][ \t]*"
    r"(\\{1,8}\"(?:(?!\\{1,8}\")[^\n])*(?:\\{1,8}\"|(?=\n)|\Z)"
    r"|\"[^\"\n]*\"|'[^'\n]*'|[^\s\"',}]+)"
)
# `.netrc`: `machine host login jane password …`, on one line or one field a line.
_NETRC = re.compile(
    r"(?im)((?:\bmachine[ \t]+\S+|^[ \t]*default)(?:[ \t]+(?:login|account)[ \t]+\S+)*"
    r"[ \t]+password[ \t]+)(\S+)"
)
_NETRC_LINE = re.compile(r"(?im)^([ \t]*password[ \t]+)(\S+)[ \t]*$")
_HEADER_HINTS = (
    "api-key",
    "auth-token",
    "access-token",
    "private-token",
    "vault-token",
    "security-token",
    "subscription-key",
    "hub-signature",
)
# Every pair of a Cookie or Set-Cookie header, up to the end of its value; also a cookie
# assigned (`document.cookie = "…"`) or given to `--cookie`.
_COOKIE = re.compile(
    r"(?im)\b((?:set-)?cookie)([\"']?[ \t]*[:=][ \t]*[\"']?|[ \t]+(?=[^\s=;\"']+=))"
    r"([^\r\n\"']+)"
)
# A Netscape cookie jar's line: domain, flag, path, secure, expiry, name, value.
_COOKIE_JAR = re.compile(
    r"(?m)^((?:#HttpOnly_)?[^\s#][^\t\n]*\t(?:TRUE|FALSE)\t[^\t\n]*\t(?:TRUE|FALSE)\t[0-9]+\t"
    r"[^\t\n]*\t)([^\t\n]+)$"
)
_BEARER = re.compile(r"(?i)\b(bearer|basic)([ \t]+)([A-Za-z0-9._~+/=\-]{8,})")
# A quoted value runs to its closing quote, or to the end of its line when it has none (a
# triple-quoted one to the end of the text); backslashes escape, and a language's string
# prefix (`f"…"`, `b'…'`, the shell's `$'…'`) belongs to it. JSON written inside a string
# escapes its quotes (`\"`), once or more.
# A string prefix: Python's and Rust's letters, C's `L"…"`, C#'s `@"…"` and `$@"…"`,
# Objective-C's `@"…"`, Swift's raw `#"…"#`, the shell's `$'…'`.
_STRING_PREFIX = r"(?:[rRbBuUfFLc]{1,2}(?=[\"'`])|(?:u8|\$@?|@\$?|#{1,3})(?=[\"']))"
_QUOTED = (
    rf"{_STRING_PREFIX}?"
    r"(?:\"\"\"[\s\S]*?(?:\"\"\"|\Z)|'''[\s\S]*?(?:'''|\Z)"
    r"|\"(?:[^\"\\\n]|\\.?)*(?:\"|(?=\n)|\Z)"
    r"|'(?:[^'\\\n]|\\.?)*(?:'|(?=\n)|\Z)"
    r"|`(?:[^`\\\n]|\\.?)*(?:`|(?=\n)|\Z)"
    r"|\\{1,8}\"(?:(?!\\{1,8}\")[^\n])*(?:\\{1,8}\"|(?=\n)|\Z))"
)
_OPENING = re.compile(rf"{_STRING_PREFIX}?(\\{{1,8}}\"|\"\"\"|'''|\"|'|`)")
# More of a quoted value glued on after its closing quote (`'it'\''s…'`, `"abc"def`).
_GLUED_ON = re.compile(rf"(?:{_QUOTED}|\\.|[^\s,;:.+=?&|<>)\]}}\"'`\\])*")
# A word glued to a quote and more (`ab'cd`) is one value: the quote does not end it.
_QUOTED_OR_WORD = rf"({_QUOTED}|[^\s\"']+(?:[\"'`](?=[^\s\"'`])\S*)?)"
# `--password …`, `-storepass …`, PowerShell's `-Password …`: any flag `_flag` finds named
# like a secret, its value after `=`, blanks, a backslash and a line break, or as the next
# item of an array (`"--password", "…"`) or of a YAML list.
_FLAG = re.compile(
    r"((?<![A-Za-z0-9_\-])--?([A-Za-z][A-Za-z0-9_\-]{0,60})"
    r"(=|[ \t]{0,32}\\\r?\n[ \t]{0,32}|[ \t]{1,32}|[\"'`][ \t]{0,32},[ \t]{0,32}(?=[\"'`])"
    r"|[\"']?[ \t]{0,32}\r?\n[ \t]{0,32}-[ \t]{1,32}))" + _QUOTED_OR_WORD
)
_FLAG_NOT_VALUES = ("no-", "ask-", "prompt", "show-", "with-")
_FLAG_NOT_VALUE_ENDS = ("-stdin", "-prompt", "-env", "-cmd", "-command")
_FLAG_SECRETS = re.compile(r"(?i)\A(?:pw|pwd|(?:src|dest)?(?:store|key)pass)\Z")
_SHORT_FLAG_NAME = re.compile(r"[a-z]+(?:-[a-z]+)*|[A-Z][a-z]+(?:[A-Z][a-z]*)*")
# What reads as the next option, not a value that starts with a dash (`-Hunter2…`).
_FLAG_LIKE = re.compile(r"--?[a-z][a-z0-9\-]*|-[A-Za-z]{1,2}|-[A-Z][a-z]+(?:[A-Z][a-z]+)*")
_FILE_LIKE = re.compile(
    r"(?i)[/~.$%\\]|[A-Za-z]:[\\/]|.*\.(?:pem|key|crt|cer|der|p12|pfx|json|txt|asc|gpg|pub|jks)\Z"
)
_OPENSSL_PASS = re.compile(r"((?<![A-Za-z0-9_\-])-pass(?:in|out)?[ \t]+pass:)(\S+)")
# `-u user:password` on any command (`-sSu`, `-ujane:pw`, an empty user, `--proxy-user`);
# `_user_flag` keeps the known other meanings. A quote opened before the user closes after
# the password (`-u "jane:pw"`); otherwise the user may be quoted on its own and the password
# is a quoted run or a word with what is glued to it (`jane:'pw'`, `jane:ab"cd"`, `a\ b`).
_USER_FLAG = re.compile(
    r"((?<![A-Za-z0-9_\-])(?:-[A-Za-z]{0,6}[uU]|--user|--proxy-user)([ \t]*\\\r?\n[ \t]*|[ \t]+|=|)"
    r"(?:([\"'])([^\s:\"']*)|(\"[^\s:\"]*\"|'[^\s:']*'|[^\s:\"']*)):)(?!//)"
    rf"((?(3)[^\"'\n]+|(?:{_QUOTED}|(?:\\.|[^\s\"';|&\\])+(?:[\"'`](?=[^\s\"'`])\S*)?)))"
)
# `sort -u`, `id -u`, `date -u`, `rsync -u`: another option.
_USER_FLAG_ELSEWHERE = {"sort", "id", "date", "uniq", "ps", "crontab", "rsync", "scp", "cp"}
# A container's `-u` is `uid:gid`, never a password, while it is the container tool's own.
_CONTAINER_COMMANDS = {"docker", "podman", "nerdctl", "buildah"}
_CONTAINER_STEPS = {"compose", "container", "run", "exec", "create", "start", "build", "buildx"}
_CONTAINER_VALUED = set(
    (
        "-e --env -p --publish -v --volume -w --workdir --name --network --net -l --label "
        "--entrypoint --platform --env-file -h --hostname --mount --add-host -m --memory "
        "--cpus -f --file --project-name --profile --context -H --host --restart --pull "
        "--ulimit --device --log-driver --log-opt --cap-add --cap-drop --security-opt -u --user"
    ).split()
)
_COMMAND_BREAK = re.compile(r"[\n;|&(`]")
_SEGMENT_PREFIXES = {"sudo", "env", "exec", "command", "time", "nohup"}
# A list mark or a prompt before the command (`- sort -u a:b`, `$ id -u jane:staff`).
_SEGMENT_MARK = re.compile(r"[-*+>$#%]|[0-9]{1,3}[.)]")
# One command of a shell line, continued over a backslash and a line break: a password
# option is looked for in the whole of it, however long, after the command's name.
_COMMAND_SEGMENT = re.compile(r"(?:[^\n|;&\\]|\\\r?\n|\\.)+")
# `-u <token>:` with an empty or fixed password: the token is the user.
_USER_TOKEN = re.compile(
    r"((?<![A-Za-z0-9_\-])(?:-[A-Za-z]{0,6}u|--user)(?:[ \t]+|=)[\"']?)([^\s:\"']{8,})"
    r"(?=:(?:x|x-oauth-basic|x-token-auth)?[\"']?(?:\s|\Z))"
)
# Each command with its password option, and the literals a line holds when it can match.
_COMMAND_PASSWORDS = (
    (
        re.compile(
            r"\b(?i:(?:docker|podman|nerdctl|buildah|helm|oras|skopeo|az)[ \t]+login|sshpass"
            r"|mongosh|mongo|mongodump|mongorestore|mongoexport|mongoimport)\b"
        ),
        re.compile(r"([ \t]-p)([ \t]*=?[ \t]*)" + _QUOTED_OR_WORD),
        ("login", "sshpass", "mongo"),
    ),
    (
        re.compile(r"\b(?i:mysql|mysqldump|mysqladmin|mysqlimport|mysqlsh|mariadb|mariadb-dump)\b"),
        re.compile(r"([ \t]-p)()" + _QUOTED_OR_WORD),
        ("mysql", "mariadb"),
    ),
    (
        re.compile(r"\bredis-cli\b"),
        re.compile(r"([ \t]-a)([ \t]+)" + _QUOTED_OR_WORD),
        ("redis-cli",),
    ),
    (
        re.compile(r"\bgh[ \t]+secret[ \t]+set\b"),
        re.compile(r"([ \t](?:-b|--body))([ \t]+|=)" + _QUOTED_OR_WORD),
        ("secret",),
    ),
    (
        re.compile(r"\bsecurity[ \t]+add-(?:generic|internet)-password\b"),
        re.compile(r"([ \t]-w)([ \t]*)" + _QUOTED_OR_WORD),
        ("-password",),
    ),
    (
        re.compile(r"\bsecurity[ \t]+(?:unlock|create)-keychain\b"),
        re.compile(r"([ \t]-p)([ \t]+)" + _QUOTED_OR_WORD),
        ("keychain",),
    ),
    (
        re.compile(r"\bsecurity[ \t]+set-key-partition-list\b"),
        re.compile(r"([ \t]-k)([ \t]+)" + _QUOTED_OR_WORD),
        ("partition-list",),
    ),
    (
        re.compile(r"\bsecurity[ \t]+import\b"),
        re.compile(r"([ \t]-P)([ \t]+)" + _QUOTED_OR_WORD),
        ("import",),
    ),
    (
        re.compile(r"\b(?:altool|psexec|paexec|useradd|usermod)(?:64)?(?:\.exe)?\b"),
        re.compile(r"([ \t]-p)([ \t]+)" + _QUOTED_OR_WORD),
        ("altool", "psexec", "paexec", "useradd", "usermod"),
    ),
    (
        re.compile(r"\brclone[ \t]+config[ \t]+(?:create|update)\b"),
        re.compile(r"([ \t]pass(?:word)?)([ \t]+)" + _QUOTED_OR_WORD),
        ("rclone",),
    ),
    (
        re.compile(r"\brclone[ \t]+obscure\b"),
        re.compile(r"(\A)([ \t]+)" + _QUOTED_OR_WORD),
        ("rclone",),
    ),
    (
        re.compile(r"\bnmcli\b"),
        re.compile(
            r"([ \t](?:password|wifi-sec\.psk|802-11-wireless-security\.psk))([ \t]+)"
            + _QUOTED_OR_WORD
        ),
        ("nmcli",),
    ),
    (
        # `wpa_passphrase SSID PASSPHRASE`, `networksetup -setairportnetwork en0 SSID PASS`.
        re.compile(r"\b(?:wpa_passphrase|networksetup[ \t]+-setairportnetwork[ \t]+\S+)"),
        re.compile(r"(\A[ \t]+(?:\"[^\"\n]*\"|'[^'\n]*'|\S+))([ \t]+)" + _QUOTED_OR_WORD),
        ("wpa_passphrase", "setairportnetwork"),
    ),
    (
        # `net use Z: \\host\share PASSWORD /user:jane`, or after `/user:…`.
        re.compile(r"\bnet[ \t]+use\b"),
        re.compile(
            r"(\A[ \t]+(?:(?:[A-Za-z]:|\*)[ \t]+)?\\\\\S+|[ \t]/user:\S+)([ \t]+)(?=[^/\s])"
            + _QUOTED_OR_WORD
        ),
        ("net use",),
    ),
    (
        re.compile(r"\brabbitmqctl[ \t]+(?:add_user|change_password)\b"),
        re.compile(r"(\A[ \t]+\S+)([ \t]+)" + _QUOTED_OR_WORD),
        ("rabbitmqctl",),
    ),
    (
        # `mc alias set NAME URL ACCESS_KEY SECRET_KEY`.
        re.compile(r"\bmc[ \t]+(?:alias[ \t]+set|config[ \t]+host[ \t]+add)\b"),
        re.compile(r"(\A[ \t]+\S+[ \t]+\S+[ \t]+\S+)([ \t]+)" + _QUOTED_OR_WORD),
        ("mc ",),
    ),
    (
        # A parameter or a vault's secret set from the command line.
        re.compile(
            r"\b(?:aws[ \t]+ssm[ \t]+put-parameter\b(?=[^\n]*(?i:securestring))"
            r"|az[ \t]+keyvault[ \t]+secret[ \t]+set\b|gcloud[ \t]+secrets\b)"
        ),
        re.compile(r"([ \t]--value)([ \t]+|=)" + _QUOTED_OR_WORD),
        ("--value",),
    ),
    (
        re.compile(r"\bgit[ \t]+config\b"),
        re.compile(
            r"([ \t][A-Za-z0-9_.\-]+\.(?i:password|passwd|token|secret|accesstoken))([ \t]+)"
            + _QUOTED_OR_WORD
        ),
        ("config",),
    ),
    (
        re.compile(r"\bngrok\b"),
        re.compile(r"([ \t](?:add-)?authtoken)([ \t]+)" + _QUOTED_OR_WORD),
        ("ngrok",),
    ),
    (
        re.compile(r"\b(?:mosquitto_(?:pub|sub|rr)|sqlcmd|bcp|zip|unzip|zipcloak)\b"),
        re.compile(r"([ \t]-P)([ \t]*)" + _QUOTED_OR_WORD),
        ("mosquitto", "sqlcmd", "bcp", "zip"),
    ),
    (re.compile(r"\b7z[arz]?\b"), re.compile(r"([ \t]-p)()" + _QUOTED_OR_WORD), ("7z",)),
    (
        re.compile(r"\bopenssl\b"),
        re.compile(r"([ \t]-k)([ \t]+)" + _QUOTED_OR_WORD),
        ("openssl",),
    ),
    (
        re.compile(r"\bldap[a-z]+\b"),
        re.compile(r"([ \t]-w)([ \t]+)" + _QUOTED_OR_WORD),
        ("ldap",),
    ),
    (
        re.compile(r"\bssh-keygen\b"),
        re.compile(r"([ \t]-[NP])([ \t]+)" + _QUOTED_OR_WORD),
        ("ssh-keygen",),
    ),
    (
        re.compile(r"\b(?:smbclient|rpcclient|smbmap|smbcacls|winexe)\b"),
        re.compile(
            r"([ \t](?:-U|--user(?:name)?)(?:[ \t]+|=)[\"']?[^\s%\"']*%)()" + _QUOTED_OR_WORD
        ),
        ("smb", "rpcclient", "winexe"),
    ),
    (
        re.compile(r"\blftp\b"),
        re.compile(r"([ \t]-u[ \t]+[\"']?[^\s,\"']*,)()" + _QUOTED_OR_WORD),
        ("lftp",),
    ),
    (
        re.compile(r"\b(?:[xw]?freerdp3?|sdl-freerdp)\b"),
        re.compile(r"([ \t][/+]p:)()" + _QUOTED_OR_WORD),
        ("freerdp",),
    ),
)
# `sshpass -e` and `-f` read the password elsewhere: a later `-p` is ssh's port.
_SSHPASS_ELSEWHERE = re.compile(r"[ \t]-[ef](?![A-Za-z0-9])")
# `htpasswd -b file user password`, `-nb user password`.
_HTPASSWD = re.compile(r"\bhtpasswd\b[^\n|;&]*")
_WORD_OR_GAP = re.compile(r"[ \t]+|[^ \t]+")
_CHPASSWD = re.compile(
    r"(\b(?:echo|printf)(?:[ \t]{1,8}-[a-z]{1,4})?[ \t]{1,8}[\"']?[^\s:\"']+:)([^\s\"']+)"
    r"(?=[\"']?[ \t]{0,8}\|[ \t]{0,8}(?:sudo[ \t]{1,8})?chpasswd)"
)
# A secret piped to a command that reads it on its standard input: `docker login
# --password-stdin`, `gh auth login --with-token`, `sudo -S`, `passwd --stdin`.
_STDIN_SECRET = re.compile(
    r"(\b(?:echo|printf)(?:[ \t]{1,8}(?:-[a-zA-Z]{1,4}|[\"']?%s(?:\\n)?[\"']?))?[ \t]{1,8})"
    r"(\"[^\"\n]*\"|'[^'\n]*'|[^\s\"'|;&]+)"
    r"(?=[ \t]{0,32}\|[^\n|;&]*?(?:--[a-z\-]{0,20}pass[a-z\-]{0,20}-stdin\b|--with-token\b"
    r"|\bpasswd[ \t]{1,8}--stdin\b|--key-file(?:=|[ \t]{1,8})-(?!\S)|\bkinit\b"
    r"|\bdoppler[ \t]{1,8}secrets[ \t]{1,8}set\b|\bsecret[ \t]{1,8}(?:set|put|create)\b"
    r"|\benv[ \t]{1,8}add\b|\bpass[ \t]{1,8}(?:insert|edit)\b|--passphrase-fd\b|\bcryptsetup\b"
    r"|\bsudo(?:[ \t]{1,8}-[A-Za-z]{1,8}(?:[ \t]{1,8}[^\s|;&\-][^\s|;&]*)?)*[ \t]{1,8}"
    r"(?:-[A-Za-z]{0,8}S(?![A-Za-z])|--stdin\b)))"
)
# `user:password` or a token printed to base64 (`echo -n jane:… | base64`).
_STDIN_BASE64 = re.compile(
    r"(\b(?:echo|printf)(?:[ \t]{1,8}(?:-[a-zA-Z]{1,4}|[\"']?%s(?:\\n)?[\"']?))?[ \t]{1,8})"
    r"(\"[^\"\n]*\"|'[^'\n]*'|[^\s\"'|;&]+)"
    r"(?=[ \t]{0,32}\|[ \t]{0,8}(?:openssl[ \t]{1,8})?base64\b)"
)
_STDIN_HINTS = (
    "stdin sudo with-token key-file kinit secrets secret env add pass passphrase-fd cryptsetup"
).split()
# `user:password` given to a base64 encoder (`btoa("jane:…")`, `b64encode(b'jane:…')`).
_ENCODED_PAIR = re.compile(
    r"(\b(?:btoa|b64encode|base64_encode|encode64|strict_encode64|encodeToString|Base64\.encode)"
    r"\([ \t]*(?:[bBuU]?([\"'`]))[^\"'`\s:]{0,64}:)([^\"'`\n]+)(?=\2)"
)
# What an expect script sends after a password prompt.
_EXPECT_SEND = re.compile(
    r"(?i)(\bexpect\b[^\n]*(?:assword|assphrase|\bpin\b)[^\n]*\n[ \t]*send[ \t]+(?:--[ \t]+)?\")"
    r"((?:[^\"\\\n]|\\.)*?)((?:\\r|\\n)?\")"
)
_SECURE_STRING = re.compile(
    r"(?i)(\bConvertTo-SecureString(?:[ \t]+-(?!String\b)[A-Za-z]+)*(?:[ \t]+-String)?[ \t]+)"
    + _QUOTED_OR_WORD
)
_DOPPLER_SET = re.compile(r"(?i)(\bdoppler[ \t]+secrets[ \t]+set[ \t]+)([^\n|;&`]*)")
_DOPPLER_PLAIN_FLAGS = {"-p", "--project", "-c", "--config", "--type", "--visibility"}
# A host's secrets set by name, whatever the names: every `NAME=value` is a secret.
_SECRETS_SET = re.compile(
    r"(?i)(\b(?:fly(?:ctl)?[ \t]+secrets[ \t]+(?:set|import)|heroku[ \t]+config:(?:set|add)"
    r"|dokku[ \t]+config:set|railway[ \t]+variables(?:[ \t]+set)?|netlify[ \t]+env:set"
    r"|vercel[ \t]+env[ \t]+add)[ \t]+)([^\n|;&`]*)"
)
_FROM_LITERAL = re.compile(r"(--from-literal(?:=|[ \t]+)[\"']?[A-Za-z0-9_.\-]+=)" + _QUOTED_OR_WORD)
# The uploader's own pairing command (`session_upload.py pair <url> <code>`).
_PAIR_COMMAND = re.compile(
    rf"(?i)(\bsession_upload(?:\.py)?[ \t]+pair\b[^\n|;&]*?[ \t](?:--code(?:=|[ \t]+))?)"
    rf"({_PAIRING_CODE})(?![A-Za-z0-9])"
)
_ENV_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
# Apache `SetEnv NAME value`, csh `setenv NAME value`, Windows `setx NAME value`, Dockerfile
# `ENV NAME value`, C's `#define NAME value`, fish's `set -gx NAME value`, and
# `aws configure set NAME value`.
_SETENV = re.compile(
    r"((?:\bSetEnv|\bsetenv|\b(?i:setx)(?:[ \t]+/[A-Za-z])?|^[ \t]*ENV|^[ \t]*#[ \t]*define"
    r"|\bset(?:[ \t]+-[A-Za-z]+)+"
    r"|\baws[ \t]+configure[ \t]+set(?:[ \t]+--profile[ \t]+\S+)?)"
    r"[ \t]+([A-Za-z_][A-Za-z0-9_.]*)[ \t]+)" + _QUOTED_OR_WORD,
    re.M,
)
# SQL's `PASSWORD '…'` and `IDENTIFIED BY '…'`, and the same spelling elsewhere (Gradle's
# `password '…'`, EDN's `:password "…"`, Ruby's `set :password, "…"`).
# Each blank run is bounded and follows a literal of its own: two runs side by side around
# optional parts are quadratic on a long run of blanks.
_SQL_PASSWORD = re.compile(
    r"(?i)(\b(?:password|identified[ \t]{1,32}by|requirepass|masterauth)[ \t]{0,32}"
    r"(?:,[ \t]{0,32})?(?:=[ \t]{0,32})?(?:password[ \t]{0,32})?(?:\([ \t]{0,32})?)"
    r"('(?:[^'\\\n]|\\.|'')*'|\"(?:[^\"\\\n]|\\.)*\"|\$\$[^$\n]*\$\$)"
)
_ORACLE_BY = re.compile(r"(?i)(\bidentified[ \t]{1,32}by[ \t]{1,32})([A-Za-z0-9_$#!@%^&*+\-]+)")
# A setting and its value apart by blanks, alone on its line: redis' `requirepass …`, a
# Java property `spring.datasource.password …`, a bare `password …` when the value is
# quoted or looks generated.
# The value runs to the end of its line; `_spaced_setting` leaves the trailing blanks.
_SPACED_SETTING = re.compile(
    r"(?im)^([ \t]*(requirepass|masterauth|(?:[A-Za-z0-9_\-]+\.)+[A-Za-z0-9_\-]+|password|passwd"
    r"|secret)[ \t]{1,32})([^\s=:][^\n]*)"
)
_CISCO = re.compile(
    r"(?i)(\b(?:username[ \t]+\S+(?:[ \t]+privilege[ \t]+[0-9]+)?|enable)[ \t]+(?:password|secret)"
    r"[ \t]+(?:[0-9][ \t]+)?)(\S+)"
)
_REDIS_AUTH = re.compile(r"(?m)((?:^|[>;])[ \t]*AUTH[ \t]+(?:[^\s;]+[ \t]+)?)([^\s;]+)")
# `.pgpass`: `host:port:database:user:password`.
_PGPASS = re.compile(r"(?m)^([^\s:#]+:(?:[0-9]{1,5}|\*):[^\s:]+:[^\s:]+:)(\S+)[ \t]*$")
_NAME_CHARS = r"A-Za-z0-9_.\-À-ÖØ-öø-ÿ"
# Any space but a line break (a no-break space too), bounded: a hint word then a long run of
# blanks is tried once per pattern, and an open run is quadratic as soon as another can take
# the same blanks.
_SPACE = r"[^\S\r\n]{0,32}"
# A mark that opens a value then a blank (French guillemets, a dash, an arrow): the value is
# the word after it, so a mark alone is never taken for a placeholder that ends the value.
_LEAD = r"(?:(?:[«‹„“>|→\-–—]|\.\.\.|->)[^\S\r\n]{1,32})"
_NAME_HINTS = ("token", "secret", "pass", "pwd", "pw", "pat", "key", "credential", "cred")
_NAME_HINTS += ("dsn", "auth", "mdp", "psk", "seed", "sessid", "sessionid", "signature", "pin")
_NAME_HINTS += ("clé", "jeton", "pswd", "tkn", "phrase", "mnemonic", "totp", "2fa", "code")
_HINT_IN_NAME = re.compile("|".join(_NAME_HINTS), re.I)
# A bare value: one run, bounded so a value that stays is cheap to search again; a value
# that reaches the bound is masked to the end of its run.
_VALUE_MAX = 512
_BARE_CHAR = r"[^\s,;}\]\"')`]"
_BARE_TAIL = re.compile(rf"{_BARE_CHAR}*")
# What ends a bare value, then more of it glued on (`Zx9,hunter2`, `${X}Zx9`).
_GLUED = re.compile(r"[,;)\]}'\"`]+(?=[^\s,;)\]}'\"`])")
_UNGLUED_RUN = re.compile(r"[^\s,;)\]}'\"`]*")
# The next pair of a connection string (`;Encrypt=true`): not part of the value.
_NEXT_PAIR = re.compile(r"[A-Za-z_][A-Za-z0-9_ .\-]{0,40}=")
# A reference to a value kept elsewhere, never a value: `$NAME`, `${NAME}`, `%NAME%`,
# `{{ template }}`, `<placeholder>`, `$(command)` that prints no literal, and the real
# accessors of each language.
_REFERENCE = (
    r"\$[A-Za-z_][A-Za-z0-9_]*|\$\{[A-Za-z_][A-Za-z0-9_]*\}|%[A-Za-z_][A-Za-z0-9_]*%"
    r"|\$?\{\{[^{}\n]*\}\}|<[A-Za-z][A-Za-z _.\-]{0,80}>"
    r"|\$\((?![^()\n]*(?:(?<![A-Za-z0-9_\-])(?:echo|printf)\b|<<<))[^()\n]*\)"
    r"|(?:process\.env|import\.meta\.env)\.[A-Za-z_][A-Za-z0-9_]*"
    r"|(?:process\.env|os\.environ|ENV)\[[\"'][A-Za-z_][A-Za-z0-9_]*[\"']\]"
    r"|(?:os\.environ\.get|os\.getenv|getenv|env|ENV\.fetch|Deno\.env\.get|System\.getenv)"
    r"\([\"'][A-Za-z_][A-Za-z0-9_]*[\"']\)"
)
_REFERENCE_VALUE = re.compile(_REFERENCE)
# The name in `$name` or `%name%` when it reads as a variable's: no digit inside a word
# (`$tr0ngPassw0rd`, `%Welcome2024%` are literals).
_VARIABLE = re.compile(
    r"[A-Z_][A-Z0-9_]*|[a-z_][a-z_]*(?:[A-Z][a-z_]*)*[0-9]{0,2}|[A-Z][a-z]+(?:[A-Z][a-z]*)*"
)
_ANGLE_NAME = re.compile(r"[a-z][a-z _.\-]*|[A-Z][A-Z0-9_]*")
_PLACEHOLDER_WORD = re.compile(
    r"(?i)your|key|token|password|secret|value|here|name|user|insert|enter|redacted|hidden|"
    r"api|\bpat\b|pass|code|\bid\b|host|url|email|placeholder"
)
# A complete call on one line, `name(args)`, maybe chained (`get().strip()`); its arguments
# may hold calls of their own (`str(uuid.uuid4())`).
_ARGS = r"\((?:[^()\n]|\([^()\n]*\))*\)"
_CALL = rf"[A-Za-z_][A-Za-z0-9_.]*{_ARGS}(?:\.[A-Za-z_][A-Za-z0-9_]*(?:{_ARGS})?)*"
_CALL_VALUE = re.compile(_CALL)
# After a reference or a call, a fallback or more of the value: a literal follows.
_FALLBACK = re.compile(r"[ \t]*(?:\|\||\?\?|\?:|or\b|\+(?!\+))")
# Further in the statement: a fallback, more of the value, or the other branch of a
# conditional (`x if prod else "…"`, `prod ? x : "…"`), each with a literal after it.
_FALLBACK_LATER = re.compile(
    r"\|\||\?\?|\?:|\?(?=[ \t])|\+(?!\+)|(?<![A-Za-z0-9_.])(?:or|else)(?![A-Za-z0-9_])"
)
# Literal parts a `_FALLBACK_LATER` match holds (`or` after a space or a parenthesis:
# `password` holds `or` too).
_FALLBACK_HINTS = ("|", "?", "+", " or", "\tor", ")or", "else")
_QUOTED_RUN_PATTERN = r"\"(?:[^\"\\\n]|\\.)*\"?|'(?:[^'\\\n]|\\.)*'?|`(?:[^`\\\n]|\\.)*`?"
_QUOTED_RUN = re.compile(_QUOTED_RUN_PATTERN)
# A statement up to its `;` or its line's end, read up to a bound so a long line stays
# cheap; quoted runs are skipped whole and a trailing backslash goes on to the next line.
_STATEMENT = re.compile(rf"(?:[^;\n\\\"'`]|\\[\s\S]|{_QUOTED_RUN_PATTERN})*")
_STATEMENT_MAX = 1_000
# A bracketed value (`("…")`, `["…"]`, `{"value": "…"}`): scanned up to its matching close.
_BRACKETS = {"(": ")", "[": "]", "{": "}"}
_BRACKET_TOKEN = re.compile(
    r"\"(?:[^\"\\\n]|\\.)*\"?|'(?:[^'\\\n]|\\.)*'?|`(?:[^`\\]|\\.)*`?|[()\[\]{}]"
)
_BRACKET_MAX = 2_000
_OPEN_PAST_BOUND = -1
# A call or an access glued to a bracket's close (Go's `[]byte("…")`, `("…").strip()`).
_BRACKET_GLUED = re.compile(r"[A-Za-z0-9_]{0,40}[.(]")
_OPAQUE_WORD = re.compile(r"[A-Za-z0-9+/=_\-!@#$%^&*.]{10,}")
# The targets of a tuple assignment (`user, password = "jane", "…"`).
_TUPLE_TARGETS = re.compile(
    r"[ \t]*(?:(?:let|var|const|local|my|our)[ \t]+)?[(\[]?"
    r"(?:[A-Za-z_$@][A-Za-z0-9_.$@]*[ \t]*,[ \t]*)+"
)
# Another literal right after a quoted one: adjacent strings, PHP's `.`, Lua's `..`.
_ADJACENT = re.compile(r"[ \t]*(?:\.\.?|~)?[ \t]*(?:\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*')")
# The words of a value in a connection string, up to the next pair (`Password=a b c;X=1`).
_CONNECTION_TAIL = re.compile(r"[ \t][^;\n\"'=]{0,200}(?=;[ \t]*[A-Za-z_][A-Za-z0-9_ .\-]{0,40}=)")
# What ends a quoted value when nothing more is glued to it.
_VALUE_STOPS = frozenset(" \t\r\n,;:.+=?&|<>)]}")
# A working directory (`PWD=/Users/x`): what `PWD` holds unless it is a database password.
_PATH_START = re.compile(r"[/~.$%\\]|[A-Za-z]:[\\/]")
_TYPE = (
    r"(?:[&*]+[ \t]{0,8})?(?:'[A-Za-z_]+[ \t]{1,8})?(?:(?:mut|const)[ \t]{1,8})?"
    r"[A-Za-z_][A-Za-z0-9_.:]*(?:<[^<>\n]{0,80}>)?(?:\[[^\]\n]{0,80}\])?[?!]?"
    r"(?:[ \t]{0,8}\|[ \t]{0,8}[A-Za-z_][A-Za-z0-9_.]*(?:\[[^\]\n]{0,80}\])?[?!]?){0,8}"
)
# `name = value`, `name: value`, `"name": "value"`, `name => value`, `name: type = value`
# (Rust's `&str`, Kotlin's `String?`, TypeScript's `name?: string = …`), Go's
# `var name string = …`, C's `name[] = …`, compound signs (`||=`, `??=`, `?=`, `+=`),
# `**Password:** value`, `<b>Password:</b> value`, `env["PASSWORD"] = value`; the name is any
# run of name characters holding a hint, `_secret_name` decides on it. A bare value starts
# on anything but a space or a quote (`PASSWORD=;Zx9…`); on `:` only right after `=`
# (`token::Kind` is a path).
_ASSIGN = re.compile(
    rf"(?<![{_NAME_CHARS}])([{_NAME_CHARS}]+)"
    rf"(\\{{0,8}}[\"']\]?|\[[A-Za-z0-9_]{{0,10}}\]|\]|</[A-Za-z]{{1,10}}>|)"
    rf"((?:[?!](?={_SPACE}:))?(?:[*`]{{1,3}})?{_SPACE}"
    rf"(:{_SPACE}{_TYPE}[ \t]{{1,32}}=(?![=>])"
    rf"|(?<=[^\S\r\n])(?:string|\[\]byte|\*string|any){_SPACE}=(?![=>])"
    rf"|:=|===|!==|==|!=|=>|<-|\|\|=|\?\?=|&&=|\?=|\+=|=|:)"
    # A quoted value on the next line (`const password =` then `  "…";`, as Prettier writes).
    rf"(?:(?<==){_SPACE}\r?\n(?={_SPACE}{_STRING_PREFIX}?[\"'`]))?"
    rf"{_SPACE}(?:\\\r?\n{_SPACE})?(?:</[A-Za-z]{{1,10}}>{_SPACE})?(?:\*{{1,3}}{_SPACE})?"
    rf"(?:!!?[A-Za-z]+[ \t]{{1,32}})?{_LEAD}?)"
    rf"(\ufdd0(?![^\s,;}}\]\"')`&])|\[(?:secret|redacted)\](?![^\s,;}}\]\"')`&])|{_QUOTED}"
    rf"|(?:{_REFERENCE}|{_CALL}|\$\([^()\n]*\))(?!{_BARE_CHAR})"
    rf"|(?![=:])[^\s\"'`]{_BARE_CHAR}{{0,{_VALUE_MAX - 1}}}"
    rf"|(?<==):{_BARE_CHAR}{{0,{_VALUE_MAX - 1}}})"
)
# What may stand before a name that starts its line: `export`, a list mark, emphasis.
_LINE_HEAD = re.compile(
    r"[ \t]*(?:(?:export|set|setx|readonly|declare|local|typeset)[ \t]+(?:-[A-Za-z]+[ \t]+)*"
    r"|(?:[-*+>]|[0-9]{1,3}[.)])[ \t]+)?[*`]{0,3}"
)
# The blank right before the `#`: every caller drops the blanks before it anyway, and a run
# searched from each of its blanks is quadratic.
_TRAILING_COMMENT = re.compile(r"[ \t]#")
_STRONG_WORD = re.compile(
    r"secret|passw(?:or)?d|passphrase|passcode|passkey|credential|apikey|motdepasse|"
    r"token(?!s|iz|[_\-.]?(?:count|type|limit|usage|budget|len|url|uri|endpoint|path|file))"
)
_KEY_OWNERS = set(
    (
        "api access secret private signing encryption master license auth session app client "
        "account crypt jwt hmac ssh gpg pgp deploy webhook wallet admin root service storage"
    ).split()
)
# Words that make a name a password's wherever they stand (`PASS_DB`, `WIFI_MDP`).
_PASS_WORDS = set(
    "pass pwd passwd pswd psk privkey mdp requirepass masterauth passcode passkey jeton".split()
)
_PIN_OWNERS = set("sim wifi card door alarm user admin puk phone bank atm lock app".split())
# Who a glued password word belongs to (`DBPASS`, `rootpw`, `smtppass`).
_PASS_OWNERS = (
    "db sql mysql pg postgres redis ssh root smtp imap mail ftp sftp user admin my vnc wifi "
    "ldap app api svc service"
).split()
_GLUED_PASS = re.compile(rf"(?:{'|'.join(_PASS_OWNERS)})(?:pass(?:wd)?|pwd|pw)")
# A phrase that is a secret: after these words (`UNLOCK_PHRASE`, `seed phrase`).
_PHRASE_OWNERS = set("unlock secret pass seed recovery mnemonic backup".split())
_SEED_OWNERS = set("totp otp mfa 2fa wallet mnemonic hd".split())
# What a name's last words may add without changing what it holds (`API_KEY_PROD`,
# `DB_PASS_2`, `ENCRYPTION_KEY_V2`).
_QUALIFIERS = set(
    (
        "prod production prd dev development live test testing staging stage stg old new b64 "
        "base64 local primary secondary backup current prev previous next alt default main tmp temp"
    ).split()
)
_VERSION_WORD = re.compile(r"v[0-9]{1,3}")
# What a key's name may add for its format (`client-key-data`, `PRIVATE_KEY_PEM`).
_KEY_FORMATS = set("data b64 base64 pem material bytes der raw hex".split())
_NOT_SECRET_NAMES = {"pwd", "oldpwd"}
# A setting about a secret, not one: `TOKEN_TTL`, `PASSWORD_MIN_LENGTH`, `SECRET_NAME`. Its
# value is masked only when it looks generated.
_NOT_SECRET_ENDS = set(
    (
        "ttl length len days name names path file dir type count size min max timeout expiry "
        "ref from url uri endpoint enabled required rate mode policy format hint label prompt "
        "field input rules rule header through thru fail fails version algorithm alg provider "
        "kind scope scopes expires expiration created updated rotation prefix suffix regex "
        "pattern hash"
    ).split()
)
# Names that may hold a credential, masked only when the value looks generated.
_WEAK_ENDS = set(
    "pat auth pw cred creds tokens signature sessionid phpsessid jsessionid sessid tkn".split()
)
_SEGMENT = re.compile(r"[A-ZÀ-ÖØ-Þ]?[a-z0-9ß-öø-ÿ]+|[A-ZÀ-ÖØ-Þ]+(?![a-zß-öø-ÿ])")
_END_OF_LINE = re.compile(r"[ \t]*(?:\r?\n|\Z)")
_SENSITIVE_END = re.compile(
    r"(?:token|secret|passw(?:or)?d|passphrase|credentials?|apikey|"
    r"(?:api|access|secret|private|signing|encryption|master|auth|client)[_\-]?key)\Z",
    re.I,
)
# A French label: up to three words between it and its sign (`mot de passe wifi :`).
_FRENCH_PASSWORD = re.compile(
    r"(?i)(\b(?:mot de passe|mdp|code secret|code pin|digicode|code (?:de |du |d'|de la |de l')?"
    r"(?:porte|portail|alarme|immeuble|entrée|accès|garage|coffre|cadenas|wifi|wi-fi|box"
    r"|interphone))(?:[ \t]{1,16}[^\s:=]{1,40}){0,3}?[ \t]{0,32}[:=][ \t]{0,32}"
    rf"(?:</[A-Za-z]{{1,10}}>[ \t]{{0,32}})?{_LEAD}?)(?!</?[A-Za-z])" + _QUOTED_OR_WORD
)
_FRENCH_HINTS = ("mot de passe", "mdp", "code", "digicode")
# A login and its password given together (`login/password: jane / …`, `identifiants : …`).
_PAIR_LABEL = re.compile(
    r"(?i)(\b(?:(?:login|user(?:name)?|identifiant|id|e-?mail|compte|account)[ \t]*/[ \t]*"
    r"(?:password|passwd|pass|pwd|mdp|mot de passe)|identifiants?|credentials|creds)"
    r"[ \t]*:[ \t]*)([^\s/]+[ \t]*/[ \t]*\S+)"
)
# A label of a few words whose first one holds a hint, then its sign: `Clé API : …`,
# `Token GitHub: …`, `password (prod): …`, `password for root: …`, `**Clé d'API** : …`. The
# hint is not the last word, so the value is masked only when it looks generated, as under a
# weak name (`token refresh: done` stays).
_LABEL_WORD = r"[A-Za-zÀ-ÖØ-öø-ÿ0-9_\-]{1,40}"
# A qualifier in brackets or in emphasis: `(prod)`, `[prod]`, `*prod*`.
_LABEL_PAREN = r"[ \t]{0,4}(?:\([^()\n]{1,30}\)|\[[^\[\]\n]{1,30}\]|\*{1,2}[^*\n]{1,30}?\*{1,2})"
_LABEL_NEXT = (
    r"(?:[ \t]{1,4}(?:(?:for|of|de|du|des|pour)[ \t]{1,4}|[dl]['’])?|[ \t]{0,4}[,/][ \t]{0,4})"
)
_LABEL = re.compile(
    rf"(?<![A-Za-zÀ-ÖØ-öø-ÿ0-9_'’\-])({_LABEL_WORD})"
    rf"((?:[*_`]{{1,3}})?(?:(?:{_LABEL_NEXT}{_LABEL_WORD}){{1,3}}(?:{_LABEL_PAREN})?|{_LABEL_PAREN}))"
    rf"([*_`]{{0,3}}[ \t]{{0,32}}(?:=(?![=>])|:(?![:/]))[ \t]{{0,32}}(?:[*_]{{1,3}}[ \t]{{0,4}})?"
    rf"{_LEAD}?)" + _QUOTED_OR_WORD
)
# A label alone on its line, its value alone on a line below (`Password (prod):`, then it),
# maybe after blank lines or a code fence; a heading or a bold label needs no colon, and the
# colon may open the value's line (`Password` then `: …`). A generated-looking value may go
# on over a few more lines, wrapped.
_NEXT_LINE = re.compile(
    r"(?m)^([ \t]{0,32}(?:[-*+>][ \t]{1,4})?(?:#{1,6}[ \t]{1,4})?[*_`]{0,3}"
    r"([A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ0-9 _.'’()\[\]\-]{0,60}?)[*_`]{0,3}[ \t]{0,4}:?[*_`]{0,3}"
    r"[ \t]{0,32}(?:\r?\n[ \t]{0,32}){1,3}(?:```[A-Za-z0-9_+\-]{0,20}[ \t]{0,32}\r?\n[ \t]{0,32})?"
    r"(?:[-*+>][ \t]{1,4}|:[ \t]{0,4})?)(`?)([^\s`]+)\3(?=[ \t]{0,32}\r?$)"
    r"((?:\r?\n(?=[A-Za-z0-9+/=_\-]{0,200}[0-9])[A-Za-z0-9+/=_\-]{1,200}(?=[ \t]{0,32}\r?$)){0,8})"
)
# Words after a label's name that name what it is about, not whose it is (`Password
# manager`, `Token limit`): a label that goes on with one is no secret's in the write check.
_NOT_OWNERS = set(
    (
        "manager managers reset santa scanning scanner scan alerts alert limit limits budget "
        "quota usage policy rotation strength generator vault store storage field form page "
        "screen flow"
    ).split()
)
_LABEL_LINKS = {"for", "of", "de", "du", "des", "pour", "d", "l"}
# A value made of plain words and numbers (`DataDome-bloque-le-serveur-2026`): written by a
# person, whatever its mix of capitals and digits.
_WORD_PART = re.compile(r"(?:[A-Z]?[a-z]{2,}|[A-Z]{2,}|[0-9]{1,4})(?:[A-Z][a-z]{2,})*")
_WORD_SPLIT = re.compile(r"[-_/.]")
_LABEL_SPLIT = re.compile(r"[\s,/'’]+")
_LABEL_MARKS = str.maketrans("()[]*`", "      ")
# An app password (Apple's `abcd-efgh-ijkl-mnop`, Google's `abcd efgh ijkl mnop`).
_APP_PASSWORD = re.compile(
    r"(?i)((?:app(?:lication)?[- ]?(?:specific[- ])?passwords?"
    r"|mots? de passe (?:d'|pour l'|pour une )?app\w*)[^\n]{0,60}?)"
    r"(?<![a-z])([a-z]{4}[- ]?[a-z]{4}[- ]?[a-z]{4}[- ]?[a-z]{4})(?![a-z])"
)
# A table cell holding a secret's name, then the cell with its value.
# The name cell and the border after it; `_cells` reads the value cell up to its own border.
_CELL = re.compile(
    r"([|│┃][ \t]{0,32}(`?)([A-Za-zÀ-ÖØ-öø-ÿ_][A-Za-zÀ-ÖØ-öø-ÿ0-9_.'’()\- ]{0,60}?)\2[ \t]{0,32})"
    r"([|│┃])"
)
_CELL_END = re.compile(r"[|│┃\n]")
_HEADER_WORDS = set(
    (
        "value values description default type notes note comment comments example required "
        "valeur usage where purpose scope meaning secret password token key"
    ).split()
)
# A name that is a whole identifier (`DB_PASSWORD`, `db_password`, `` `name` ``) at the head
# of its line, then its value as the next column, the next CSV field, or after an arrow.
_COLUMN = re.compile(
    r"(?m)^([ \t]*(?:[-*+>][ \t]+)?(`?)([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+|[a-z][a-z0-9]*(?:_[a-z0-9]+)+"
    r"|(?<=`)[A-Za-z_][A-Za-z0-9_.\-]{0,60}(?=`))\2"
    r"([ \t]{2,}|\t[ \t]*|,[ \t]*|[ \t]*(?:->|→|—|–)[ \t]*))(`?)([^\s,`]+)\5"
    r"(?=[ \t]{2,}|\t|[ \t]*,|[ \t]*$)"
)
_ARROW = re.compile(
    r"(?<![A-Za-z0-9_])([A-Za-z][A-Za-z0-9_\-]{1,60})"
    r"((?:[ \t]{0,4}\([^()\n]{1,30}\))?"
    r"(?:[ \t]{0,32}(?:->|→|—|–)[ \t]{0,32}|[ \t]{1,4}-[ \t]{1,4}))"
    r"(`?)([^\s`,;]+)\3"
)
# `the password (…) is set`: a value no person wrote, in brackets after a strong name.
_PAREN_VALUE = re.compile(
    r"(?i)(\b(?:password|passwd|passphrase|token|secret|mot de passe|mdp)[ \t]{0,4}\([ \t]{0,4})"
    r"([^()\s]{6,80})(?=[ \t]{0,4}\))"
)
# A Wi-Fi network and its key (`Wi-Fi : Livebox-1234 / …`), and the QR code's text
# (`WIFI:T:WPA;S:…;P:…;;`).
_WIFI = re.compile(
    r"(?i)(\bwi-?fi\b[^\n:=]{0,30}[:=][ \t]{0,8}[^\s/]{1,64}[ \t]{0,4}/[ \t]{0,4})(\S+)"
)
_WIFI_QR = re.compile(r"(WIFI:(?:[^;\n]{0,64};){0,6}?P:)((?:\\.|[^;\\\n]){1,200})")
# A seed phrase or a mnemonic: every word after its label.
_SEED_WORDS = re.compile(
    r"(?i)(\b(?:(?:seed|recovery|secret|backup|unlock)[ \t_\-]?phrase|mnemonic|phrase secr[eè]te"
    r"|phrase de r[ée]cup[ée]ration)[\"']?[ \t]{0,8}[:=][ \t]{0,8}[\"']?)"
    r"([a-zà-ÿ]{3,12}(?:[ \t]{1,4}[a-zà-ÿ]{3,12}){1,23})"
)
# A one-time password's secret in groups (`totp secret: JBSW Y3DP …`).
_OTP_GROUPS = re.compile(
    r"(?i)(\b(?:totp|2fa|otp|mfa|authenticator)\b[^\n:=]{0,30}[:=][ \t]{0,8})"
    r"([A-Z2-7]{4,}(?:[ \t]{1,2}[A-Z2-7]{4,}){0,15}=*)"
)
# An Apple app-specific password (`abcd-efgh-ijkl-mnop`) wherever it stands, when its line
# names a password or an app, or one group has no vowel (no word of a slug).
_APP_SHAPE = re.compile(
    r"(?<![A-Za-z0-9_/.\-])[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}(?![A-Za-z0-9_/.\-])"
)
_APP_SHAPE_HINT = re.compile(r"(?i)app|icloud|apple|pass|pw|mdp|mot de passe")
# A YAML key or a TOML table named like a secret, with nothing after it on its line: what
# the lines below it hold is masked (`password:` then `  value: …`, `password: |`).
_BLOCK_HEAD = re.compile(
    r"(?m)^([ \t]*)(?:-[ \t]+)?([\"']?)([A-Za-z0-9_.\-]+)\2[ \t]*:[ \t]*(?:[|>][+\-]?[0-9]?[ \t]*)?"
    r"(?:#[^\n]*)?$|^([ \t]*)\[\[?([A-Za-z0-9_.\-\"' ]+)\]\]?[ \t]*(?:#[^\n]*)?$"
)
_BLOCK_LINE = re.compile(
    r"([ \t]*(?:-[ \t]+)?(?:[\"']?[A-Za-z0-9_.\-]+[\"']?[ \t]*[:=][ \t]*)?)(\S[^\n]*?)([ \t\r]*)"
)
_BLOCK_LINES_MAX = 40
# Terraform's `variable "db_password" { default = "…" }`.
_TF_BLOCK = re.compile(
    r"\b(?:variable|output|locals|resource|data)[ \t]+\"([A-Za-z0-9_\-]+)\"(?:[ \t]+\"[^\"\n]*\")?"
    r"[ \t]*(?=\{)"
)
_TF_VALUE = re.compile(
    r"(\b(?:default|value)[ \t]*=[ \t]*)(\"(?:[^\"\\\n]|\\.)*\"|'[^'\n]*'|[^\s}]+)"
)
# The private members of a JSON Web Key.
_JWK_MEMBER = re.compile(
    r"(\\{0,8}\"(?:d|p|q|dp|dq|qi|k|oth)\\{0,8}\"[ \t]*:[ \t]*\\{0,8}\")([A-Za-z0-9_\-]{16,})"
)
_JWK_PRIVATE = ("d", "p", "q", "dp", "dq", "qi", "k", "oth")
# `localStorage.setItem("jwt", "…")`.
_STORAGE_SET = re.compile(
    r"((?:localStorage|sessionStorage)\.setItem\([ \t]*([\"'`])([^\"'`\n]{1,80})\2[ \t]*,[ \t]*)"
    + _QUOTED
)
_STORAGE_NAMES = {"jwt", "sid", "session", "auth", "bearer"}
# A name and its value as two arguments of a call or items of a list: WordPress's
# `define('DB_PASSWORD', '…')`, `os.Setenv("API_TOKEN", "…")`, `[["password", "…"]]`.
_PAIR_ARGS = re.compile(
    rf"([(\[][ \t]{{0,8}}([\"'])([A-Za-z_][A-Za-z0-9_.\-]{{0,60}})\2[ \t]{{0,8}},[ \t]{{0,8}})"
    rf"({_QUOTED})"
)
# A setter named after a secret: `conn.setPassword("…")`, `builder.withApiKey('…')`.
_SETTER = re.compile(rf"(\b(?:set|with|put)([A-Z][A-Za-z0-9]{{1,40}})\([ \t]{{0,8}})({_QUOTED})")
# Swift's value then its name: `keychain.set("…", forKey: "password")`.
_FOR_KEY = re.compile(
    rf"(\([ \t]{{0,8}})({_QUOTED})([ \t]{{0,8}},[ \t]{{0,8}}(?:forKey|forHTTPHeaderField|key"
    rf"|forName)[ \t]{{0,8}}:[ \t]{{0,8}}([\"'])([A-Za-z_][A-Za-z0-9_.\-]{{0,60}})\4)"
)
# A here-document (`<<EOF`, `<<~EOS`, PHP's `<<<EOT`): its lines are a value when a strong
# name is assigned it.
_HEREDOC = re.compile(r"<<(?:[-~]|<)?[ \t]{0,4}([\"']?)([A-Za-z_][A-Za-z0-9_]{0,40})\1")
_HEREDOC_NAME = re.compile(rf"([{_NAME_CHARS}]+)[\"'\]]{{0,2}}[ \t]{{0,8}}(?::=|=>|=|:)")
_HEREDOC_LINES_MAX = 200
# A table's or a CSV's header row naming a secret's column, and the rule below a header.
_TABLE_RULE = re.compile(r"[ \t|│┃+:\-─━┼]*[-─━][ \t|│┃+:\-─━┼]*")
_CELL_SPLIT = re.compile(r"([|│┃])")
_FIELD_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_.\-]{0,40}|(?i:mot de passe)")
_NO_VALUES = {"yes", "no", "oui", "non", "y", "n", "✓", "✗", "✔", "✘", "x", "-", "—"}
_HTML_CELL = re.compile(
    r"(?i)<tr\b[^<>]{0,200}>|</table>|(<t([hd])\b[^<>\n]{0,200}>[ \t]{0,32})([^<\n]{1,200}?)"
    r"([ \t]{0,32}</t\2>)"
)
# A Kubernetes Secret's `data:` and `stringData:`: every value below them is one.
_K8S_SECRET = re.compile(r"(?m)^kind:[ \t]*[\"']?Secret[\"']?[ \t]*$")
# A run of base64 that decodes to `user:password` (`echo -n jane:… | base64`, a client id and
# secret given together).
_B64_PAIR = re.compile(r"(?<![A-Za-z0-9+/_\-])[A-Za-z0-9+/]{12,400}={0,2}(?![A-Za-z0-9+/=_\-])")
_B64_USER = re.compile(rb"[A-Za-z0-9_.@+\-]{1,128}")
# A private key's DER in base64 without its header (`MIIEow…`): a SEQUENCE that opens on a
# version number, as PKCS#1, PKCS#8, SEC 1 and PKCS#12 keys do (a certificate or a public key
# opens on another SEQUENCE).
_DER_HEAD = re.compile(r"(?<![A-Za-z0-9+/])M[A-Za-z0-9+/]{15,}")
# One line of a key's body, as code, a quote or a listing writes it.
_KEY_UNIT_BREAK = re.compile(
    r"\r?\n|(?:\\{1,3}r)?\\{1,3}n|<br[ \t]*/?>|%0[dD]?%0[aA]|&#1[03];|&#[xX]0?[aAdD];"
    r"|\\x0[aAdD]|\\u000[aAdD]"
)
_KEY_UNIT_LEAD = re.compile(
    r"[ \t\"'`+,;>|*/#\-\[\]()$\\]*(?:[0-9]{1,6}(?:→|[ \t]*[:|\t]))?[ \t\"'`+,;>|*/#\-\[\]()$\\]*"
)
_KEY_UNIT_DECOR = " \t\r\"'`+,;>|*#-[]()$\\"
_KEY_CONTENT = re.compile(r"[A-Za-z0-9+/]{16,}={0,2}|(?:Proc-Type|DEK-Info|Comment):.{0,200}")
_KEY_UNITS_MAX = 400
_CURL_COOKIE = re.compile(r"((?<![A-Za-z0-9_\-])-b(?:[ \t]+|=))" + _QUOTED_OR_WORD)
_COOKIE_COMMANDS = {"curl", "wget", "http", "https", "xh", "curlie"}
_DOTTED = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+")
_IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
# What code reads as a variable: snake or camel case and no digit, or UPPER_SNAKE; a dotted
# part may hold digits but never starts on a capital word (`Winter.Is.Coming`).
_CODE_WORD = re.compile(r"[a-z_][A-Za-z_]*|[A-Z][A-Z_]*")
_CODE_PART = re.compile(r"[a-z_][A-Za-z0-9_]*|[A-Z][A-Z0-9_]*")
_OPAQUE = re.compile(r"[A-Za-z0-9+/=_\-]+")
# Type names after `password:` are a declaration (`password: string`), not a value.
_TYPE_WORDS = {"string", "str", "bytes", "bool", "boolean", "int", "number", "any", "secretstr"}
_PLACEHOLDERS = {
    "",
    "true",
    "false",
    "null",
    "none",
    "nil",
    "undefined",
    "xxx",
    "***",
    "...",
    "…",
    "redacted",
    "required",
    "optional",
    "include",
    "omit",
    "same-origin",
    "inherit",
}
# A value with no letter or digit that is a placeholder: marks, brackets, punctuation.
_PLACEHOLDER_SIGNS = frozenset("*.•…·-_~?#()[]{}<>/\\|,;:\"'`= ")
# What follows a label in prose, never its value (`the password: it expired`).
_PROSE = set(
    (
        "it it's its is was are be been the a an this that these those there here they we you "
        "he she i me my your our their not no yes see use used set none required expired "
        "missing wrong incorrect invalid empty needed changed reset ok same below above as in "
        "on at for to of and or if when with from by stored hidden masked unknown typed sent "
        "shown kept so then also only just never always must should will can may le la les "
        "un une est sont ce cette dans pour sur par avec sans voir pas plus non oui il elle "
        "nous vous ils de du des et ou si"
    ).split()
)


def redact(text: str, mask: str = MASK) -> str:
    """``text`` with every secret it seems to hold replaced by ``mask``. Any error masks
    the whole text: nothing leaves unchecked. A text a mask was written into is read once
    more: a mask can change what a rule sees around it (a run cut shorter, a command line
    joined to the one before), and what comes back is a text the rules leave as it is. A
    text with nothing to mask comes back as it was; one with a mask, as it was written but
    for the masks (``_as_written``)."""
    if not text:
        return text
    try:
        plain = text.replace(_HOLD, "")
        redacted = _redacted(_seen(plain))
        if _HOLD not in redacted:
            return plain
        for _ in range(_PASSES):
            if _HOLD not in redacted:
                break
            redacted = _redacted(redacted.replace(_HOLD, mask))
        return _as_written(plain, redacted.replace(_HOLD, mask), mask)
    except Exception as error:
        _failed(error)
        return mask


def holds_secret(text: str) -> bool:
    """Whether ``redact`` would mask anything in ``text``; a mask already there is not a
    secret, and ``redact`` reads its result again, so redacted text holds none (short of a
    text that still changes after the last pass)."""
    if not text:
        return False
    try:
        return _HOLD in _redacted(_seen(text.replace(_HOLD, "")))
    except Exception as error:
        _failed(error)
        return True


def bounded(text: str, bound: int) -> str:
    """``text`` cut at ``bound`` before it is redacted, so a huge paste costs no more than a
    long one. What was cut may be what made a secret recognisable (the `@host` after a URL's
    password, the end of a fixed-length token), so the run the cut fell in goes too."""
    if len(text) <= bound:
        return text
    head = text[:bound]
    blank = max(head.rfind(" "), head.rfind("\n"), head.rfind("\t"), head.rfind("\r"))
    return head[: blank + 1] if blank >= 0 else MASK


def redact_data(value: object, mask: str = MASK, plain_keys: tuple = ()) -> object:
    """A JSON-like value with every string in it redacted, and what a key named like a
    secret holds masked, so the result is always valid JSON again. The objects under
    ``plain_keys`` are keyed by data (logins, check names), not by setting names: their
    keys are redacted as text only. Like ``redact``, it fails closed: a value that could not
    be redacted (an error, or nested too deep) is masked whole, its key kept."""
    try:
        return _redacted_data(value, mask, plain_keys)
    except Exception as error:
        _failed(error)
        return mask


def _redacted_data(value: object, mask: str, plain_keys: tuple) -> object:
    if isinstance(value, str):
        return redact(value, mask)
    if isinstance(value, list):
        return [_redacted_item(item, mask, plain_keys) for item in value]
    if isinstance(value, tuple):
        return tuple(_redacted_item(item, mask, plain_keys) for item in value)
    if isinstance(value, dict):
        return _redacted_object(value, mask, plain_keys, False)
    return value


def _redacted_item(item: object, mask: str, plain_keys: tuple) -> object:
    try:
        return _redacted_data(item, mask, plain_keys)
    except Exception as error:
        _failed(error)
        return mask


def _redacted_object(value: dict, mask: str, plain_keys: tuple, plain: bool) -> dict:
    kept: dict = {}
    jwk = not plain and "kty" in value
    for key, item in value.items():
        try:
            item = _redacted_entry(str(key), item, mask, plain_keys, plain, jwk)
        except Exception as error:
            _failed(error)
            item = mask
        written = base = redact(str(key), mask)
        count = 2
        while written in kept:
            written = f"{base} ({count})"
            count += 1
        kept[written] = item
    return kept


def _redacted_entry(
    key: str, item: object, mask: str, plain_keys: tuple, plain: bool, jwk: bool
) -> object:
    name = _seen(key)
    if plain:
        return _redacted_data(item, mask, plain_keys)
    if jwk and name in _JWK_PRIVATE and isinstance(item, str) and not _placeholder(item):
        return mask
    if _secret_name(name) == "strong" and isinstance(item, (dict, list, tuple)):
        return _masked_below(item, mask)
    if _secret_key_value(name, item):
        return mask
    if isinstance(item, dict) and name in plain_keys:
        return _redacted_object(item, mask, plain_keys, True)
    return _redacted_data(item, mask, plain_keys)


def _masked_below(value: object, mask: str) -> object:
    """Every value below a key named like a secret, masked; the keys redacted as text."""
    if isinstance(value, dict):
        return {redact(str(key), mask): _masked_below(item, mask) for key, item in value.items()}
    if isinstance(value, list):
        return [_masked_below(item, mask) for item in value]
    if isinstance(value, tuple):
        return tuple(_masked_below(item, mask) for item in value)
    if value is None or isinstance(value, bool) or _placeholder(str(value)):
        return value
    return mask


def _secret_key_value(name: str, value: object) -> bool:
    if value is None or isinstance(value, (bool, dict, list, tuple)):
        return False
    text = value if isinstance(value, str) else _seen(str(value))
    strength = _secret_name(name)
    if strength is None or _placeholder(text) or text in _MASKS:
        return False
    if not isinstance(value, str) and len(text) < 6 and strength not in ("strong", "pin"):
        # A count (`"max_tokens": 4096`), never a strong name's PIN.
        return False
    return _value_masked(strength, text)


def _failed(error: Exception) -> None:
    for hook in _FAILURE_HOOKS:
        hook(error)


def _seen(text: str) -> str:
    """``text`` as a person reads it: control and format characters dropped (but blanks and
    ESC), compatibility forms folded (NFKC), look-alike letters inside a Latin word read as
    Latin (`pаssword` with a Cyrillic `а`)."""
    if "\x1b" in text:
        # A colour sequence reads as nothing.
        text = _CSI.sub("", text)
    if text.isascii():
        return _LONG_BLANKS.sub(r"\1", _HIDDEN_ASCII.sub("", text))
    kept = unicodedata.normalize("NFKC", "".join(ch for ch in text if _shown(ch)))
    if any("\u0370" <= ch <= "\u052f" for ch in kept):
        kept = _LETTER_RUN.sub(_latin_run, kept)
    return _LONG_BLANKS.sub(r"\1", kept)


def _shown(ch: str) -> bool:
    if ch in _IGNORED or "︀" <= ch <= "️" or "\U000e0100" <= ch <= "\U000e01ef":
        # Variation selectors change how a character is drawn, never what it reads.
        return False
    if ch.isspace() or ch == "\x1b":
        return True
    return unicodedata.category(ch) not in ("Cc", "Cf", "Cs")


def _latin_run(match: re.Match[str]) -> str:
    run = match.group()
    if run.isascii() or not any(ch.isascii() for ch in run):
        return run
    return run.translate(_LOOK_ALIKES)


def _as_written(original: str, redacted: str, mask: str) -> str:
    """``redacted`` (``original`` as the rules read it, some parts replaced by ``mask``)
    with every part no mask covers put back as ``original`` writes it (`m²`, not `m2`).
    Kept only when it reads exactly as ``redacted``, so it holds nothing more; else
    ``redacted``."""
    if not mask or (
        original.isascii()
        and "\x1b" not in original
        and not _HIDDEN_ASCII.search(original)
        and not _LONG_BLANKS.search(original)
    ):
        return redacted
    folded, starts = _seen_map(original)
    if folded != _seen(original):
        return redacted
    pieces = redacted.split(mask)
    parts = []
    pos = 0
    for index, piece in enumerate(pieces):
        if index == 0:
            at = 0 if folded.startswith(piece) else -1
        elif index == len(pieces) - 1:
            at = len(folded) - len(piece)
            if at < pos or not folded.endswith(piece):
                at = -1
        else:
            at = folded.find(piece, pos)
        if at < 0:
            return redacted
        if index:
            parts.append(mask)
        # What the text opens on and the rules read as nothing (a colour) stays.
        parts.append(original[starts[at] if index else 0 : starts[at + len(piece)]])
        pos = at + len(piece)
    written = "".join(parts)
    return written if _seen(written) == redacted else redacted


def _seen_map(text: str) -> tuple[str, list[int]]:
    """``text`` folded one character and its combining marks at a time, as ``_seen`` reads
    it when folding is local, and where each folded character's source starts in ``text``
    (one more entry: the end). A blank past the bound of its run folds to nothing."""
    folded = []
    starts = []
    index = 0
    blanks = 0
    while index < len(text):
        if text[index] == "\x1b":
            sequence = _CSI.match(text, index)
            if sequence:
                index = sequence.end()
                continue
        end = index + 1
        while end < len(text) and unicodedata.combining(text[end]):
            end += 1
        shown = "".join(ch for ch in text[index:end] if _shown(ch))
        kept = unicodedata.normalize("NFKC", shown) if not shown.isascii() else shown
        if kept.isspace() and "\r" not in kept and "\n" not in kept:
            kept = kept[: max(0, _BLANK_RUN - blanks)]
            blanks += len(kept) if kept else 1
        elif kept:
            blanks = 0
        folded.append(kept)
        starts.extend([index] * len(kept))
        index = end
    starts.append(len(text))
    seen = "".join(folded)
    if any("Ͱ" <= ch <= "ԯ" for ch in seen):
        seen = _LETTER_RUN.sub(_latin_run, seen)
    return seen, starts


def _redacted(text: str) -> str:
    return _rules(_decoded_masks(text, _rules))


def _decoded_masks(text: str, rules) -> str:
    """``text`` with the masks ``rules`` put in it once its encoded spellings are written
    out (`ghp\\_…`, `password%3D…`, `&quot;password&quot;`), each over the part of ``text``
    that spells what it covers. When they cannot be placed back exactly, the whole text is
    masked."""
    if not _ENCODED.search(text):
        return text
    decoded, starts = _decoded(text)
    masked = rules(decoded)
    if _HOLD not in masked:
        return text
    pieces = masked.split(_HOLD)
    parts = []
    pos = 0
    for index, piece in enumerate(pieces):
        if index == 0:
            at = 0 if decoded.startswith(piece) else -1
        elif index == len(pieces) - 1:
            at = len(decoded) - len(piece)
            if at < pos or not decoded.endswith(piece):
                at = -1
        else:
            at = decoded.find(piece, pos)
        if at < 0:
            return _HOLD
        if index:
            parts.append(_HOLD)
        parts.append(text[starts[at] : starts[at + len(piece)]])
        pos = at + len(piece)
    placed = "".join(parts)
    return placed if _decoded(placed)[0] == masked else _HOLD


def _decoded(text: str) -> tuple[str, list[int]]:
    """``text`` with its encoded spellings written out, and where each character of it
    starts in ``text`` (one more entry: the end)."""
    parts = []
    starts: list[int] = []
    pos = 0
    for found in _ENCODED.finditer(text):
        parts.append(text[pos : found.start()])
        starts.extend(range(pos, found.start()))
        char = _decoded_char(found.group())
        parts.append(char)
        if char == found.group():
            starts.extend(range(found.start(), found.end()))
        else:
            starts.extend([found.start()] * len(char))
        pos = found.end()
    parts.append(text[pos:])
    starts.extend(range(pos, len(text) + 1))
    return "".join(parts), starts


def _decoded_char(spelling: str) -> str:
    if spelling[0] == "\\":
        if spelling[1] in "ux":
            code = int(spelling[2:], 16)
        else:
            return spelling[1]
    elif spelling[0] == "%":
        code = int(spelling[1:], 16)
    elif spelling[1] == "#":
        number = spelling[2:-1]
        code = int(number[1:], 16) if number[:1] in ("x", "X") else int(number)
    else:
        return _ENTITIES[spelling[1:-1]]
    if code in (10, 13) or 0x20 <= code <= 0x7E:
        return chr(code)
    return spelling


def _rules(text: str) -> str:
    # Each pattern runs only when the text holds a literal every match of it needs, so
    # plain prose costs a few substring scans. Masking only removes text and adds the
    # hold mark, so the hints taken before stay a superset.
    lower = text.lower()
    if "private" in lower:
        text = _held(text, _private_keys(text))
        if "end" in lower:
            text = _orphan_key_ends(text)
    if "private-lines:" in lower:
        text = _PPK.sub(_HOLD, text)
    if "LS0tLS1CRUdJTi" in text:
        text = _B64_PEM.sub(_b64_pem, text)
    if "MI" in text or "MH" in text:
        text = _der_keys(text)
    text = _token_shapes(text)
    text = _ADO_PAT.sub(_ado_pat, text)
    text = _url_secrets(text, lower, _url_credentials, _bare_credentials)
    if "ntfy.sh/" in lower:
        text = _NTFY.sub(_ntfy, text)
    if "cookie" in lower:
        text = _COOKIE.sub(_cookie, text)
    if "-b" in text:
        text = _CURL_COOKIE.sub(_curl_cookie, text)
    if "\ttrue\t" in lower or "\tfalse\t" in lower:
        text = _COOKIE_JAR.sub(_kept_or_masked, text)
    if "setitem" in lower:
        text = _STORAGE_SET.sub(_storage_set, text)
    if "authorization" in lower:
        text = _AUTH_HEADER.sub(_auth_header, text)
    if any(hint in lower for hint in _HEADER_HINTS):
        text = _HEADER.sub(_header, text)
    if "header" in lower or "_param" in lower:
        text = _HEADER_DIRECTIVE.sub(_header_directive, text)
    hinted = any(hint in lower for hint in _NAME_HINTS)
    if hinted and "</" in text:
        text = _XML_ELEMENT.sub(_xml_element, text)
        text = _MARKUP_LABEL.sub(_markup_label, text)
    if hinted and "cdata" in lower:
        text = _XML_CDATA.sub(_xml_element, text)
    if hinted and "val" in lower:
        text = _NAME_VALUE.sub(_name_value, text)
    if "password" in lower and ("machine" in lower or "default" in lower):
        text = _NETRC.sub(_kept_or_masked, text)
        if "machine" in lower:
            text = _NETRC_LINE.sub(_kept_or_masked, text)
    if "bearer" in lower or "basic" in lower:
        text = _BEARER.sub(_bearer, text)
    if "pass:" in text:
        text = _OPENSSL_PASS.sub(_kept_or_masked, text)
    if hinted and "-" in text:
        text = _flags(text)
    if "-" in text and ":" in text:
        text = _USER_FLAG.sub(_user_flag, text)
        text = _USER_TOKEN.sub(_user_token, text)
    text = _command_passwords(text, lower)
    text = _commands(text, lower)
    if (
        "setenv" in lower
        or "setx" in lower
        or "ENV" in text
        or "configure" in lower
        or ("define" in lower or "set -" in lower)
    ):
        text = _SETENV.sub(_setenv, text)
    if hinted and "<<" in text:
        text = _heredocs(text)
    text = _settings(text, lower, hinted)
    text = _misc_labels(text, lower)
    if hinted:
        text = _calls(text)
        text = _layouts(text)
        text = _assignments(text)
        text = _labels(text)
    if "kty" in text:
        text = _JWK_MEMBER.sub(_kept_prefix, text)
    if any(hint in lower for hint in _FRENCH_HINTS):
        text = _FRENCH_PASSWORD.sub(_kept_or_masked, text)
    if "app" in lower:
        text = _APP_PASSWORD.sub(_kept_or_masked, text)
    return text


def _token_shapes(text: str) -> str:
    """Every token shape masked, with what is wrapped onto the next lines and an AWS secret
    key near its key id; the Hub's pairing code after its label; a base64 `user:password`."""
    aws = "AKIA" in text or "ASIA" in text
    if any(hint in text for hint in _TOKEN_HINTS):
        text = _TOKENS.sub(_HOLD, text)
    if "." in text or "==" in text:
        text = _LOOSE_TOKENS.sub(_HOLD, text)
    if "code" in text.lower():
        text = _PAIRING_LABEL.sub(_kept_prefix, text)
    text = _B64_PAIR.sub(_b64_pair, text)
    if _HOLD in text:
        text = _WRAPPED.sub(_HOLD, text)
        text = _AWS_PAIR.sub(_aws_pair, text)
        if aws:
            text = _aws_later(text)
    return text


def _aws_later(text: str) -> str:
    """An AWS secret key further on its key id's line or on the next one (a text table's
    columns, `AKIA… / …`)."""
    parts = []
    pos = 0
    hold = text.find(_HOLD)
    while hold >= 0:
        first = text.find("\n", hold)
        second = -1 if first < 0 else text.find("\n", first + 1)
        end = min(len(text) if second < 0 else second, hold + 400)
        found = _AWS_LATER.search(text, max(hold + 1, pos), min(len(text), end + 64))
        if found and found.start() < end:
            parts.append(text[pos : found.start()])
            parts.append(_HOLD)
            pos = found.end()
        hold = text.find(_HOLD, max(hold + 1, pos))
    parts.append(text[pos:])
    return "".join(parts)


def _url_secrets(text: str, lower: str, credentials, bare, query=None) -> str:
    """A URL's password and user token, written out, with escaped slashes or
    percent-encoded, a scheme-less `user:password@host`, an Oracle connect string and a URL's
    secret query parameters; ``credentials``, ``bare`` and ``query`` decide on each one."""
    if "//" in text or "\\/" in text:
        text = _URL_CREDENTIALS.sub(credentials, text)
        text = _URL_USER.sub(_url_user, text)
    if "%3a%2f%2f" in lower and "%40" in text:
        text = _URL_ENCODED.sub(credentials, text)
    if "@" in text and ":" in text:
        text = _BARE_CREDENTIALS.sub(bare, text)
    if "/" in text and (
        "@//" in text or "sql" in lower or "rman" in lower or "dp " in lower or "oracle" in lower
    ):
        text = _ORACLE.sub(_oracle, text)
    if "=" in text and (any(lead in text for lead in "?&;#") or "\\u0026" in text or "%26" in text):
        text = _URL_QUERY.sub(query or _url_query, text)
    return text


def _commands(text: str, lower: str) -> str:
    """The password a command takes as an argument of its own."""
    if "securestring" in lower:
        text = _SECURE_STRING.sub(_kept_or_masked, text)
    if "htpasswd" in lower:
        text = _HTPASSWD.sub(_htpasswd, text)
    if "chpasswd" in lower:
        text = _CHPASSWD.sub(_kept_or_masked, text)
    if ("echo" in lower or "printf" in lower) and any(hint in lower for hint in _STDIN_HINTS):
        text = _STDIN_SECRET.sub(_kept_or_masked, text)
    if ("echo" in lower or "printf" in lower) and "base64" in lower:
        text = _STDIN_BASE64.sub(_base64_input, text)
    if "btoa" in lower or "encode" in lower:
        text = _ENCODED_PAIR.sub(_encoded_pair, text)
    if "expect" in lower and "send" in lower:
        text = _EXPECT_SEND.sub(_expect_send, text)
    if "doppler" in lower:
        text = _DOPPLER_SET.sub(_doppler, text)
    if "secrets" in lower or "config:" in lower or "variables" in lower or "env" in lower:
        text = _SECRETS_SET.sub(_secrets_set, text)
    if "from-literal" in lower:
        text = _FROM_LITERAL.sub(_kept_or_masked, text)
    if "session_upload" in lower:
        text = _PAIR_COMMAND.sub(_kept_or_masked, text)
    return text


def _settings(text: str, lower: str, hinted: bool) -> str:
    """Settings written with no sign: SQL's `PASSWORD '…'`, redis' `requirepass …` and
    `AUTH …`, a router's `username … password …`, a `.pgpass` line."""
    if (
        "password" in lower
        or "identified" in lower
        or "requirepass" in lower
        or ("masterauth" in lower)
    ):
        text = _SQL_PASSWORD.sub(_sql_password, text)
        if "identified" in lower:
            text = _ORACLE_BY.sub(_kept_or_masked, text)
    if hinted or "requirepass" in lower or "masterauth" in lower:
        text = _SPACED_SETTING.sub(_spaced_setting, text)
    if ("username" in lower or "enable" in lower) and ("password" in lower or "secret" in lower):
        text = _CISCO.sub(_kept_or_masked, text)
    if "AUTH" in text:
        text = _REDIS_AUTH.sub(_kept_or_masked, text)
    if text.count(":") >= 4:
        text = _PGPASS.sub(_kept_or_masked, text)
    return text


def _layouts(text: str) -> str:
    """Secrets laid out rather than assigned: a table, columns, an arrow, a YAML or TOML
    block below a secret's name, a Terraform variable, a login and password given
    together."""
    if "/" in text:
        text = _PAIR_LABEL.sub(_kept_or_masked, text)
    if "|" in text or "│" in text or "┃" in text:
        text = _cells(text)
    text = _COLUMN.sub(_column, text)
    if "->" in text or "→" in text or "—" in text or "–" in text or " - " in text:
        text = _ARROW.sub(_arrow, text)
    if "\n" in text:
        text = _blocks(text)
        text = _NEXT_LINE.sub(_next_line, text)
        if "|" in text or "," in text or "\t" in text or "│" in text:
            text = _header_columns(text)
    if "<th" in text.lower():
        text = _html_columns(text)
    if "{" in text and ("variable" in text or "output" in text or "locals" in text):
        text = _terraform(text)
    return text


def _private_keys(text: str) -> list[tuple[int, int]]:
    """Each private key block, from its header to the first END line after it, else to the
    end of the key lines right after the header. The END line found is kept for the headers
    before it, so the search stays linear however many headers the text holds."""
    spans = []
    pos = 0
    end_line = None
    no_more_ends = False
    while True:
        head = _PEM_HEAD.search(text, pos)
        if head is None:
            return spans
        if not no_more_ends and (end_line is None or end_line.start() < head.end()):
            end_line = _PEM_END.search(text, head.end())
            no_more_ends = end_line is None
        if end_line is not None and end_line.start() >= head.end():
            end = end_line.end()
        else:
            end = _KEY_LINES.match(text, head.end()).end()
            end = max(end, _key_body_end(text, end))
        spans.append((head.start(), end))
        pos = end


def _held(text: str, spans: list[tuple[int, int]]) -> str:
    """``text`` with each of these spans, in order and apart, replaced by the hold mark."""
    parts = []
    pos = 0
    for start, end in spans:
        parts.append(text[pos:start])
        parts.append(_HOLD)
        pos = end
    parts.append(text[pos:])
    return "".join(parts)


def _orphan_key_ends(text: str) -> str:
    """A key's END line left with no BEGIN (a paste that starts inside the key): the END
    line goes with the base64 right before it, on its line and on the lines above."""
    parts = []
    pos = 0
    for found in _PEM_END.finditer(text):
        start = found.start()
        while start > pos and text[start - 1] in _BASE64_CHARS:
            start -= 1
        while start > pos and text[start - 1] in _KEY_UNIT_DECOR:
            start -= 1
        while start > pos and text[start - 1] == "\n":
            above = text.rfind("\n", pos, start - 1) + 1
            line = text[max(above, pos) : start - 1]
            core = line[_KEY_UNIT_LEAD.match(line).end() :].rstrip(_KEY_UNIT_DECOR)
            if not core or not _BASE64_LINE.fullmatch(core):
                break
            start = max(above, pos)
        parts.append(text[pos:start])
        parts.append(_HOLD)
        pos = found.end()
    parts.append(text[pos:])
    return "".join(parts)


def _b64_pem(match: re.Match[str]) -> str:
    """A base64 PEM block, masked when it decodes to a private key (or cannot be read)."""
    head = match.group()[:120]
    head = head[: len(head) - len(head) % 4]
    try:
        decoded = binascii.a2b_base64(head)
    except (binascii.Error, ValueError):
        return _HOLD
    return _HOLD if b"PRIVATE KEY" in decoded else match.group()


def _quoting(value: str) -> tuple[str, str, bool]:
    """A quoted value's opening (string prefix and quote), its quote, and whether it was
    closed; ``("", "", False)`` for a bare value."""
    found = _OPENING.match(value)
    if not found:
        return "", "", False
    opening, quote = found.group(0), found.group(1)
    inner = value[len(opening) :]
    return opening, quote, len(inner) >= len(quote) and inner.endswith(quote)


def _is_quoted(value: str) -> bool:
    return _OPENING.match(value) is not None


def _unquoted(value: str) -> str:
    opening, quote, closed = _quoting(value)
    inner = value[len(opening) :]
    return inner[: len(inner) - len(quote)] if closed else inner


def _masked(value: str) -> str:
    """The value's quotes around the mask: the opening one, and the closing one when the
    value had it."""
    opening, quote, closed = _quoting(value)
    return opening + _HOLD + (quote if closed else "")


def _placeholder(bare: str) -> bool:
    """A value that is not one: empty, a mask, a word such as ``none``, a row of stars or
    x, marks only, or a reference to a value kept elsewhere."""
    bare = bare.strip()
    if bare in _MASKS or bare.lower() in _PLACEHOLDERS:
        return True
    if not any(ch.isalnum() for ch in bare):
        return len(bare) <= 2 or set(bare) <= _PLACEHOLDER_SIGNS
    if set(bare) <= set("*xX.•"):
        return True
    return _reference(bare)


def _reference(bare: str) -> bool:
    """A reference that reads as one: `$name` and `%name%` name a plausible variable, and
    `<…>` reads as a placeholder (`<your key>`, `<API_TOKEN>`, not `<Correct Horse>`)."""
    if _REFERENCE_VALUE.fullmatch(bare) is None:
        return False
    if bare.startswith("$") and bare[1:2] not in ("{", "("):
        return _VARIABLE.fullmatch(bare[1:]) is not None
    if bare.startswith("%") and bare.endswith("%"):
        return _VARIABLE.fullmatch(bare[1:-1]) is not None
    if bare.startswith("<"):
        inner = bare[1:-1]
        return (
            _ANGLE_NAME.fullmatch(inner) is not None or _PLACEHOLDER_WORD.search(inner) is not None
        )
    return True


def _literal_reference(value: str, quote: str, sign: str) -> bool:
    """A `$name` or `%name%` written where nothing expands it: in single quotes, or as a
    JSON string (`"password": "$…"`)."""
    bare = _unquoted(value)
    if "{{" in bare or bare[:1] not in ("$", "%") or not _REFERENCE_VALUE.fullmatch(bare):
        return False
    if value.startswith("'"):
        return True
    return '"' in quote and sign == ":" and value.startswith('"') and not bare.startswith("${")


def _tokenish(bare: str) -> bool:
    """A value shaped like a generated key: one word, long, or mixing letters and digits."""
    if any(ch.isspace() for ch in bare):
        return False
    mixed = any(ch.isdigit() for ch in bare) and any(ch.isalpha() for ch in bare)
    return len(bare) >= 20 or (len(bare) >= 8 and mixed)


def _generated(bare: str) -> bool:
    """A value that looks generated rather than written: digits among letters, or a long
    opaque run."""
    has_digit = any(ch.isdigit() for ch in bare)
    return (len(bare) >= 8 and has_digit) or (len(bare) >= 16 and bool(_OPAQUE.fullmatch(bare)))


def _random_looking(bare: str) -> bool:
    """A value no person wrote as a setting: capitals, small letters and digits mixed, or a
    long opaque run with digits; never a path or a URL."""
    if len(bare) < 10 or any(ch.isspace() for ch in bare) or "://" in bare:
        return False
    if _PATH_START.match(bare):
        return False
    upper = any(ch.isupper() for ch in bare)
    lower = any(ch.islower() for ch in bare)
    digit = any(ch.isdigit() for ch in bare)
    if upper and lower and digit:
        return True
    return len(bare) >= 20 and digit and (upper or lower) and _OPAQUE.fullmatch(bare) is not None


def _value_masked(strength: str, bare: str) -> bool:
    """Whether a value under a name of this strength is masked."""
    if strength == "strong":
        return True
    if strength == "weak":
        return _tokenish(bare)
    if strength == "pin":
        return (bare.isdigit() and 4 <= len(bare) <= 8) or _tokenish(bare)
    return _random_looking(bare)


def _secret_name(name: str) -> str | None:
    """How much a name says secret: "strong", "weak" for one that only may (``*_KEY``,
    ``*_PAT``, ``AUTH``, whose values are masked only when they look generated), "setting"
    for a setting about a secret (``TOKEN_TTL``, masked only when its value looks random),
    else None. Qualifiers at the end (``_PROD``, ``_2``, ``_V2``) change nothing."""
    lower = name.lower()
    if lower in _NOT_SECRET_NAMES:
        return None
    words = _words(name)
    while len(words) > 1 and (
        words[-1] in _QUALIFIERS or words[-1].isdigit() or _VERSION_WORD.fullmatch(words[-1])
    ):
        words.pop()
    if not words:
        return None
    if len(words) > 1 and words[-1] in _NOT_SECRET_ENDS:
        return "setting" if _secret_words(lower, words[:-1]) else None
    return _secret_words(lower, words)


def _secret_words(lower: str, words: list[str]) -> str | None:
    if _STRONG_WORD.search(lower):
        return "strong"
    if "dsn" in words or any(word in _PASS_WORDS for word in words):
        return "strong"
    if "mot" in words and "passe" in words:
        return "strong"
    if any(_GLUED_PASS.fullmatch(word) for word in words):
        return "strong"
    if words[-1] in ("phrase", "phrases") and any(word in _PHRASE_OWNERS for word in words):
        return "strong"
    if words[-1] == "mnemonic":
        return "strong"
    if words[-1] in ("totp", "2fa", "otp") or words[-2:] == ["2", "fa"]:
        # `TOTP: <base32>`, not `2FA: enabled`.
        return "weak"
    if "clé" in words or "cle" in words:
        return "strong" if any(word in _KEY_OWNERS for word in words) else "weak"
    while len(words) > 1 and words[-1] in _KEY_FORMATS and words[-2] in ("key", "keys"):
        words = words[:-1]
    last = words[-1]
    if last.endswith("key") and last[:-3] in _KEY_OWNERS:
        return "strong"
    if last in ("key", "keys"):
        if len(words) > 1 and words[-2] in _KEY_OWNERS:
            return "strong"
        return "weak"
    if last.endswith("key") and len(last) > 4:
        # `AWSKEY`, `mykey`: may be one.
        return "weak"
    if last == "pin" and (len(words) == 1 or words[-2] in _PIN_OWNERS):
        return "strong"
    if words[-2:] == ["pin", "code"]:
        return "strong"
    if last in ("pin", "spin") or (last == "code" and len(words) > 1 and words[-2] in _PIN_OWNERS):
        # `TRADE_REPUBLIC_PIN`, the car's `S-PIN`, `alarm code`: a PIN of a few digits.
        return "pin"
    if last == "seed":
        return "strong" if any(word in _SEED_OWNERS for word in words) else "weak"
    if last in _WEAK_ENDS:
        return "weak"
    return None


def _words(text: str) -> list[str]:
    return [word.lower() for word in _SEGMENT.findall(text)]


def _code_value(name: str, bare: str) -> bool:
    """A bare value that reads as code: a dotted reference (``self.token``) or a variable
    named after the setting, word for word (``token=token``, ``password=password_input``,
    not ``token=mytokenvalue``), written as code writes names (not ``AdminPassword``,
    ``Password_123``, ``Winter.Is.Coming``). Never one with a generated-looking part
    (``token_8f3a9c2e``)."""
    words = _words(bare)
    if _IDENTIFIER.fullmatch(bare):
        if not _CODE_WORD.fullmatch(bare):
            return False
        keyword = _SENSITIVE_END.search(name)
        wanted = _words(keyword.group()) if keyword else _words(name)[-1:]
        size = len(wanted)
        if len("".join(wanted)) < 3 or not any(
            words[i : i + size] == wanted for i in range(len(words) - size + 1)
        ):
            return False
    elif not _DOTTED.fullmatch(bare) or not all(
        _CODE_PART.fullmatch(part) for part in bare.split(".")
    ):
        return False
    return not any(any(ch.isdigit() for ch in word) and len(word) >= 4 for word in words)


def _starts_line(text: str, start: int) -> bool:
    """Whether the name at ``start`` starts its line, maybe after `export` or a list mark."""
    floor = max(0, start - 120)
    line = text.rfind("\n", floor, start) + 1
    if not line and floor:
        return False
    return _LINE_HEAD.fullmatch(text, line, start) is not None


def _tuple_target(text: str, start: int) -> bool:
    """Whether the name at ``start`` is one of a tuple assignment's targets."""
    floor = max(0, start - 200)
    line = text.rfind("\n", floor, start) + 1
    if not line and floor:
        return False
    return _TUPLE_TARGETS.fullmatch(text, line, start) is not None


def _run_end(text: str, pos: int) -> int:
    """Where a bare value that ends at ``pos`` really ends: what is glued on after one of
    the characters that end a bare value belongs to it, unless it starts the next pair of a
    connection string."""
    while True:
        glued = _GLUED.match(text, pos)
        if not glued or _NEXT_PAIR.match(text, glued.end()):
            return pos
        pos = _UNGLUED_RUN.match(text, glued.end()).end()


def _line_end(text: str, pos: int) -> int:
    """The end of the line from ``pos``, less a trailing comment and spaces."""
    end = text.find("\n", pos)
    end = len(text) if end < 0 else end
    comment = _TRAILING_COMMENT.search(text, pos, end)
    if comment:
        end = comment.start()
    while end > pos and text[end - 1] in " \t\r":
        end -= 1
    return end


def _statement_end(text: str, pos: int) -> int:
    """Where the statement from ``pos`` ends; past the bound, at the end of its line."""
    bound = pos + _STATEMENT_MAX
    end = _STATEMENT.match(text, pos, min(len(text), bound)).end()
    if end < bound:
        return end
    line = text.find("\n", end)
    return len(text) if line < 0 else line


def _bracket_end(text: str, pos: int) -> int | None:
    """Where the bracket opened at ``pos`` closes, quoted runs skipped; None when another
    bracket closes it or the text ends first, ``_OPEN_PAST_BOUND`` when it is still open at
    the bound."""
    closing = []
    bound = pos + _BRACKET_MAX
    for found in _BRACKET_TOKEN.finditer(text, pos, min(len(text), bound)):
        token = found.group()
        if token in _BRACKETS:
            closing.append(_BRACKETS[token])
        elif token in (")", "]", "}"):
            if not closing or closing.pop() != token:
                return None
            if not closing:
                return found.end()
    return _OPEN_PAST_BOUND if bound < len(text) else None


def _holds_literal(region: str) -> bool:
    """Whether a bracketed value or a statement holds a literal: a quoted value that is no
    placeholder (a JSON key, followed by its colon, is none), or a generated-looking word."""
    for found in _QUOTED_RUN.finditer(region):
        after = region[found.end() : found.end() + 3].lstrip(" \t")
        if after.startswith(":") or _placeholder(_unquoted(found.group())):
            continue
        return True
    return any(_random_looking(word) for word in _OPAQUE_WORD.findall(region))


def _later_literal(text: str, pos: int) -> int | None:
    """The end of the statement from ``pos`` when a fallback, more of the value or a
    conditional's other branch comes in it (outside a string) with a literal after it that
    is no placeholder (`or ""` is none), else None."""
    ahead = text[pos : pos + _STATEMENT_MAX]
    if not any(hint in ahead for hint in _FALLBACK_HINTS):
        return None
    scanned = _STATEMENT.match(text, pos, min(len(text), pos + _STATEMENT_MAX)).end()
    rest = text[pos:scanned]
    runs = [(found.start(), found.end(), found.group()) for found in _QUOTED_RUN.finditer(rest)]
    comment = _outside(runs, _TRAILING_COMMENT.finditer(rest))
    if comment is not None:
        runs = [run for run in runs if run[0] < comment.start()]
        rest = rest[: comment.start()]
    found = _outside(runs, _FALLBACK_LATER.finditer(rest))
    if found is None:
        return None
    after = found.end()
    if not any(start >= after and not _placeholder(_unquoted(run)) for start, _, run in runs):
        return None
    return _statement_end(text, pos)


def _empty_fallback(text: str, pos: int) -> bool:
    """Whether the fallback from ``pos`` is a placeholder (`or ""`, `|| null`), alone in
    the statement but for a trailing comment."""
    end = _statement_end(text, pos)
    comment = _TRAILING_COMMENT.search(text, pos, end)
    tail = text[pos : comment.start() if comment else end].strip()
    return _placeholder(_unquoted(tail))


def _outside(runs: list[tuple[int, int, str]], matches) -> re.Match[str] | None:
    """The first of ``matches`` (in order) that starts outside every quoted run."""
    index = 0
    for found in matches:
        while index < len(runs) and runs[index][1] <= found.start():
            index += 1
        if index < len(runs) and runs[index][0] <= found.start():
            continue
        return found
    return None


def _assignment(match: re.Match[str]) -> tuple[str, int] | None:
    """The assignment with its value masked and where the masked part ends, or None when
    the value stays."""
    name, quote, _, sign, value = match.groups()
    if value in _MASKS or not _HINT_IN_NAME.search(name) or _a_mask(match):
        return None
    strength = _secret_name(name)
    if strength is None:
        # `Pwd=` of a connection string, not the working directory.
        if name.lower() != "pwd" or sign != "=" or _PATH_START.match(_unquoted(value)):
            return None
        strength = "strong"
    text = match.string
    start = match.start(5)
    head = text[match.start() : start]
    end = match.end()
    quoted = _is_quoted(value)
    if strength == "strong" and sign in ("=", ":=") and _tuple_target(text, match.start()):
        # `user, password = "jane", "…"`: every literal of the statement.
        stop = _statement_end(text, start)
        if _holds_literal(text[start : min(stop, start + _STATEMENT_MAX)]):
            return head + _HOLD, stop
    if not quoted and strength == "strong" and value in ("new", "await", "yield"):
        # `new SecureString("…")`, `new NetworkCredential("", "…").SecurePassword`.
        stop = _statement_end(text, start)
        if _holds_literal(text[start : min(stop, start + _STATEMENT_MAX)]):
            return head + _HOLD, stop
    if not quoted and strength == "strong" and value[:1] in _BRACKETS:
        # `("…")`, `["…"]`, `{"value": "…"}`, Go's `[]byte("…")`: the whole value.
        closed = _bracket_end(text, start)
        unbounded = closed == _OPEN_PAST_BOUND
        if unbounded or closed is None:
            stop = _statement_end(text, start)
        elif _BRACKET_GLUED.match(text, closed):
            stop = _statement_end(text, closed)
        else:
            stop = closed
        if unbounded or stop - start > _BRACKET_MAX:
            # Still open at the bound, or a statement that runs past it: nothing says what
            # the rest holds, so it goes, read once (a long line stays linear).
            return head + _HOLD, stop
        if _holds_literal(text[start:stop]):
            return head + _HOLD, stop
    if not quoted:
        harmless = _REFERENCE_VALUE.fullmatch(value) or _CALL_VALUE.fullmatch(value)
        fallback = (harmless or value.startswith("$(")) and _FALLBACK.match(text, end)
        if fallback and not _empty_fallback(text, fallback.end()):
            return head + _HOLD, _statement_end(text, end)
        if len(value) >= _VALUE_MAX:
            end = _BARE_TAIL.match(text, end).end()
        if any(ch.isalnum() for ch in value):
            end = _run_end(text, end)
            value = text[start:end]
    glued = quoted and end < len(text) and text[end] not in _VALUE_STOPS
    if glued:
        end = _GLUED_ON.match(text, end).end()
        value = text[start:end]
    result = _assignment_value(match, strength, value, end, glued)
    if result is not None and quoted:
        result = _quoted_rest(text, value, result)
    if result is not None and not quoted and sign == "=":
        tail = _CONNECTION_TAIL.match(text, result[1])
        if tail:
            result = (result[0], tail.end())
    if strength != "strong" or sign == "=>":
        return result
    # A literal further in the statement (`args.password or "…"`, `x if prod else "…"`).
    later = _later_literal(text, result[1] if result else end)
    return (head + _HOLD, later) if later is not None else result


def _a_mask(match: re.Match[str]) -> bool:
    """Whether the name is a mask's word (`[secret]:` is no assignment)."""
    start = match.start()
    return (
        match.group(2) == "]"
        and start > 0
        and match.string[start - 1] == "["
        and f"[{match.group(1)}]" in _MASKS
    )


def _quoted_rest(text: str, value: str, result: tuple[str, int]) -> tuple[str, int]:
    """A masked quoted value with what belongs to it after it: the rest of a quote that
    holds a line break, and the literals written right after it (`"a" "b"`, `'a' . 'b'`)."""
    masked, end = result
    _, quote, closed = _quoting(value)
    if not closed and quote in ('"', "'", "`") and text[end : end + 1] == "\n":
        close = text.find(quote, end, end + 300)
        if close >= 0 and "\n\n" not in text[end:close]:
            masked, end = masked + quote, close + 1
    if masked.endswith(('"', "'")):
        while True:
            more = _ADJACENT.match(text, end)
            if not more or more.end() == end:
                break
            end = more.end()
    return masked, end


def _assignment_value(
    match: re.Match[str], strength: str, value: str, end: int, glued: bool
) -> tuple[str, int] | None:
    name, quote, _, sign, _ = match.groups()
    text = match.string
    head = text[match.start() : match.start(5)]
    quoted = _is_quoted(value)
    bare = _unquoted(value)
    if _placeholder(bare) and not _literal_reference(value, quote, sign):
        return None
    if glued:
        # Closed again, so the mask does not open a quote that runs on.
        opening, closing, _ = _quoting(value)
        masked = head + opening + _HOLD + closing
    else:
        masked = head + _masked(value)
    line_head = _starts_line(text, match.start())
    if sign == "=>":
        # Also JavaScript's arrow (`pass => pass.length`).
        return (masked, end) if strength == "strong" and (quoted or _tokenish(bare)) else None
    if not quoted:
        if _CALL_VALUE.fullmatch(value):
            if strength != "strong":
                return None
            return (masked, _line_end(text, end) if line_head and sign == "=" else end)
        upper_line_head = line_head and name.isupper()
        # A condition's colon is not part of the value (`if password == confirm_password:`).
        code = bare[:-1] if sign in ("==", "!=", "===", "!==") and bare.endswith(":") else bare
        if not upper_line_head and _code_value(name, code):
            return None
        if (
            bare.isdigit()
            and len(bare) < 6
            and (strength not in ("strong", "pin") or name.lower() == "pass")
        ):
            # A count (`tests pass: 4025`), never a strong name's PIN.
            return None
        if len(value) >= _VALUE_MAX:
            return masked, end
    if strength != "strong":
        return (masked, end) if _value_masked(strength, bare) else None
    if quoted:
        return masked, end
    if sign == ":" and not quote and bare.lower() in _TYPE_WORDS:
        return None
    if line_head and sign in ("=", ":"):
        # A strong name that starts its line: the value is the rest of it (`PASSWORD=my
        # pass phrase`, `password: correct horse battery staple`).
        return masked, _line_end(text, end)
    if sign != ":" or quote:
        return masked, end
    # Unquoted `name: value` is also prose and code ("the token: it expired",
    # `{token: result}`): a value that does not look generated counts alone on its line, or
    # as a word followed by a blank that reads as no prose (`user: jane password: … host:`).
    alone = _END_OF_LINE.match(text, end) is not None
    if _generated(bare) or (alone and len(bare) >= 3):
        return masked, end
    after = text[end : end + 1]
    if len(bare) >= 3 and after in ("", " ", "\t", "\r", "\n", "(") and bare.lower() not in _PROSE:
        return masked, end
    return None


def _assignments(text: str) -> str:
    """Masks the values of secret assignments. What follows a name whose value stays is
    searched again, since it can hold an assignment of its own (`env: DB_PASSWORD=…`,
    PowerShell's `$env:API_TOKEN = …`)."""
    parts = []
    pos = 0
    while True:
        found = _ASSIGN.search(text, pos)
        if not found:
            break
        result = _assignment(found)
        if result is None:
            parts.append(text[pos : found.end(1)])
            pos = found.end(1)
            continue
        masked, end = result
        parts.append(text[pos : found.start()])
        parts.append(masked)
        pos = end
    parts.append(text[pos:])
    return "".join(parts)


def _labels(text: str, generated: bool = False) -> str:
    """Masks the values of labels of a few words (`Clé API : …`); with ``generated``, only
    a value no person wrote under a strong label (the write check). A label whose value stays
    is searched again from its second word."""
    parts = []
    pos = 0
    while True:
        found = _LABEL.search(text, pos)
        if not found:
            break
        masked = _label_value(found, generated)
        if masked is None:
            parts.append(text[pos : found.end(1)])
            pos = found.end(1)
            continue
        parts.append(text[pos : found.start(4)])
        parts.append(masked)
        pos = found.end(4)
    parts.append(text[pos:])
    return "".join(parts)


def _label_value(match: re.Match[str], generated: bool) -> str | None:
    head, rest, _, value = match.groups()
    if not rest.strip(" \t*_`") or value in _MASKS:
        return None
    strength = _label_strength(head + rest, generated)
    bare = _unquoted(value)
    if strength is None or _placeholder(bare):
        return None
    if generated:
        wanted = strength == "strong" and _key_like(bare)
    else:
        wanted = _value_masked(strength if strength in ("setting", "pin") else "weak", bare)
    return _masked(value) if wanted else None


def _label_strength(label: str, strict: bool = False) -> str | None:
    """How much a label of a few words says secret: read whole as a name, else as its words
    up to its hint word: its first word, or its second after an owner (`API key for prod`
    reads `API key`). ``strict`` (the write check): strong only when the words after the name
    qualify it or name its owner (`Token GitHub`, `password (prod)`, `API key for Brevo`),
    not what it is about (`Password manager`, `Token limit (Fable)`)."""
    label_words = _LABEL_SPLIT.split(_label_name(label).strip())
    if len(label_words) == 2 and _secret_name(" ".join(label_words)) == "pin":
        # `alarm code`, `door code`.
        return "pin"
    first = label_words[0].lower()
    if not _HINT_IN_NAME.search(first) and (
        first not in _KEY_OWNERS or len(label_words) < 2 or not _HINT_IN_NAME.search(label_words[1])
    ):
        return None
    raw = _SEGMENT.findall(_label_name(label))
    words = [word.lower() for word in raw]
    hint = next((i for i, word in enumerate(words) if _HINT_IN_NAME.search(word)), None)
    if hint is None:
        return None
    end = hint + 1
    # French names the owner after the noun: `clé API`, `clé d'API`.
    while end < len(words) and words[hint] in ("clé", "cle", "jeton"):
        if words[end] in _LABEL_LINKS and end + 1 < len(words) and words[end + 1] in _KEY_OWNERS:
            end += 2
        elif words[end] in _KEY_OWNERS:
            end += 1
        else:
            break
    name = _secret_name(" ".join(words[:end]))
    if not strict:
        return _secret_name(" ".join(words)) or name
    if name != "strong":
        return name
    for index in range(end, len(words)):
        word, written = words[index], raw[index]
        if word in _NOT_OWNERS or word in _NOT_SECRET_ENDS:
            return None
        plain = word in _LABEL_LINKS or word in _QUALIFIERS or word in _KEY_OWNERS
        if not (plain or word.isdigit() or _VERSION_WORD.fullmatch(word) or written[0].isupper()):
            return None
    return name


def _key_like(bare: str) -> bool:
    """A value no person wrote: random-looking, and not plain words joined by dashes."""
    if not _random_looking(bare):
        return False
    parts = _WORD_SPLIT.split(bare)
    return len(parts) < 3 or not all(_WORD_PART.fullmatch(part) for part in parts)


def _next_line(match: re.Match[str], generated: bool = False) -> str:
    prefix, name, tick, value, more = match.groups()
    if value in _MASKS or not _HINT_IN_NAME.search(name):
        return match.group(0)
    head = prefix[: match.start(2) - match.start(1)]
    tail = prefix[match.end(2) - match.start(1) :]
    colon = ":" in tail
    if not colon and "#" not in head and not tail.startswith(("**", "__")):
        return match.group(0)
    strength, loose = _line_label_strength(name, generated)
    if strength is None or _placeholder(value) or value.lower().rstrip(".") in _PROSE:
        return match.group(0)
    if generated:
        wanted = strength == "strong" and _key_like(value)
    elif loose or not colon:
        # Words before the hint, or a heading: only a value no person wrote.
        wanted = _value_masked("weak" if strength == "strong" else strength, value)
    elif strength == "strong":
        wanted = not (value.isdigit() and len(value) < 4)
    else:
        wanted = _value_masked(strength, value)
    if not wanted:
        return match.group(0)
    if more and _tokenish(value):
        more = "".join("\n" + _HOLD for _ in range(more.count("\n")))
    return prefix + tick + _HOLD + tick + more


def _line_label_strength(name: str, generated: bool) -> tuple[str | None, bool]:
    """A label's strength, and whether words come before its hint (`The admin password`)."""
    strength = _label_strength(name, generated)
    if strength is not None:
        return strength, False
    words = name.split()
    for index in range(1, min(4, len(words))):
        strength = _label_strength(" ".join(words[index:]), generated)
        if strength is not None:
            return strength, True
    return None, False


def _ado_pat(match: re.Match[str]) -> str:
    value = match.group(0)
    has_digit = any(ch in "234567" for ch in value)
    if has_digit and any(ch in "ghijklmnopqrstuvwxyz" for ch in value):
        return _HOLD
    return value


def _aws_pair(match: re.Match[str]) -> str:
    return _HOLD + match.group(1) + _HOLD


def _url_user_of(prefix: str) -> str:
    """The user part of a URL's credentials prefix (`https://jane:` gives `jane`)."""
    user = re.sub(r"(?i)(?::|%3A)\Z", "", prefix)
    return re.split(r"(?i)/|%2F", user)[-1]


def _url_credentials(match: re.Match[str]) -> str:
    prefix, password, at = match.groups()
    if _URL_PORT.match(password):
        return match.group(0)
    if _placeholder(password) or password.lower() in _DUMMY_PASSWORDS:
        return _url_token_user(match)
    return f"{prefix}{_HOLD}{at}"


def _url_token_user(match: re.Match[str]) -> str:
    """A token given as a URL's user, its password empty or a fixed word
    (`https://<token>:x-oauth-basic@github.com`): the user is masked."""
    prefix, password, at = match.groups()
    user = _url_user_of(prefix)
    if not _tokenish(user) or _placeholder(user):
        return match.group(0)
    colon = 3 if prefix[-3:].lower() == "%3a" else 1
    start = len(prefix) - len(user) - colon
    return f"{prefix[:start]}{_HOLD}{prefix[len(prefix) - colon :]}{password}{at}"


def _url_user(match: re.Match[str]) -> str:
    scheme, user, at = match.groups()
    if not _tokenish(user) or _placeholder(user):
        return match.group(0)
    return f"{scheme}{_HOLD}{at}"


def _bare_credentials(match: re.Match[str]) -> str:
    user, colon, password, at = match.groups()
    if user.isdigit() or _placeholder(password):
        return match.group(0)
    if user.lower() in _NOT_USERS and not (
        _random_looking(password) and len(password) >= 12 and "." not in password
    ):
        # A label then an address (`email:jane@host.io`), unless no person wrote it.
        return match.group(0)
    if match.string[match.end() : match.end() + 7].lower() in ("sha256:", "sha512:"):
        return match.group(0)
    return user + colon + _HOLD + at


def _oracle(match: re.Match[str]) -> str:
    if match.group(1) is not None:
        prefix, password = match.group(1), match.group(2)
    else:
        prefix, password = match.group(3), match.group(4)
    if _placeholder(password):
        return match.group(0)
    return prefix + _HOLD


def _url_query(match: re.Match[str]) -> str:
    prefix, value = match.groups()
    lead = _QUERY_LEAD_AT.match(prefix)
    name = prefix[lead.end() if lead else 1 : -1].lower()
    loose = name in _LOOSE_QUERY_NAMES
    if _placeholder(value) or (loose and not _tokenish(value)):
        return match.group(0)
    return prefix + _HOLD


def _ntfy(match: re.Match[str]) -> str:
    if match.group(2).lower() in _NTFY_PAGES:
        return match.group(0)
    return match.group(1) + _HOLD


def _cookie(match: re.Match[str]) -> str:
    name, separator, value = match.groups()
    if "=" not in value or _placeholder(value):
        return match.group(0)
    return f"{name}{separator}{_HOLD}"


def _curl_cookie(match: re.Match[str]) -> str:
    prefix, value = match.groups()
    bare = _unquoted(value)
    if "=" not in bare or _placeholder(bare):
        return match.group(0)
    words = _segment_words(match.string, match.start())
    if not words or words[0] not in _COOKIE_COMMANDS:
        return match.group(0)
    return prefix + _masked(value)


def _storage_set(match: re.Match[str]) -> str:
    prefix, _, name, value = match.group(1), match.group(2), match.group(3), match.group(4)
    bare = _unquoted(value)
    if _placeholder(bare):
        return match.group(0)
    if not (name.lower() in _STORAGE_NAMES or _named_value_masked(name, value) or _tokenish(bare)):
        return match.group(0)
    return prefix + _masked(value)


def _auth_header(match: re.Match[str]) -> str:
    """Everything after the scheme, to the quote that closes the header or the end of the
    line."""
    name, separator, scheme, space, rest = match.groups()
    text = match.string
    before = text[match.start() - 1] if match.start() else ""
    if separator[-1:] in _QUOTE_CHARS:
        closing = separator[-1]
    else:
        closing = before if before and before in _QUOTE_CHARS else ""
    cut = rest.find(closing) if closing else -1
    value, tail = (rest, "") if cut < 0 else (rest[:cut], rest[cut:])
    kept = value.rstrip(" \t\\")
    tail = value[len(kept) :] + tail
    if (_placeholder(kept) or kept.lower() in _AUTH_SCHEMES) and closing:
        # `"Basic " + "…"`: the credentials come after the closing quote.
        later = _later_literal(tail, tail.find(closing) + 1)
        if later is not None:
            return f"{name}{separator}{scheme + space if scheme else ''}{_HOLD}{tail[later:]}"
    if _placeholder(kept) or kept.lower() in _AUTH_SCHEMES:
        return match.group(0)
    return f"{name}{separator}{scheme + space if scheme else ''}{_HOLD}{tail}"


def _header(match: re.Match[str]) -> str:
    name, separator, scheme, value = match.groups()
    if _placeholder(value):
        return match.group(0)
    return f"{name}{separator}{scheme + ' ' if scheme else ''}{_HOLD}"


def _header_directive(match: re.Match[str]) -> str:
    prefix, name, value = match.groups()
    secret = name.lower() in ("authorization", "proxy-authorization", "cookie")
    if not secret and not _named_value_masked(name, value):
        return match.group(0)
    if _placeholder(_unquoted(value)):
        return match.group(0)
    return prefix + _masked(value)


def _named_value_masked(name: str, value: str) -> bool:
    strength = _secret_name(name)
    bare = _unquoted(value)
    if strength is None or _placeholder(bare):
        return False
    return _value_masked(strength, bare)


def _xml_element(match: re.Match[str]) -> str:
    name, content = match.groups()
    if not _named_value_masked(name.rpartition(":")[2], content):
        return match.group(0)
    start, end = match.span(2)
    return match.string[match.start() : start] + _HOLD + match.string[end : match.end()]


def _markup_label(match: re.Match[str]) -> str:
    prefix, _, name, value = match.groups()
    cut = value.find("]]>", 1)
    kept = (value[:cut] if cut >= 0 else value).rstrip(" \t")
    if not _named_value_masked(_label_name(name), kept.strip()):
        return match.group(0)
    return prefix + _HOLD + value[len(kept) :]


def _label_name(name: str) -> str:
    """A label as a name: `Secret key (prod)` reads `Secret key prod`."""
    return " ".join(name.translate(_LABEL_MARKS).split())


def _name_value(match: re.Match[str]) -> str:
    name, value = match.groups()
    if not _named_value_masked(name, value):
        return match.group(0)
    start = match.start(2) - match.start()
    return match.group(0)[:start] + _masked(value)


def _bearer(match: re.Match[str]) -> str:
    scheme, space, value = match.groups()
    opaque = any(ch.isdigit() for ch in value) or len(value) >= 24
    if not opaque or _placeholder(value):
        return match.group(0)
    return f"{scheme}{space}{_HOLD}"


def _kept_or_masked(match: re.Match[str]) -> str:
    """A value after an explicit flag or a password label: anything but a placeholder."""
    prefix, value = match.groups()
    if _placeholder(_unquoted(value)):
        return match.group(0)
    return prefix + _masked(value)


def _sql_password(match: re.Match[str]) -> str:
    """`PASSWORD '…'`, but not the quote that closes a quoted name (`'password': b'…'`):
    that one is the assignment's."""
    prefix, value = match.groups()
    start = match.start()
    before = match.string[start - 1] if start else ""
    if before in ("'", '"') and value.startswith(before) and prefix.isalpha():
        return match.group(0)
    return _kept_or_masked(match)


def _base64_input(match: re.Match[str]) -> str:
    """What base64 encodes: masked when it is `user:password` or a token."""
    bare = _unquoted(match.group(2))
    if ":" not in bare and not _tokenish(bare):
        return match.group(0)
    return _kept_or_masked(match)


def _encoded_pair(match: re.Match[str]) -> str:
    prefix, _, value = match.groups()
    return match.group(0) if _placeholder(value) else prefix + _HOLD


def _kept_prefix(match: re.Match[str]) -> str:
    return match.group(1) + _HOLD


def _flag(match: re.Match[str]) -> str:
    """A flag named like a secret (`--db-password`, `-storepass`, `-Password`): its value,
    given with `=`, a space or as the next item; a flag that only turns something on
    (`--password-stdin`) keeps the next word, and so does the next option."""
    prefix, name, separator, value = match.groups()
    lower = name.lower()
    if lower.startswith(_FLAG_NOT_VALUES) or lower.endswith(_FLAG_NOT_VALUE_ENDS):
        return match.group(0)
    if not prefix.startswith("--") and not _SHORT_FLAG_NAME.fullmatch(name):
        # A one-letter option glued to its value (`mysql -pS3cretPass`) is no name.
        return match.group(0)
    strength = "strong" if _FLAG_SECRETS.match(name) else _secret_name(name)
    bare = _unquoted(value)
    if strength is None or _placeholder(bare):
        return match.group(0)
    if separator != "=" and _FLAG_LIKE.fullmatch(bare):
        return match.group(0)
    if strength != "strong" and (not _value_masked(strength, bare) or _FILE_LIKE.match(bare)):
        return match.group(0)
    return prefix + _masked(value)


def _flags(text: str, generated: bool = False) -> str:
    """Every secret flag's value; with ``generated``, only a value no person wrote under a
    strong name (the write check). A flag whose value stays gives it back to the scan: it
    may be the next option (`--wait --password …`)."""
    parts = []
    pos = 0
    while True:
        found = _FLAG.search(text, pos)
        if not found:
            break
        masked = _flag(found)
        if generated and masked != found.group(0):
            name, value = found.group(2), _unquoted(found.group(4))
            strong = _FLAG_SECRETS.match(name) or _secret_name(name) == "strong"
            if not strong or not _random_looking(value):
                masked = found.group(0)
        if masked == found.group(0):
            parts.append(text[pos : found.start(4)])
            pos = found.start(4)
            continue
        parts.append(text[pos : found.start()])
        parts.append(masked)
        pos = found.end()
    parts.append(text[pos:])
    return "".join(parts)


def _user_token(match: re.Match[str]) -> str:
    """`curl -u <token>:` (an empty or fixed password): the token."""
    prefix, user = match.groups()
    if not _tokenish(user) or _placeholder(user):
        return match.group(0)
    words = _segment_words(match.string, match.start())
    if words[:1] and words[0] in _USER_FLAG_ELSEWHERE:
        return match.group(0)
    return prefix + _HOLD


def _segment_words(text: str, end: int) -> list[str]:
    """The words of the shell segment that runs up to ``end`` (``sudo`` and leading
    ``NAME=value`` skipped), its command lower-cased and without its folder."""
    start = max(0, end - 500)
    breaks = list(_COMMAND_BREAK.finditer(text, start, end))
    if breaks:
        start = breaks[-1].end()
    words = text[start:end].split()
    while words and (
        words[0] in _SEGMENT_PREFIXES or "=" in words[0] or _SEGMENT_MARK.fullmatch(words[0])
    ):
        words.pop(0)
    if not words:
        return []
    return [words[0].rsplit("/", 1)[-1].lower(), *words[1:]]


def _container_flag(words: list[str]) -> bool:
    """Whether a flag after these words of a container command (its own, without the
    command) is the container tool's: no image, container or service name came yet."""
    skip = False
    for word in words:
        if skip:
            skip = False
        elif word.startswith("-"):
            skip = word in _CONTAINER_VALUED
        elif word not in _CONTAINER_STEPS:
            return False
    return True


def _user_flag(match: re.Match[str]) -> str:
    prefix, separator, _, opened_user, user, value = match.groups()
    user = _unquoted(opened_user or user or "")
    bare = _unquoted(value)
    if _placeholder(bare) or (user.isdigit() and bare.isdigit()):
        return match.group(0)
    words = _segment_words(match.string, match.start())
    names = [word.rsplit("/", 1)[-1].lower() for word in words]
    # The command is the segment's first word, or the last word before the flag that is no
    # option: a line of prose or a log stamp may come before it (`- 10:02 · Mac: id -u a:b`).
    nearest = next((name for name in reversed(names) if not name.startswith("-")), "")
    if (names[:1] and names[0] in _USER_FLAG_ELSEWHERE) or nearest in _USER_FLAG_ELSEWHERE:
        return match.group(0)
    for index, name in enumerate(names):
        if name in _CONTAINER_COMMANDS and _container_flag(words[index + 1 :]):
            return match.group(0)
    if not separator and "curl" not in names:
        return match.group(0)
    return prefix + (_masked(value) if match.group(3) is None else _HOLD)


def _command_passwords(text: str, lower: str) -> str:
    """Each command's password option, looked for in the whole command after its name."""
    entries = [entry for entry in _COMMAND_PASSWORDS if any(hint in lower for hint in entry[2])]
    if not entries:
        return text
    return _COMMAND_SEGMENT.sub(lambda found: _command_segment(found.group(), entries), text)


def _command_segment(part: str, entries: list) -> str:
    for command, option, _ in entries:
        head = command.search(part)
        if head is None:
            continue
        rest = part[head.end() :]
        ports = head.group().lower() == "sshpass" and _SSHPASS_ELSEWHERE.search(rest)
        part = part[: head.end()] + option.sub(_p_flag_or_port if ports else _p_flag, rest)
    return part


def _p_flag(match: re.Match[str]) -> str:
    prefix, *middle, value = match.groups()
    if _placeholder(_unquoted(value)) or value.startswith("-"):
        return match.group(0)
    return prefix + "".join(middle) + _masked(value)


def _p_flag_or_port(match: re.Match[str]) -> str:
    """`-p` after `sshpass -e` or `-f`: ssh's port when it is a number."""
    if match.groups()[-1].isdigit():
        return match.group(0)
    return _p_flag(match)


def _htpasswd(match: re.Match[str]) -> str:
    """`htpasswd -b [file] user password`: the password is the last argument it reads."""
    words = _WORD_OR_GAP.findall(match.group())
    flags = "".join(word[1:] for word in words[1:] if word.startswith("-"))
    if "b" not in flags:
        return match.group()
    places = [
        index
        for index, word in enumerate(words)
        if index and not word.isspace() and not word.startswith("-")
    ]
    wanted = 2 if "n" in flags else 3
    if len(places) < wanted or _placeholder(_unquoted(words[places[wanted - 1]])):
        return match.group()
    words[places[wanted - 1]] = _masked(words[places[wanted - 1]])
    return "".join(words)


def _expect_send(match: re.Match[str]) -> str:
    prefix, value, closing = match.groups()
    if _placeholder(value):
        return match.group(0)
    return prefix + _HOLD + closing


def _setenv(match: re.Match[str]) -> str:
    prefix, name, value = match.groups()
    strength = _secret_name(name)
    bare = _unquoted(value)
    if strength is None or _placeholder(bare) or not _value_masked(strength, bare):
        return match.group(0)
    return prefix + _masked(value)


def _doppler(match: re.Match[str]) -> str:
    """``doppler secrets set NAME=value`` and ``set NAME value``: names and flags stay,
    the first bare word is the name and the ones after it are values."""
    tail, rest = match.group(2), ""
    before = match.string[match.start() - 1] if match.start() else ""
    if before and before in _QUOTE_CHARS and before in tail:
        cut = tail.index(before)
        tail, rest = tail[:cut], tail[cut:]
    words = []
    keep_next = False
    named = False
    for word in tail.split(" "):
        name, sign, value = word.partition("=")
        bare = _unquoted(word)
        if keep_next or _placeholder(bare):
            words.append(word)
        elif word.startswith("-"):
            plain = name in _DOPPLER_PLAIN_FLAGS
            masked = sign and not _placeholder(_unquoted(value))
            words.append(f"{name}={_HOLD}" if masked and not plain else word)
            keep_next = plain and not sign
            continue
        elif sign and _ENV_NAME.fullmatch(name):
            words.append(word if _placeholder(_unquoted(value)) else f"{name}={_HOLD}")
        elif not named and _ENV_NAME.fullmatch(word):
            words.append(word)
            named = True
        else:
            words.append(_HOLD)
        keep_next = False
    return match.group(1) + " ".join(words) + rest


def _secrets_set(match: re.Match[str]) -> str:
    """``fly secrets set A=… B=…``: every value, whatever its name; flags stay."""
    words = []
    for word in match.group(2).split(" "):
        name, sign, value = word.partition("=")
        plain = name.lstrip("-")
        if sign and _ENV_NAME.fullmatch(plain) and not _placeholder(_unquoted(value)):
            words.append(f"{name}={_HOLD}")
        else:
            words.append(word)
    return match.group(1) + " ".join(words)


def _spaced_setting(match: re.Match[str]) -> str:
    prefix, name, line = match.groups()
    value = line.rstrip(" \t")
    masked = prefix + _masked(value) + line[len(value) :]
    bare = _unquoted(value)
    lower = name.lower()
    if _placeholder(bare):
        return match.group(0)
    if lower in ("requirepass", "masterauth"):
        return masked
    if "." in name:
        if _secret_name(name.rpartition(".")[2]) != "strong":
            return match.group(0)
        return masked
    if _is_quoted(value) or (" " not in bare and _generated(bare)):
        return masked
    return match.group(0)


def _cells(text: str, generated: bool = False) -> str:
    """A table's cell named like a secret: the next cell, when it holds one run, or its
    first word when that looks generated (`Zx9… (prod)`); a cell with a stray backtick,
    whole. With ``generated``, only a value no person wrote under a strong name (the write
    check)."""
    parts = []
    pos = 0
    while True:
        found = _CELL.search(text, pos)
        if not found:
            break
        span = _cell_value(text, found.end(4))
        value = text[span[0] : span[1]].strip() if span else ""
        name = _label_name(found.group(3))
        if value and " " in value and not span[2]:
            first = value.split()[0]
            if _tokenish(first) and not _placeholder(first):
                span = (span[0], span[0] + len(first), False)
                value = first
        if generated:
            masked = (
                value
                and " " not in value
                and _label_strength(name, True) == "strong"
                and _key_like(value)
            )
        else:
            masked = (
                value
                and (span[2] or " " not in value)
                and value.lower() not in _HEADER_WORDS
                and _named_value_masked(name, value)
            )
        if not masked:
            parts.append(text[pos : found.start(4)])
            pos = found.start(4)
            continue
        parts.append(text[pos : span[0]])
        parts.append(_HOLD)
        pos = span[1]
    parts.append(text[pos:])
    return "".join(parts)


def _cell_value(text: str, start: int) -> tuple[int, int, bool] | None:
    """Where the value of the cell from ``start`` is (inside its backticks, if any), and
    whether it was in backticks or is read whole; a cell that holds a stray backtick is read
    whole, as one value (it fails closed)."""
    border = _CELL_END.search(text, start)
    end = border.start() if border else len(text)
    if border and border.group() == "\n" and text[end - 1 : end] == "\r":
        end -= 1
    cell = text[start:end]
    inner = cell.strip(" \t")
    first = start + len(cell) - len(cell.lstrip(" \t"))
    if "`" not in inner:
        return first, first + len(inner), False
    ticks = len(inner) - len(inner.lstrip("`"))
    closing = len(inner) - len(inner.rstrip("`"))
    if ticks == closing and ticks < len(inner) and "`" not in inner[ticks:-ticks]:
        return first + ticks, first + len(inner) - ticks, True
    return first, first + len(inner), True


def _column(match: re.Match[str]) -> str:
    prefix, _, name, separator, tick, value = match.groups()
    if "," in separator and re.fullmatch(r"[a-z_][a-z0-9_]*", value):
        # A CSV header (`db_password,db_user`).
        return match.group(0)
    if value.lower() in _HEADER_WORDS or not _named_value_masked(name, value):
        return match.group(0)
    return prefix + tick + _HOLD + tick


def _arrow(match: re.Match[str]) -> str:
    name, separator, tick, value = match.groups()
    bare = value.rstrip(".")
    if _secret_name(name) != "strong" or bare.lower() in _PROSE or _placeholder(bare):
        return match.group(0)
    if separator.strip() == "-" and not _tokenish(bare):
        # `token - based`: prose, unless no person wrote it.
        return match.group(0)
    return name + separator + tick + _HOLD + tick


def _otp_groups(match: re.Match[str]) -> str:
    prefix, value = match.groups()
    bare = value.replace(" ", "").replace("\t", "")
    if len(bare) < 16 and not any(ch in "234567" for ch in bare):
        return match.group(0)
    return prefix + _HOLD


def _app_shape(match: re.Match[str]) -> str:
    text = match.string
    floor = max(0, match.start() - 200)
    line = text[text.rfind("\n", floor, match.start()) + 1 or floor : match.start()]
    groups = match.group().split("-")
    if _APP_SHAPE_HINT.search(line) or any(not set(part) & set("aeiouy") for part in groups):
        return _HOLD
    return match.group()


def _misc_labels(text: str, lower: str) -> str:
    """Values a rule of their own reads: a seed phrase, an OTP secret in groups, a value in
    brackets after a strong name, a Wi-Fi key, an app-specific password."""
    if "phrase" in lower or "mnemonic" in lower:
        text = _SEED_WORDS.sub(_kept_or_masked, text)
    if "otp" in lower or "2fa" in lower or "mfa" in lower or "authenticator" in lower:
        text = _OTP_GROUPS.sub(_otp_groups, text)
    if "(" in text:
        text = _PAREN_VALUE.sub(_paren_value, text)
    if "wi" in lower and "fi" in lower:
        text = _WIFI.sub(_kept_or_masked, text)
        if "WIFI:" in text:
            text = _WIFI_QR.sub(_kept_or_masked, text)
    if "-" in text:
        text = _APP_SHAPE.sub(_app_shape, text)
    return text


def _paren_value(match: re.Match[str]) -> str:
    prefix, value = match.groups()
    if _placeholder(value) or not _tokenish(value):
        return match.group(0)
    return prefix + _HOLD


def _blocks(text: str) -> str:
    """What the lines below a YAML key or a TOML table named like a secret hold, and below a
    Kubernetes Secret's `data:` and `stringData:`."""
    parts = []
    pos = 0
    k8s = "Secret" in text and _K8S_SECRET.search(text) is not None
    for head in _BLOCK_HEAD.finditer(text):
        if head.start() < pos:
            continue
        toml = head.group(5) is not None
        if toml and head.group(0).strip() in _MASKS:
            # A mask on its own line (`[secret]`), not a TOML table.
            continue
        name = head.group(5) if toml else head.group(3)
        name = name.replace('"', "").replace("'", "").strip().rpartition(".")[2]
        secret_data = k8s and not toml and name in ("data", "stringData")
        if _secret_name(name) != "strong" and not secret_data:
            continue
        indent = len((head.group(4) if toml else head.group(1)).expandtabs(4))
        line_start = head.end() + 1
        lines = []
        while line_start <= len(text) and len(lines) < _BLOCK_LINES_MAX:
            line_end = text.find("\n", line_start)
            line_end = len(text) if line_end < 0 else line_end
            line = text[line_start:line_end]
            if not line.strip():
                if toml:
                    break
            elif toml and line.lstrip().startswith("["):
                break
            elif not toml and len(line) - len(line.lstrip(" \t")) <= indent:
                break
            else:
                lines.append((line_start, line_end))
            if line_end >= len(text):
                break
            line_start = line_end + 1
        for start, end in lines:
            found = _BLOCK_LINE.fullmatch(text, start, end)
            if not found or found.group(2).startswith("#"):
                continue
            value = found.group(2)
            if _placeholder(_unquoted(value)):
                continue
            parts.append(text[pos : found.start(2)])
            parts.append(_masked(value) if _quoting(value)[2] else _HOLD)
            pos = found.end(2)
    parts.append(text[pos:])
    return "".join(parts)


def _terraform(text: str) -> str:
    """The default or value of a Terraform block named like a secret."""
    parts = []
    pos = 0
    for found in _TF_BLOCK.finditer(text):
        if found.start() < pos or _secret_name(found.group(1)) != "strong":
            continue
        brace = found.end()
        close = _bracket_end(text, brace)
        if close is None or close == _OPEN_PAST_BOUND:
            close = min(len(text), brace + _BRACKET_MAX)
        parts.append(text[pos:brace])
        parts.append(_TF_VALUE.sub(_kept_or_masked, text[brace:close]))
        pos = close
    parts.append(text[pos:])
    return "".join(parts)


def _calls(text: str, generated: bool = False) -> str:
    """A secret given to a call with its name: as the argument before it, as the setter's
    name, or as Swift's `forKey:` after it."""
    if ("(" in text or "[" in text) and "," in text:
        text = _PAIR_ARGS.sub(lambda found: _pair_arg(found, generated), text)
    if "(" in text and ("set" in text or "with" in text or "put" in text):
        text = _SETTER.sub(lambda found: _setter(found, generated), text)
    if "for" in text or "key:" in text.lower():
        text = _FOR_KEY.sub(lambda found: _for_key(found, generated), text)
    return text


def _call_value_masked(name: str, value: str, generated: bool) -> bool:
    if value in _MASKS or _placeholder(_unquoted(value)):
        return False
    if generated:
        return _secret_name(name) == "strong" and _random_looking(_unquoted(value))
    return _named_value_masked(name, value)


def _pair_arg(match: re.Match[str], generated: bool) -> str:
    prefix, _, name, value = match.groups()
    if not _call_value_masked(name, value, generated):
        return match.group(0)
    return prefix + _masked(value)


def _setter(match: re.Match[str], generated: bool) -> str:
    prefix, name, value = match.groups()
    if not _call_value_masked(name, value, generated):
        return match.group(0)
    return prefix + _masked(value)


def _for_key(match: re.Match[str], generated: bool) -> str:
    opening, value, rest, _, name = match.groups()
    if not _call_value_masked(name, value, generated):
        return match.group(0)
    return opening + _masked(value) + rest


def _heredocs(text: str) -> str:
    """The lines of a here-document assigned to a strong name, up to its closing word."""
    parts = []
    pos = 0
    for found in _HEREDOC.finditer(text):
        if found.start() < pos:
            continue
        floor = max(0, found.start() - 200)
        line_start = text.rfind("\n", floor, found.start()) + 1 or floor
        names = _HEREDOC_NAME.findall(text, line_start, found.start())
        if not any(_secret_name(name) == "strong" for name in names):
            continue
        body = text.find("\n", found.end())
        if body < 0:
            continue
        word = found.group(2)
        start = end = body + 1
        for _ in range(_HEREDOC_LINES_MAX):
            line_end = text.find("\n", end)
            line_end = len(text) if line_end < 0 else line_end
            if text[end:line_end].strip(" \t\r;),") == word:
                break
            end = line_end + 1
            if end > len(text):
                break
        end = min(end, len(text))
        if end <= start or all(_placeholder(line) for line in text[start:end].split("\n")):
            continue
        parts.append(text[pos:start])
        parts.append(_HOLD + ("\n" if text[end - 1 : end] == "\n" else ""))
        pos = end
    parts.append(text[pos:])
    return "".join(parts)


def _header_columns(text: str, generated: bool = False) -> str:
    """A table's or a CSV's column whose header names a secret: its cells in the rows below,
    up to a blank line or a row of another shape."""
    lines = text.split("\n")
    columns: tuple | None = None
    for index, line in enumerate(lines):
        if columns is not None:
            if not line.strip():
                columns = None
                continue
            if _TABLE_RULE.fullmatch(line):
                continue
            masked = _row_masked(line, columns, generated)
            if masked is not None:
                lines[index] = masked
                continue
            columns = None
        columns = _secret_columns(line)
    return "\n".join(lines)


def _row_cells(line: str, separator: str) -> list[str]:
    if separator == "|":
        return _CELL_SPLIT.split(line)
    cells = []
    for cell in line.split(separator):
        cells.extend((cell, separator))
    return cells[:-1]


def _secret_columns(line: str) -> tuple | None:
    """The separator, the number of cells and which of them name a secret, for a header row."""
    for separator in ("|", "\t", ","):
        if separator not in line and not (separator == "|" and ("│" in line or "┃" in line)):
            continue
        cells = _row_cells(line, separator)[::2]
        names = [cell.strip(" \t\r`*_") for cell in cells]
        if sum(1 for name in names if name) < 2 or any(len(name) > 40 for name in names):
            continue
        if separator != "|" and not all(not name or _FIELD_NAME.fullmatch(name) for name in names):
            # A sentence with commas is no CSV header.
            continue
        secret = {
            place
            for place, name in enumerate(names)
            if name and _HINT_IN_NAME.search(name) and _secret_name(_label_name(name)) == "strong"
        }
        if secret:
            return separator, len(cells), secret
    return None


def _row_masked(line: str, columns: tuple, generated: bool) -> str | None:
    """The row with its secret cells masked, or None when it is no row of this table."""
    separator, count, secret = columns
    cells = _row_cells(line, separator)
    if len(cells[::2]) != count:
        return None
    for place in secret:
        cell = cells[place * 2]
        value = cell.strip(" \t\r")
        bare = _unquoted(value.strip("`"))
        if not value or value in _MASKS or _placeholder(bare) or bare.lower() in _NO_VALUES:
            continue
        if generated and not _key_like(bare):
            continue
        lead = cell[: len(cell) - len(cell.lstrip(" \t"))]
        trail = cell[len(cell.rstrip(" \t\r")) :]
        cells[place * 2] = lead + _HOLD + trail
    return "".join(cells)


def _html_columns(text: str, generated: bool = False) -> str:
    """An HTML table's column whose `<th>` names a secret: its `<td>` cells below."""
    parts = []
    pos = 0
    secret: set = set()
    column = 0
    for found in _HTML_CELL.finditer(text):
        if found.group(2) is None:
            if found.group().lower().startswith("</table"):
                secret = set()
            column = 0
            continue
        value = found.group(3).strip()
        if found.group(2).lower() == "h":
            if _secret_name(_label_name(value)) == "strong":
                secret.add(column)
            else:
                secret.discard(column)
        elif (
            column in secret
            and value not in _MASKS
            and not _placeholder(value)
            and (not generated or _key_like(value))
        ):
            parts.append(text[pos : found.start(3)])
            parts.append(_HOLD)
            pos = found.end(3)
        column += 1
    parts.append(text[pos:])
    return "".join(parts)


def _b64_pair(match: re.Match[str]) -> str:
    """A base64 run that decodes to printable `user:password`."""
    run = match.group()
    if len(run) % 4:
        return run
    try:
        decoded = binascii.a2b_base64(run)
    except (binascii.Error, ValueError):
        return run
    if len(decoded) < 6 or not all(0x21 <= byte <= 0x7E for byte in decoded):
        return run
    user, colon, password = decoded.partition(b":")
    if not colon or not _B64_USER.fullmatch(user) or len(password) < 3 or password[:2] == b"//":
        # No login, or a URL (`https://…`).
        return run
    return _HOLD


def _der_keys(text: str) -> str:
    """A private key's base64 DER with no header, with the lines of it that follow."""
    parts = []
    pos = 0
    for found in _DER_HEAD.finditer(text):
        if found.start() < pos or not _der_private(found.group()[:16]):
            continue
        parts.append(text[pos : found.start()])
        parts.append(_HOLD)
        pos = max(found.end(), _key_body_end(text, found.end()))
    parts.append(text[pos:])
    return "".join(parts)


def _der_private(head: str) -> bool:
    try:
        raw = binascii.a2b_base64(head)
    except (binascii.Error, ValueError):
        return False
    if len(raw) < 8 or raw[0] != 0x30:
        return False
    size = raw[1]
    start = 2 + (size & 0x7F if size & 0x80 else 0)
    version = raw[start : start + 3]
    return version in (b"\x02\x01\x00", b"\x02\x01\x03") or raw[start : start + 4] == (
        b"\x02\x01\x01\x04"
    )


def _key_body_end(text: str, pos: int) -> int:
    """The end of a key's body lines from ``pos``, however each line is written: in quotes
    joined by `+`, as a list's items, behind `- `, `| `, `/// ` or a line number, its break
    escaped. A line that holds nothing but such marks goes on; a blank one or prose ends it."""
    end = pos
    cursor = pos
    for count in range(_KEY_UNITS_MAX):
        if cursor >= len(text):
            break
        bound = min(len(text), cursor + 4_096)
        brk = _KEY_UNIT_BREAK.search(text, cursor, bound)
        unit_end = brk.start() if brk else bound
        unit = text[cursor:unit_end]
        lead = _KEY_UNIT_LEAD.match(unit).end()
        core = unit[lead:].rstrip(_KEY_UNIT_DECOR)
        if core:
            if not _KEY_CONTENT.fullmatch(core):
                break
            end = cursor + lead + len(core)
        elif count and not unit.strip():
            break
        if not brk:
            if unit_end == len(text):
                break
            cursor = unit_end
        else:
            cursor = brk.end()
    return end


# --- shared redaction: end ---


# The session's title (docs/sessions.md, "The session's title"): the server's rule in
# src/lineup_agent/session_titles.py, copied here by scripts/vendor_redaction.py, so every
# computer and the hub pick the same one.
# --- shared session title: begin (scripts/vendor_redaction.py copies this block) ---
# The names a transcript gives a session, in the order they win, and the first prompt last.
TITLE_SOURCES = ("custom", "ai", "agent", "prompt")
TITLE_LIMIT = 120
# A terminal's colour, cursor or bracketed-paste sequence, and a title it set (OSC).
_TITLE_ESCAPE = re.compile(
    r"\x1b\[[0-9;?]{0,32}[ -/]{0,4}[@-~]|\x1b\][^\x07\x1b]{0,500}(?:\x07|\x1b\\)?"
)
# Controls, zero-width and direction marks: never part of a name.
_TITLE_HIDDEN = re.compile(r"[\x00-\x1f\x7f-\x9f​-‏ -‮⁠-⁤﻿]")
# The marks of a garbled name: a replacement character (bytes that were not UTF-8), a key
# typed as caret notation (`^[[A`) or a paste marker left without its escape (`[200~`), and
# UTF-8 read as Windows-1252 or Latin-1 (`Ã©` for `é`, `Ã‰` for `É`, `â€™` for `’`).
_TITLE_GARBLED = re.compile(r"�|\^\[|\[20[01]~|[ÃÂ][^\x00-\x7f]|â€")
_TITLE_MASKS = re.compile(r"\[(?:secret|redacted)\]")
_TITLE_UUID = re.compile(r"[0-9a-fA-F]{8}(?:-?[0-9a-fA-F]{4}){3}-?[0-9a-fA-F]{12}")
_TITLE_HEX = re.compile(r"(?=[a-fA-F]*[0-9])[0-9a-fA-F]{7,64}")


def title_text(value: object) -> str:
    """A name as one line: terminal sequences and invisible characters dropped, whitespace
    folded, cut at TITLE_LIMIT characters."""
    if not isinstance(value, str):
        return ""
    text = _TITLE_ESCAPE.sub("", value[: TITLE_LIMIT * 8])
    text = " ".join(_TITLE_HIDDEN.sub(" ", text).split())
    return text if len(text) <= TITLE_LIMIT else text[: TITLE_LIMIT - 1].rstrip() + "…"


def readable_title(text: str) -> bool:
    """Whether a name (as ``title_text`` gives it) reads as one. Readable means all four:

    1. at least two letters, of any script, once the redaction's masks are taken out;
    2. letters and digits make at least half of its characters, spaces aside (`^[[A^[[B`
       and `#!/$%` are not names);
    3. no mark of a garbled name (``_TITLE_GARBLED``);
    4. not a bare identifier: a UUID, or a run of hex digits with a digit in it (a commit,
       a session id).
    """
    if not text or _TITLE_GARBLED.search(text):
        return False
    core = "".join(_TITLE_MASKS.sub("", text).split())
    if _TITLE_UUID.fullmatch(core) or _TITLE_HEX.fullmatch(core):
        return False
    letters = sum(1 for ch in core if ch.isalpha())
    words = sum(1 for ch in core if ch.isalnum())
    return letters >= 2 and words * 2 >= len(core)


def pick_title(
    custom: object, ai: object, agent: object, first_prompt: object
) -> tuple[str | None, str | None]:
    """The session's title and where it comes from (one of TITLE_SOURCES): the first
    readable of the user's rename, the AI title, the agent name and the first prompt; else
    the first that is not empty; else (None, None)."""
    candidates = [
        ("custom", title_text(custom)),
        ("ai", title_text(ai)),
        ("agent", title_text(agent)),
        ("prompt", title_text(first_prompt)),
    ]
    for source, text in candidates:
        if readable_title(text):
            return text, source
    for source, text in candidates:
        if text:
            return text, source
    return None, None


# --- shared session title: end ---


# Claude's plan in the session (docs/sessions.md, "Claude's plan"): the server's parser in
# src/lineup_agent/session_plan.py, copied here by scripts/vendor_redaction.py; the runner
# uses it too, for a run's live activity.
# --- shared session plan: begin (scripts/vendor_redaction.py copies this block) ---
PLAN_STATUSES = ("pending", "in_progress", "completed")
PLAN_SOURCES = ("todo", "tasks")
PLAN_TOOLS = ("TodoWrite", "TaskCreate", "TaskUpdate")
MAX_PLAN_STEPS = 50
PLAN_TEXT_LIMIT = 200
# The TaskCreate calls whose result may still give the task's number, at most this many.
_PLAN_CALLS = 200
_PLAN_CREATED = re.compile(r"Task #([A-Za-z0-9_-]{1,40}) created")
_PLAN_ID = re.compile(r"[A-Za-z0-9_-]{1,40}")


def new_plan() -> dict[str, Any]:
    """An empty plan: no source yet, no to-do list, no task."""
    return {"source": None, "todos": [], "tasks": [], "made": 0, "calls": {}}


def _plan_status(value: Any) -> str:
    return value if value in PLAN_STATUSES else "pending"


def _plan_words(value: Any, clean: Callable[[str, int], str]) -> str | None:
    if not isinstance(value, str) or not value.strip():
        return None
    return clean(value, PLAN_TEXT_LIMIT) or None


def plan_tool_use(
    plan: dict[str, Any],
    name: Any,
    tool_input: Any,
    tool_id: Any,
    clean: Callable[[str, int], str],
) -> bool:
    """Folds one tool call into the plan; whether it changed. ``clean`` folds a text to one
    line and redacts it (the caller's own ``clean_line``)."""
    if name not in PLAN_TOOLS or not isinstance(tool_input, dict):
        return False
    calls = plan.setdefault("calls", {})
    if isinstance(tool_id, str) and tool_id in calls:
        return False
    if name == "TodoWrite":
        todos = tool_input.get("todos")
        if not isinstance(todos, list):
            return False
        steps = []
        for todo in todos[:MAX_PLAN_STEPS]:
            text = _plan_words(todo.get("content"), clean) if isinstance(todo, dict) else None
            if text:
                active = _plan_words(todo.get("activeForm"), clean)
                status = _plan_status(todo.get("status"))
                steps.append({"text": text, "active": active, "status": status})
        plan["todos"] = steps
        plan["source"] = "todo"
        return True
    tasks = plan.setdefault("tasks", [])
    if name == "TaskCreate":
        text = _plan_words(tool_input.get("subject"), clean)
        if not text or len(tasks) >= MAX_PLAN_STEPS:
            return False
        plan["made"] = int(plan.get("made") or 0) + 1
        task_id = str(plan["made"])
        active = _plan_words(tool_input.get("activeForm"), clean)
        tasks.append({"id": task_id, "text": text, "active": active, "status": "pending"})
        if isinstance(tool_id, str) and tool_id:
            calls[tool_id] = task_id
            for old in list(calls)[:-_PLAN_CALLS]:
                del calls[old]
        plan["source"] = "tasks"
        return True
    task_id = tool_input.get("taskId")
    task_id = str(task_id) if isinstance(task_id, (str, int)) else ""
    task = next((t for t in tasks if t.get("id") == task_id), None)
    if task is None:
        return False
    status = tool_input.get("status")
    if status == "deleted":
        tasks.remove(task)
    else:
        if status in PLAN_STATUSES:
            task["status"] = status
        text = _plan_words(tool_input.get("subject"), clean)
        if text:
            task["text"] = text
        active = _plan_words(tool_input.get("activeForm"), clean)
        if active:
            task["active"] = active
    plan["source"] = "tasks"
    return True


def plan_tool_result(plan: dict[str, Any], tool_use_id: Any, text: Any, failed: bool) -> bool:
    """Folds a TaskCreate's result: the number Claude Code gave the task ("Task #4 created
    successfully: …"), or the task taken back when the call failed; whether it changed."""
    calls = plan.get("calls")
    if not isinstance(calls, dict) or not isinstance(tool_use_id, str):
        return False
    task_id = calls.pop(tool_use_id, None)
    tasks = plan.get("tasks")
    task = next((t for t in tasks or [] if t.get("id") == task_id), None)
    if task is None:
        return False
    if failed:
        tasks.remove(task)
        return True
    found = _PLAN_CREATED.search(text) if isinstance(text, str) else None
    if found is None or found.group(1) == task_id:
        return False
    task["id"] = found.group(1)
    if found.group(1).isdigit():
        plan["made"] = max(int(plan.get("made") or 0), int(found.group(1)))
    return True


def plan_view(plan: Any) -> dict[str, Any] | None:
    """What is sent of the plan: its source and steps (text, what Claude says while on it,
    status), at most MAX_PLAN_STEPS; None before any to-do list or task."""
    if not isinstance(plan, dict) or plan.get("source") not in PLAN_SOURCES:
        return None
    rows = plan.get("todos") if plan["source"] == "todo" else plan.get("tasks")
    steps = []
    for row in rows if isinstance(rows, list) else []:
        if isinstance(row, dict) and isinstance(row.get("text"), str):
            status = _plan_status(row.get("status"))
            step = {"text": row["text"], "active": row.get("active"), "status": status}
            if isinstance(row.get("id"), str) and _PLAN_ID.fullmatch(row["id"]):
                step["id"] = row["id"]
            steps.append(step)
    return {"source": plan["source"], "steps": steps[:MAX_PLAN_STEPS]}


# --- shared session plan: end ---


_SURROGATE = re.compile(r"[\ud800-\udfff]")


def safe_text(text: str) -> str:
    """The text with its lone surrogates (half an emoji cut by a writer) replaced, so it
    can be encoded."""
    return _SURROGATE.sub("�", text)


def clean(text: Any, limit: int = MAX_TEXT) -> str:
    """Redacted, then cut: redacting first never leaves half a secret at the cut. The text
    is first bounded well past the cut, so a huge paste costs no more than a long one, and
    the run that bound fell in is dropped (``bounded``)."""
    return cut(redact(safe_text(bounded(str(text or ""), limit + 16_384))), limit)


def cut(text: str, limit: int) -> str:
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def clean_line(text: Any, limit: int) -> str:
    """``clean`` on one line: redacted first, its whitespace folded after, as the server's
    ``clean_line`` does (a rule that reads lines needs its line breaks)."""
    return cut(" ".join(clean(text).split()), limit)


# --- Paths and settings ----------------------------------------------------------------


@dataclass
class Paths:
    claude: Path
    home: Path
    sync: Path
    # Codex CLI's own folder (CODEX_HOME); None reads no Codex session.
    codex: Path | None = None
    # Gemini CLI's folder (``~/.gemini``) and GitHub Copilot CLI's (COPILOT_HOME, else
    # ``~/.copilot``); None reads no session of theirs.
    gemini: Path | None = None
    copilot: Path | None = None
    # Cursor's folder (``~/.cursor``) and OpenCode's data (``~/.local/share/opencode``).
    cursor: Path | None = None
    opencode: Path | None = None

    @classmethod
    def default(cls, env: dict[str, str] | None = None, hook: bool = False) -> Paths:
        """A hook ignores SESSION_UPLOAD_HOME: whoever sets the hook's environment must not
        point it at another token and Hub."""
        env = dict(os.environ if env is None else env)
        claude = Path(env.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
        moved = None if hook else env.get("SESSION_UPLOAD_HOME")
        home = Path(moved or claude / "session-upload")
        sync = Path(env.get("CLAUDE_SYNC_DIR") or Path.home() / ".claude-sync")
        codex = Path(env.get("CODEX_HOME") or Path.home() / ".codex")
        data = Path(env.get("XDG_DATA_HOME") or Path.home() / ".local" / "share")
        return cls(
            claude=claude,
            home=home,
            sync=sync,
            codex=codex,
            gemini=Path(env.get("GEMINI_CLI_HOME") or Path.home()) / ".gemini",
            copilot=Path(env.get("COPILOT_HOME") or Path.home() / ".copilot"),
            cursor=Path.home() / ".cursor",
            opencode=data / "opencode",
        )

    @property
    def codex_sessions(self) -> Path | None:
        """Where Codex CLI writes its rollouts (``sessions/YYYY/MM/DD/rollout-*.jsonl``)."""
        return self.codex / "sessions" if self.codex is not None else None

    @property
    def codex_ids(self) -> Path:
        """The Codex thread behind each session the runner started from the app, by the id
        the hub gave it (the hub picks a session's id before Codex picks its own)."""
        return self.home / "codex-sessions.json"

    @property
    def projects(self) -> Path:
        return self.claude / "projects"

    @property
    def registry(self) -> Path:
        return self.claude / "sessions"

    @property
    def state(self) -> Path:
        return self.home / "state.json"

    @property
    def token(self) -> Path:
        return self.home / "token"

    @property
    def config(self) -> Path:
        return self.home / "config.json"

    @property
    def log(self) -> Path:
        return self.home / "upload.log"

    @property
    def lock(self) -> Path:
        return self.home / "lock"

    @property
    def running(self) -> Path:
        """The transcript a hook run is working on, removed when it is done with it."""
        return self.home / "running.json"

    @property
    def limits(self) -> Path:
        """The plan's windows as Claude Code last showed them (statusline.py, the runner)."""
        return self.home / "rate-limits.json"

    @property
    def codex_limits(self) -> Path:
        """The Codex plan's windows as its rollouts last showed them (read_codex_limits)."""
        return self.home / "codex-rate-limits.json"

    @property
    def live(self) -> Path:
        """The live state last sent per session, and the sends of the last minute."""
        return self.home / "live.json"

    # --- Several accounts per agent (runner 1.23) -----------------------------------------
    #
    # An agent's account is its own config home (CLAUDE_CONFIG_DIR, CODEX_HOME). The computer's
    # own home is the account ``default``; the others are declared on this computer only
    # (``session_remote.py accounts add``) in ``accounts.json`` beside the runner's files.
    # With none declared every method below answers for the one home, as before.

    @property
    def accounts_file(self) -> Path:
        return self.home / "accounts.json"

    def accounts(self, agent: str) -> list[Account]:
        """The agent's accounts here, the computer's own first."""
        own = self.claude if agent == "claude" else self.codex
        found = [Account(DEFAULT_ACCOUNT, agent, own, None)] if own is not None else []
        for item in read_accounts(self).get("accounts", {}).get(agent, []):
            found.append(Account(item["id"], agent, Path(item["home"]), item["label"]))
        return found

    def account(self, agent: str, account_id: str | None) -> Account | None:
        """The account of that id, or the active one when none is named."""
        wanted = account_id or self.active_account(agent)
        return next((a for a in self.accounts(agent) if a.id == wanted), None)

    def active_account(self, agent: str) -> str:
        """The account the next runs of ``agent`` use: the one the user switched to, if it is
        still declared, else the computer's own."""
        chosen = read_accounts(self).get("active", {}).get(agent)
        known = {a.id for a in self.accounts(agent)}
        return chosen if chosen in known else DEFAULT_ACCOUNT

    def project_roots(self) -> list[Path]:
        return [a.home / "projects" for a in self.accounts("claude")]

    def project_glob(self, pattern: str) -> list[Path]:
        """``<home>/projects/<pattern>`` over every Claude Code home, the computer's own first."""
        return [found for root in self.project_roots() for found in root.glob(pattern)]

    def project_folders(self, name: str) -> list[Path]:
        return [root / name for root in self.project_roots()]

    def registry_glob(self) -> list[Path]:
        return [f for a in self.accounts("claude") for f in (a.home / "sessions").glob("*.json")]

    def codex_session_roots(self) -> list[tuple[Account, Path]]:
        return [(a, a.home / "sessions") for a in self.accounts("codex")]

    def account_of_transcript(self, session_id: str) -> str | None:
        """The Claude Code account whose home holds the session's transcript, if any."""
        for account in self.accounts("claude"):
            if any((account.home / "projects").glob(f"*/{session_id}.jsonl")):
                return account.id
        return None

    def limits_of(self, agent: str, account_id: str | None = None) -> Path:
        """Where the plan's windows of an account are kept: the computer's own account in the
        files it always had, another one in a folder of its own."""
        account_id = account_id or self.active_account(agent)
        name = "codex-rate-limits.json" if agent == "codex" else "rate-limits.json"
        if account_id == DEFAULT_ACCOUNT:
            return self.codex_limits if agent == "codex" else self.limits
        return self.home / "accounts" / account_id / name


DEFAULT_ACCOUNT = "default"
ACCOUNT_AGENTS = ("claude", "codex")
ACCOUNT_ID = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")
MAX_ACCOUNTS = 8
MAX_ACCOUNT_LABEL = 40
MAX_ACCOUNT_EVENTS = 20


@dataclass(frozen=True)
class Account:
    """One config home of an agent: ``default`` is the computer's own."""

    id: str
    agent: str
    home: Path
    label: str | None


def read_accounts(paths: Paths) -> dict[str, Any]:
    """``accounts.json`` as far as it is well formed: ``auto``, ``active`` (agent to account
    id), ``accounts`` (agent to a list of ``{id, label, home}``), ``limited`` (``agent:id`` to
    the epoch second the limit that moved us off it resets) and ``events``. Anything else in the
    file is ignored, never trusted."""
    data = read_json(paths.accounts_file, {})
    if not isinstance(data, dict):
        data = {}
    declared: dict[str, list[dict[str, str]]] = {}
    raw = data.get("accounts")
    for agent in ACCOUNT_AGENTS:
        items = raw.get(agent) if isinstance(raw, dict) else None
        found: list[dict[str, str]] = []
        for item in items if isinstance(items, list) else []:
            if not isinstance(item, dict):
                continue
            ident, label, home = item.get("id"), item.get("label"), item.get("home")
            if (
                isinstance(ident, str)
                and ACCOUNT_ID.fullmatch(ident)
                and ident != DEFAULT_ACCOUNT
                and all(ident != f["id"] for f in found)
                and isinstance(label, str)
                and isinstance(home, str)
                and os.path.isabs(home)
            ):
                found.append({"id": ident, "label": label, "home": home})
        declared[agent] = found[:MAX_ACCOUNTS]
    active = data.get("active")
    limited = data.get("limited")
    events = data.get("events")
    return {
        "auto": data.get("auto") is True,
        "active": {
            k: v
            for k, v in (active.items() if isinstance(active, dict) else [])
            if k in ACCOUNT_AGENTS and isinstance(v, str)
        },
        "accounts": declared,
        "limited": {
            k: float(v)
            for k, v in (limited.items() if isinstance(limited, dict) else [])
            if isinstance(k, str) and _finite(v)
        },
        "events": [e for e in events if isinstance(e, dict)][-MAX_ACCOUNT_EVENTS:]
        if isinstance(events, list)
        else [],
    }


def platform_name() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform.startswith(("win", "cygwin", "msys")):
        return "windows"
    return "linux"


def machine_name(paths: Paths, config: dict[str, Any]) -> str:
    """The computer's sync name (~/.claude-sync/.machine), as the Hub knows it."""
    if config.get("machine"):
        return str(config["machine"])
    with contextlib.suppress(OSError):
        name = (paths.sync / ".machine").read_text(encoding="utf-8").strip()
        if name:
            return name
    return {"macos": "mac"}.get(platform_name(), platform_name())


def check_url(url: str) -> str:
    """The Hub's base URL; https, or http on this computer only (tests, a local server)."""
    url = url.strip()
    try:
        parts = urllib.parse.urlsplit(url)
        parts.port  # noqa: B018 (raises on a port that is not a number)
    except ValueError:
        raise ValueError("the hub's address is malformed") from None
    local = parts.hostname in ("localhost", "127.0.0.1", "::1")
    if parts.scheme != "https" and not (parts.scheme == "http" and local):
        raise ValueError("the hub's address must start with https://")
    if not parts.hostname:
        raise ValueError("the hub's address has no host name")
    if "@" in parts.netloc or "?" in url or "#" in url:
        raise ValueError("the hub's address takes no user, no '?' and no '#'")
    return url.rstrip("/")


def origin_of(url: str) -> str:
    parts = urllib.parse.urlsplit(url)
    return f"{parts.scheme}://{parts.netloc.lower()}"


def read_json(path: Path, default: Any) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError):
        return default


def private_dir(directory: Path) -> None:
    """The uploader's folder, readable by this account only (mode 700 where the system has
    modes): it holds the token, and the state names every session's folder and title."""
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if os.name != "nt":
        with contextlib.suppress(OSError):
            os.chmod(directory, 0o700)


def _owner_only(path: Path) -> None:
    if os.name != "nt":
        with contextlib.suppress(OSError):
            os.chmod(path, 0o600)


def write_json(path: Path, data: Any) -> None:
    """Written whole or not at all, mode 600, ASCII only (a lone surrogate stays escaped)."""
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = path.with_name(f"{path.name}.{os.getpid()}.tmp")
    fd = os.open(str(temporary), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(json.dumps(data, ensure_ascii=True, indent=1))
    _owner_only(temporary)
    os.replace(temporary, path)


def write_private(path: Path, text: str) -> None:
    """A file only the user can read (mode 600 where the system has modes)."""
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with contextlib.suppress(FileNotFoundError):
        path.unlink()
    fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(text)
    _owner_only(path)


def _token_lines(paths: Paths) -> list[str]:
    try:
        return paths.token.read_text(encoding="utf-8").split()
    except OSError:
        return []


def load_token(paths: Paths) -> str:
    lines = _token_lines(paths)
    return lines[0] if lines else ""


def paired_origin(paths: Paths) -> str | None:
    """The Hub the token was paired with, written next to it: the token goes nowhere else."""
    lines = _token_lines(paths)
    return lines[1] if len(lines) > 1 else None


def iso(ts: float) -> str:
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def log(paths: Paths, message: str, now: float | None = None) -> None:
    """One line in the local log, never raising: the log is the hook's only voice."""
    try:
        private_dir(paths.home)
        if paths.log.exists() and paths.log.stat().st_size > LOG_LIMIT:
            os.replace(paths.log, paths.log.with_name(paths.log.name + ".1"))
        fd = os.open(str(paths.log), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8", errors="replace") as fh:
            fh.write(f"{iso(now or time.time())} {message}\n")
        _owner_only(paths.log)
    except OSError:
        pass


class Lock:
    """The run's lock file, holding its pid. Truthy when this run holds it."""

    def __init__(self, path: Path, held: bool):
        self.path, self.held = path, held

    def __bool__(self) -> bool:
        return self.held

    def mine(self) -> bool:
        try:
            return self.path.read_text(encoding="utf-8").strip() == str(os.getpid())
        except OSError:
            return False

    def touch(self) -> None:
        """Keeps the lock fresh while a long run (a backfill) works."""
        if self.held:
            with contextlib.suppress(OSError):
                os.utime(self.path, None)


def _lock_state(path: Path) -> str:
    """What the lock file found is: "gone", "stale" (untouched for two minutes, or its run
    has ended) or "busy"."""
    try:
        age = time.time() - path.stat().st_mtime
        owner = path.read_text(encoding="utf-8").strip()
    except OSError:
        return "gone"
    if age >= LOCK_STALE_SECONDS:
        return "stale"
    # A hook ended at its hard deadline leaves its lock behind; its pid is then gone.
    if owner and not alive(owner):
        return "stale"
    return "busy"


def _set_aside(path: Path) -> bool:
    """Moves a stale lock out of the way in one step. Two runs can both find it stale: the
    later one then moves the lock the first has just made, sees it is live and puts it back
    (False: another run works)."""
    aside = path.with_name(f"{path.name}.{os.getpid()}.{os.urandom(4).hex()}")
    try:
        os.rename(path, aside)
    except FileNotFoundError:
        return True
    except OSError:
        return False
    live = _lock_state(aside) == "busy"
    if live:
        with contextlib.suppress(OSError):
            os.link(aside, path)
    with contextlib.suppress(OSError):
        aside.unlink()
    return not live


@contextlib.contextmanager
def locked(paths: Paths) -> Iterator[Lock]:
    """A held lock when this run may work; a lock that is not held when another run is."""
    private_dir(paths.home)
    held = False
    for _ in range(3):
        try:
            fd = os.open(str(paths.lock), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            found = _lock_state(paths.lock)
            if found == "busy" or (found == "stale" and not _set_aside(paths.lock)):
                break
            continue
        with os.fdopen(fd, "w") as fh:
            fh.write(str(os.getpid()))
        held = Lock(paths.lock, True).mine()
        break
    lock = Lock(paths.lock, held)
    try:
        yield lock
    finally:
        # Another run may have taken a stale lock over meanwhile: leave that one alone.
        if held and lock.mine():
            with contextlib.suppress(OSError):
                paths.lock.unlink()


@contextlib.contextmanager
def file_lock(path: Path, wait: float = 10.0) -> Iterator[None]:
    """Holds ``path`` as a lock across threads and processes while a small file is read,
    changed and written back, waiting up to ``wait`` seconds for whoever holds it (OSError when it
    does not let go). The same pid-file as ``locked``: a lock whose owner is gone, or untouched for
    two minutes, is set aside. Not reentrant."""
    private_dir(path.parent)
    deadline = time.monotonic() + wait
    while True:
        try:
            fd = os.open(str(path), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            found = _lock_state(path)
            if found == "stale":
                _set_aside(path)
            elif time.monotonic() >= deadline:
                raise OSError(f"{path.name} is held by another run") from None
            else:
                time.sleep(0.01)
            continue
        with os.fdopen(fd, "w") as fh:
            fh.write(str(os.getpid()))
        break
    try:
        yield
    finally:
        with contextlib.suppress(OSError):
            path.unlink()


# --- Transcripts -----------------------------------------------------------------------


@dataclass
class Source:
    path: Path
    key: str
    session_id: str
    stream: str
    agent: dict[str, Any] | None = None
    # The coding agent that wrote it (AGENTS): which adapter reads its lines.
    kind: str = "claude"
    # The agent's own id for the session, when the hub knows it by another one.
    native_id: str | None = None
    # The account (config home) it was found in.
    account: str = "default"
    # The folder the agent's transcript does not name itself (Gemini CLI's project marker).
    cwd: str | None = None
    # A session read whole and written as lines of our own (OpenCode's database, Cursor's
    # several blocks per line): ``load`` gives those lines, ``stamp`` changes when it does.
    load: Callable[[], bytes] | None = None
    stamp: float | None = None
    # Session facts found beside the lines, folded into the meta at each send.
    facts: dict[str, Any] = field(default_factory=dict)
    _loaded: bytes | None = None

    def content(self) -> bytes:
        if self._loaded is None:
            assert self.load is not None
            self._loaded = self.load()
        return self._loaded

    def open(self) -> Any:
        return io.BytesIO(self.content()) if self.load else self.path.open("rb")

    def size(self) -> int:
        return len(self.content()) if self.load else self.path.stat().st_size

    def mtime(self) -> float:
        return self.stamp or 0.0 if self.load else self.path.stat().st_mtime

    def signature(self) -> tuple[float, int]:
        """What tells that the session changed, without reading it."""
        if self.load:
            return self.stamp or 0.0, 0
        stat = self.path.stat()
        return stat.st_mtime, stat.st_size


def discover_all(paths: Paths) -> list[Source]:
    """Every Claude Code transcript of every account's home. A session found in two homes is the
    first one's (the computer's own first): its key is the same."""
    found: list[Source] = []
    seen: set[str] = set()
    for account in paths.accounts("claude"):
        for source in discover(account.home / "projects"):
            if source.key not in seen:
                seen.add(source.key)
                source.account = account.id
                found.append(source)
    return found


def discover(projects: Path) -> list[Source]:
    """Every transcript: <dir>/<session>.jsonl and the sub-agents' files below it, for the
    sessions named by a UUID (anything else the Hub would refuse)."""
    found = []
    for path in projects.glob("*/*.jsonl"):
        if not SESSION_ID.fullmatch(path.stem):
            continue
        key = path.relative_to(projects).as_posix()
        found.append(Source(path, key, path.stem, "main"))
    for path in projects.glob("*/*/subagents/**/agent-*.jsonl"):
        relative = path.relative_to(projects)
        if not SESSION_ID.fullmatch(relative.parts[1]):
            continue
        agent_id = path.stem[len("agent-") :]
        meta = read_json(path.with_name(f"{path.stem}.meta.json"), {})
        agent = None
        if isinstance(meta, dict) and meta:
            agent = {
                "type": meta.get("agentType"),
                "description": clean(meta.get("description"), MAX_LABEL) or None,
                "tool_use_id": meta.get("toolUseId"),
            }
        found.append(
            Source(path, relative.as_posix(), relative.parts[1], f"agent-{agent_id}", agent)
        )
    return found


def repo_of(cwd: str, dev_root: str | None = None) -> tuple[str | None, str | None]:
    """(repo, worktree) from a working directory, Windows paths included. A worktree under
    ``<repo>/.claude/worktrees/`` belongs to the folder that holds ``.claude``, wherever that
    folder sits."""
    parts = [p for p in re.split(r"[\\/]+", cwd or "") if p]
    for i in range(len(parts) - 2):
        if parts[i] == ".claude" and parts[i + 1] == "worktrees":
            return (parts[i - 1] if i else None), parts[i + 2]
    roots = {"dev"}
    if dev_root:
        roots.add(Path(dev_root.replace("\\", "/").rstrip("/")).name)
    under = next((i for i, p in enumerate(parts[:-1]) if p in roots), None)
    if under is not None:
        return parts[under + 1], None
    return (parts[-1] if parts else None), None


# Claude Code's own wrappers in user lines: what they hold was not typed by the user.
FRAMING_TAGS = (
    "local-command-caveat",
    "local-command-stdout",
    "local-command-stderr",
    "bash-stdout",
    "bash-stderr",
    "system-reminder",
    "task-notification",
    "user-prompt-submit-hook",
    "ide_opened_file",
    "ide_selection",
    "ide_diagnostics",
)
# What a `!` command or a local command printed: never sent, even left open after typed text.
OUTPUT_TAGS = ("bash-stdout", "bash-stderr", "local-command-stdout", "local-command-stderr")
# The tags a slash command or a `!` input is made of: `_command` reads them.
COMMAND_TAGS = ("command-name", "command-message", "command-args", "bash-input")
# Any element named with a hyphen or an underscore, as Claude Code names its wrappers: one
# it may add later is dropped too when it opens as they do (`_wrapper_like`). `[^<>]` keeps
# each try short of the next tag, so the search stays linear.
_TAG_NAME = r"([A-Za-z][A-Za-z0-9]*(?:[-_][A-Za-z0-9]+)+)"
# What Lineup itself puts between markers in a message it sends (a connected tool's message, a
# worker's report): the user has to see it, so only the markers go.
_LINEUP_MARKERS = re.compile(r"tool-message-[0-9a-f]{16}|worker-data")
_FRAMING_OPEN = re.compile(rf"<{_TAG_NAME}(?=[\s>/])[^<>]{{0,500}}>")
_FRAMING_CLOSE = re.compile(rf"</{_TAG_NAME}>")
_LINE_INDENT = re.compile(r"[^\S\n]*")
_COMMAND_START = re.compile(r"^\s*<(command-name|command-message|bash-input)>")
INTERRUPTED = "[Request interrupted"


def new_context() -> dict[str, Any]:
    return {"message_id": None, "block": -1, "prompted": False}


def _origin(entry: dict[str, Any], meta: dict[str, Any], sidechain: bool) -> str:
    origin = entry.get("origin")
    kind = origin.get("kind") if isinstance(origin, dict) else None
    if sidechain:
        return "system"
    if kind == "human":
        return "human"
    if kind:
        return "system"
    if str(meta.get("entrypoint") or "").startswith("sdk"):
        return "sdk"
    return "human"


_URL_USERINFO = re.compile(r"^([A-Za-z][A-Za-z0-9+.\-]{0,30}://)[^/]*@")


def bare_url(url: str) -> str:
    """Scheme, host and path only: a query or a user part can carry a signature or a key."""
    url = url.split("#", 1)[0].split("?", 1)[0]
    return _URL_USERINFO.sub(r"\1", url)


def _label(tool_input: Any) -> str | None:
    """API §8.1's label (description, file path, first command line), plus the one field
    that names what the other tools act on (a notebook, a path, a pattern, a URL, a skill)."""
    if not isinstance(tool_input, dict):
        return None
    for key in ("description", "file_path", "notebook_path", "path", "pattern", "url", "skill"):
        value = tool_input.get(key)
        if isinstance(value, str) and value.strip():
            value = bare_url(value.strip()) if key == "url" else value.strip()
            return clean(value, MAX_LABEL)
    command = tool_input.get("command")
    if isinstance(command, str) and command.strip():
        return clean(command.strip().splitlines()[0], MAX_LABEL)
    return None


def _fold_branch(branch: Any, meta: dict[str, Any]) -> None:
    """Every branch the session was on, latest last, so the hub links it to each of their
    pull requests (API §8.2, ``branches``)."""
    if not isinstance(branch, str) or not branch or branch == "HEAD":
        return
    seen = meta.get("branches")
    if not isinstance(seen, list):
        seen = meta["branches"] = []
    if seen and seen[-1] == branch:
        return
    if branch in seen:
        seen.remove(branch)
    seen.append(branch)
    del seen[:-MAX_BRANCHES]


# The transcript lines that name the session: their field, and the meta key that keeps it.
_TITLE_LINES = {
    "custom-title": ("customTitle", "custom_title"),
    "ai-title": ("aiTitle", "ai_title"),
    "agent-name": ("agentName", "agent_name"),
}


def _fold_meta(entry: dict[str, Any], meta: dict[str, Any]) -> None:
    for key, name in (("cwd", "cwd"), ("gitBranch", "branch"), ("entrypoint", "entrypoint")):
        value = entry.get(key)
        if isinstance(value, str) and value:
            meta[name] = value
    _fold_branch(entry.get("gitBranch"), meta)
    if isinstance(entry.get("version"), str):
        meta["version"] = entry["version"]
    kind = entry.get("type")
    named = _TITLE_LINES.get(kind) if isinstance(kind, str) else None
    if named and isinstance(entry.get(named[0]), str) and entry[named[0]].strip():
        # The latest of each kind of name; which one the session shows is `pick_title`'s.
        meta[named[1]] = clean_line(entry[named[0]], MAX_LABEL)
    elif kind == "last-prompt" and entry.get("lastPrompt"):
        meta["last_prompt"] = clean_line(entry["lastPrompt"], MAX_LAST_PROMPT)
    elif kind == "pr-link" and entry.get("prNumber"):
        pr = {
            "repo": entry.get("prRepository"),
            "number": entry.get("prNumber"),
            "url": entry.get("prUrl"),
        }
        prs = meta.get("prs")
        if not isinstance(prs, list):
            prs = meta["prs"] = []
        known = [(p.get("repo"), p.get("number")) for p in prs if isinstance(p, dict)]
        if (pr["repo"], pr["number"]) not in known:
            prs.append(pr)


def result_text(content: Any) -> str:
    """A tool result's text, whether Claude Code wrote it as a string or as text blocks."""
    if isinstance(content, str):
        return content
    blocks = content if isinstance(content, list) else []
    return "\n".join(
        str(b.get("text") or "") for b in blocks if isinstance(b, dict) and b.get("type") == "text"
    )


def fold_plan(entry: Any, meta: dict[str, Any], line: int) -> bool:
    """Claude's plan (API §8.2 ``plan``): a line's TodoWrite, TaskCreate and TaskUpdate
    calls, and the TaskCreate results that number the tasks, folded into ``meta["plan"]``;
    ``meta["plan_line"]`` is the line of its last change. Whether it changed."""
    if not isinstance(entry, dict) or entry.get("type") not in ("assistant", "user"):
        return False
    body = entry.get("message")
    content = body.get("content") if isinstance(body, dict) else None
    if not isinstance(content, list):
        return False
    plan = meta.get("plan")
    changed = False
    for block in content:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "tool_use" and block.get("name") in PLAN_TOOLS:
            if not isinstance(plan, dict):
                plan = meta["plan"] = new_plan()
            name, tool_input, tool_id = block.get("name"), block.get("input"), block.get("id")
            changed = plan_tool_use(plan, name, tool_input, tool_id, clean_line) or changed
        elif block.get("type") == "tool_result" and isinstance(plan, dict) and plan.get("calls"):
            text, failed = result_text(block.get("content")), bool(block.get("is_error"))
            changed = plan_tool_result(plan, block.get("tool_use_id"), text, failed) or changed
    if changed:
        meta["plan_line"] = line
    return changed


# The lines that may change a plan: its tools' calls, and TaskCreate's results.
_PLAN_MARKS = (b'"TodoWrite"', b'"TaskCreate"', b'"TaskUpdate"', b"Task #")


def transcript_plan(projects: Path, session_id: str) -> dict[str, Any]:
    """The plan a session's transcript holds so far (the runner's start for a resumed
    session): only the lines that can change it are parsed."""
    meta: dict[str, Any] = {}
    if not SESSION_ID.fullmatch(session_id):
        return new_plan()
    for transcript in projects.glob(f"*/{session_id}.jsonl"):
        try:
            with transcript.open("rb") as fh:
                for number, raw in enumerate(fh, 1):
                    if any(mark in raw for mark in _PLAN_MARKS):
                        fold_plan(parse(raw), meta, number)
        except OSError:
            continue
        break
    plan = meta.get("plan")
    return plan if isinstance(plan, dict) else new_plan()


def convert(
    entry: Any, line: int, ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool = False
) -> dict[str, Any] | None:
    """One JSONL line as at most one message (API §8.1); folds session facts into meta."""
    if not isinstance(entry, dict):
        return None
    _fold_meta(entry, meta)
    if not sidechain:
        fold_plan(entry, meta, line)
    kind = entry.get("type")
    base = {"line": line, "uuid": entry.get("uuid"), "ts": entry.get("timestamp")}
    if kind == "user":
        message = _user(entry, ctx, meta, sidechain)
    elif kind == "assistant":
        message = _assistant(entry, ctx)
    elif kind == "system":
        message = _marker(entry)
    else:
        message = None
    return {**base, **message} if message else None


# --- Tokens and edits (API §8.2, usage and edits): numbers only ---------------------------

_USAGE_FIELDS = (
    ("input", "input_tokens"),
    ("output", "output_tokens"),
    ("cache_read", "cache_read_input_tokens"),
    ("cache_write", "cache_creation_input_tokens"),
)
_MODEL_ID = re.compile(r"[A-Za-z0-9<>][A-Za-z0-9._:@/<>-]{0,99}")
_RESPONSE_ID = re.compile(r"[\x21-\x7e]{1,200}")
# When the response's line was written: it places the response between two plan readings.
_INSTANT = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]{8,15}(?:Z|[+-][0-9]{2}:[0-9]{2})")


def _tokens(value: Any) -> int:
    return int(min(max(value, 0), MAX_TOKENS)) if _finite(value) else 0


def count_usage(entry: Any, line: int) -> dict[str, Any] | None:
    """A model response's tokens, from an assistant line: its message id (the same on
    every line of the response), its model and five counts. Nothing of its content."""
    if not isinstance(entry, dict) or entry.get("type") != "assistant":
        return None
    body = entry.get("message")
    usage = body.get("usage") if isinstance(body, dict) else None
    if not isinstance(usage, dict):
        return None
    key = body.get("id")
    if not isinstance(key, str) or not _RESPONSE_ID.fullmatch(key):
        return None
    counts = {name: _tokens(usage.get(wire)) for name, wire in _USAGE_FIELDS}
    split = usage.get("cache_creation")
    one_hour = split.get("ephemeral_1h_input_tokens") if isinstance(split, dict) else 0
    counts["cache_write_1h"] = min(_tokens(one_hour), counts["cache_write"])
    if not any(counts.values()):
        return None
    model = body.get("model")
    model = model if isinstance(model, str) and _MODEL_ID.fullmatch(model) else None
    found = {"line": line, "id": key, "model": model, **counts}
    at = entry.get("timestamp")
    if isinstance(at, str) and _INSTANT.fullmatch(at):
        found["at"] = at
    return found


def count_edit(entry: Any, line: int) -> dict[str, Any] | None:
    """The lines a file edit that worked added and removed, from its tool result's patch
    (or a new file's line count). Nothing of the file or the edit."""
    if not isinstance(entry, dict) or entry.get("type") != "user":
        return None
    result = entry.get("toolUseResult")
    if not isinstance(result, dict):
        return None
    body = entry.get("message")
    content = body.get("content") if isinstance(body, dict) else None
    if isinstance(content, list) and any(
        isinstance(b, dict) and b.get("type") == "tool_result" and b.get("is_error")
        for b in content
    ):
        return None
    added = removed = 0
    patch = result.get("structuredPatch")
    if isinstance(patch, list) and patch:
        for hunk in patch:
            lines = hunk.get("lines") if isinstance(hunk, dict) else None
            for text in lines if isinstance(lines, list) else ():
                if isinstance(text, str) and text.startswith("+"):
                    added += 1
                elif isinstance(text, str) and text.startswith("-"):
                    removed += 1
    elif result.get("type") == "create" and isinstance(result.get("content"), str):
        text = result["content"]
        added = text.count("\n") + (0 if not text or text.endswith("\n") else 1)
    else:
        return None
    if not added and not removed:
        return None
    return {
        "line": line,
        "added": min(added, MAX_EDIT_LINES),
        "removed": min(removed, MAX_EDIT_LINES),
    }


# --- Codex CLI's rollouts (the Codex adapter) ----------------------------------------------
#
# Codex writes one JSONL file per thread, `sessions/YYYY/MM/DD/rollout-<time>-<thread>.jsonl`,
# each line `{"timestamp", "type", "payload"}` (codex-rs/history RolloutItem): the thread's
# `session_meta` first, then `turn_context`, `response_item` (tool calls and their outputs)
# and `event_msg` (what the user typed, what Codex answered, token counts). A legacy thread
# keeps `user_message` and `agent_message` events, a paginated one `item_completed` events
# of the same turn items; each is read once, never the raw model messages beside them,
# which also carry Codex's own instructions. A rollout compressed to `.jsonl.zst` is not
# read (the standard library has no zstd).

AGENTS = ("claude", "codex")
_ROLLOUT = re.compile(
    r"rollout-[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}-"
    r"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?:_[0-9a-f-]{36})?\.jsonl"
)
# The tools that run a command, and the one that edits files, under the names the apps know.
CODEX_SHELL_TOOLS = frozenset({"shell", "shell_command", "exec_command", "local_shell_call"})
CODEX_EDIT_TOOLS = frozenset({"apply_patch"})
_PATCH_FILE = re.compile(r"^\*\*\* (?:Update|Add|Delete) File: (.+)$", re.MULTILINE)
# An output starts with "Exit code: N", or with some facts, one per line, then "Output:".
_EXIT_CODE = re.compile(
    r"\A(?:Exit code: (-?[0-9]+)|(?:(?!Output:).*\n)*?Process exited with code (-?[0-9]+)$)",
    re.MULTILINE,
)
MAX_CODEX_CALLS = 20
MAX_APP_PROMPTS = 50


def codex_thread_of(name: str) -> str | None:
    """The thread id a rollout's file name carries; None for anything else."""
    found = _ROLLOUT.fullmatch(name)
    return found.group(1) if found else None


def codex_ids(paths: Paths) -> dict[str, str]:
    """The runner's map of hub session ids to Codex thread ids (``Paths.codex_ids``)."""
    data = read_json(paths.codex_ids, {})
    if not isinstance(data, dict):
        return {}
    return {
        k: v
        for k, v in data.items()
        if isinstance(k, str)
        and isinstance(v, str)
        and SESSION_ID.fullmatch(k)
        and SESSION_ID.fullmatch(v)
    }


def remember_codex_id(paths: Paths, session_id: str, thread_id: str) -> None:
    """Kept by the runner as soon as Codex names the thread of a session the hub named."""
    if not SESSION_ID.fullmatch(session_id) or not SESSION_ID.fullmatch(thread_id):
        return
    known = codex_ids(paths)
    if known.get(session_id) == thread_id:
        return
    known[session_id] = thread_id
    private_dir(paths.home)
    write_json(paths.codex_ids, dict(list(known.items())[-5000:]))


def prompt_mark(text: str) -> str:
    return hashlib.sha256(text.strip().encode("utf-8", "replace")).hexdigest()[:24]


def app_prompts(paths: Paths) -> dict[str, list[str]]:
    """The marks of the messages the runner gave each Codex thread for the app."""
    data = read_json(paths.home / "codex-prompts.json", {})
    return {
        thread: [mark for mark in marks if isinstance(mark, str)]
        for thread, marks in (data if isinstance(data, dict) else {}).items()
        if isinstance(marks, list)
    }


def remember_app_prompt(paths: Paths, thread_id: str, text: str) -> None:
    """Kept by the runner, which gives Codex a message through ``codex exec`` as a script
    does: without it, nothing in the rollout tells the two apart."""
    known, mark = app_prompts(paths), prompt_mark(text)
    marks = [m for m in known.pop(thread_id, []) if m != mark]
    known[thread_id] = [*marks, mark][-MAX_APP_PROMPTS:]
    private_dir(paths.home)
    write_json(paths.home / "codex-prompts.json", dict(list(known.items())[-500:]))


def codex_rollouts_by_account(
    paths: Paths, days: list[str] | None = None
) -> dict[str, tuple[Path, Path, str]]:
    """Each thread's rollout, root of its sessions folder and account, by thread id: the newest
    file when a thread has several (a thread rolled back writes a new one), over every Codex
    home. Only of the folders ``days`` (``2026/12/26``), when given."""
    found: dict[str, tuple[float, Path, Path, str]] = {}
    for account, root in paths.codex_session_roots():
        if not root.is_dir():
            continue
        for path in (p for day in days or ["*/*/*"] for p in root.glob(f"{day}/rollout-*.jsonl")):
            thread = codex_thread_of(path.name)
            if thread is None:
                continue
            try:
                mtime = path.stat().st_mtime
            except OSError:
                continue
            if thread not in found or mtime > found[thread][0]:
                found[thread] = (mtime, path, root, account.id)
    return {thread: (path, root, who) for thread, (_, path, root, who) in found.items()}


def codex_rollouts(paths: Paths) -> dict[str, Path]:
    """Each thread's rollout, by thread id."""
    return {thread: path for thread, (path, _, _) in codex_rollouts_by_account(paths).items()}


def codex_rollout(paths: Paths, thread_id: str) -> Path | None:
    if not SESSION_ID.fullmatch(thread_id):
        return None
    return codex_rollouts(paths).get(thread_id)


def discover_codex(paths: Paths, days: list[str] | None = None) -> list[Source]:
    """Codex's threads (of the folders ``days``, when given), each under the id the hub knows
    it by: the hub's own for a session the runner started from the app, else the thread's id."""
    named = {thread: session for session, thread in codex_ids(paths).items()}
    prompts = app_prompts(paths)
    found = []
    for thread, (path, root, account) in codex_rollouts_by_account(paths, days).items():
        key = "codex/" + path.relative_to(root).as_posix()
        session_id = named.get(thread, thread)
        native = thread if session_id != thread else None
        if native is None and _just_started(thread):
            # Codex may still be telling the runner the name of a thread it started: seen a
            # moment later, it is under the id the hub gave it.
            continue
        source = Source(path, key, session_id, "main", None, "codex", native, account)
        if thread in prompts:
            source.facts["app_prompts"] = prompts[thread]
        found.append(source)
    return found


def _just_started(thread: str) -> bool:
    """A thread made in the last seconds: its id (a UUIDv7) begins with the time."""
    return thread[14] == "7" and 0 <= time.time() - int(thread.replace("-", "")[:12], 16) / 1000 < 5


def codex_meta(path: Path) -> dict[str, Any]:
    """The facts of a rollout's first line (its ``session_meta``): cwd, git branch."""
    try:
        with path.open("rb") as fh:
            entry = parse(fh.readline(SCAN_LIMIT))
    except OSError:
        return {}
    meta: dict[str, Any] = {}
    if isinstance(entry, dict) and entry.get("type") == "session_meta":
        payload = entry.get("payload")
        if isinstance(payload, dict):
            _fold_codex_session(payload, meta)
    return meta


def codex_took(paths: Paths, thread_id: str, text: str) -> bool:
    """Whether the thread's rollout holds a message the user typed with exactly this text:
    Codex took it, so a restarted runner never sends it twice."""
    rollout = codex_rollout(paths, thread_id)
    if rollout is None or not text.strip():
        return False
    try:
        with rollout.open("rb") as fh:
            for raw in fh:
                if b"user_message" not in raw and b"UserMessage" not in raw:
                    continue
                entry = parse(raw)
                found = _codex_typed(entry.get("payload") if isinstance(entry, dict) else None)
                if found is not None and found[0].strip() == text.strip():
                    return True
    except OSError:
        return False
    return False


def _fold_codex_session(payload: dict[str, Any], meta: dict[str, Any]) -> None:
    source = payload.get("source")
    if isinstance(source, dict) and "subagent" in source:
        # A sub-agent's thread is part of its parent's work: never a session of its own.
        meta["codex_skip"] = True
    for key, name in (("cwd", "cwd"), ("cli_version", "version"), ("id", "codex_thread")):
        value = payload.get(key)
        if isinstance(value, str) and value:
            meta[name] = value
    if isinstance(source, str) and source:
        meta["entrypoint"] = "cli" if source == "cli" else f"codex-{source}"[:40]
    meta["codex_items"] = payload.get("history_mode") == "paginated"
    git = payload.get("git")
    branch = git.get("branch") if isinstance(git, dict) else None
    if isinstance(branch, str) and branch:
        meta["branch"] = branch
        _fold_branch(branch, meta)


def _codex_texts(content: Any) -> tuple[str, int]:
    """A turn item's text and its number of images."""
    texts, images = [], 0
    for item in content if isinstance(content, list) else []:
        if not isinstance(item, dict):
            continue
        kind = str(item.get("type") or "").lower()
        if "image" in kind:
            images += 1
        elif isinstance(item.get("text"), str):
            texts.append(item["text"])
    return "\n".join(texts), images


def _codex_typed(payload: Any) -> tuple[str, int] | None:
    """What the user typed, from a legacy ``user_message`` or a paginated ``item_completed``
    of a UserMessage; None for any other event."""
    if not isinstance(payload, dict):
        return None
    if payload.get("type") == "user_message" and isinstance(payload.get("message"), str):
        images = payload.get("images")
        local = payload.get("local_images")
        count = len(images) if isinstance(images, list) else 0
        count += len(local) if isinstance(local, list) else 0
        return payload["message"], count
    item = payload.get("item") if payload.get("type") == "item_completed" else None
    if isinstance(item, dict) and item.get("type") == "UserMessage":
        return _codex_texts(item.get("content"))
    return None


def _codex_answer(payload: dict[str, Any]) -> str | None:
    if payload.get("type") == "agent_message" and isinstance(payload.get("message"), str):
        return payload["message"]
    item = payload.get("item") if payload.get("type") == "item_completed" else None
    if isinstance(item, dict) and item.get("type") == "AgentMessage":
        return _codex_texts(item.get("content"))[0]
    return None


def _codex_arguments(payload: dict[str, Any]) -> Any:
    """A tool call's input: a function call's JSON arguments, a custom call's raw text, a
    local shell call's action."""
    if payload.get("type") == "local_shell_call":
        return payload.get("action")
    if payload.get("type") == "custom_tool_call":
        return payload.get("input")
    raw = payload.get("arguments")
    if isinstance(raw, str):
        try:
            return json.loads(raw)
        except (ValueError, RecursionError):
            return None
    return raw


def _shell_line(command: Any) -> str | None:
    """A shell call's command as one line: the script of ``bash -lc '…'``, else the words."""
    if isinstance(command, str):
        return command
    if not isinstance(command, list) or not all(isinstance(w, str) for w in command):
        return None
    if len(command) >= 3 and os.path.basename(command[0]) in ("bash", "sh", "zsh"):
        if command[1] in ("-lc", "-c"):
            return command[2]
    return " ".join(command)


def codex_tool(payload: dict[str, Any]) -> tuple[str, Any] | None:
    """A tool call of a rollout as (name, input in Claude Code's shape), the shell tools as
    Bash and apply_patch as Edit; None for anything that is not a call."""
    kind = payload.get("type")
    if kind not in ("function_call", "custom_tool_call", "local_shell_call", "web_search_call"):
        return None
    if kind == "web_search_call":
        action = payload.get("action")
        query = action.get("query") if isinstance(action, dict) else None
        return "WebSearch", {"description": query} if isinstance(query, str) else {}
    name = "local_shell_call" if kind == "local_shell_call" else str(payload.get("name") or "")
    arguments = _codex_arguments(payload)
    if name in CODEX_SHELL_TOOLS:
        args = arguments if isinstance(arguments, dict) else {}
        line = _shell_line(args.get("command", args.get("cmd")))
        return "Bash", {"command": line} if line else {}
    if name in CODEX_EDIT_TOOLS:
        patch = arguments if isinstance(arguments, str) else None
        if isinstance(arguments, dict):
            patch = arguments.get("input") or arguments.get("patch")
        found = _PATCH_FILE.search(patch) if isinstance(patch, str) else None
        return "Edit", {"file_path": found.group(1).strip()} if found else {}
    return clean_line(name, 100) or "tool", arguments if isinstance(arguments, dict) else {}


def _codex_ok(output: Any) -> bool:
    """Whether a tool's output says it worked: a non-zero exit code says no. The output
    itself is never kept."""
    text = output if isinstance(output, str) else None
    if isinstance(output, dict):
        text = output.get("content") if isinstance(output.get("content"), str) else None
        if output.get("success") is False:
            return False
    if text is None:
        return True
    found = _EXIT_CODE.match(text)
    if found:
        return (found.group(1) or found.group(2)) == "0"
    with contextlib.suppress(ValueError, RecursionError):
        data = json.loads(text)
        metadata = data.get("metadata") if isinstance(data, dict) else None
        code = metadata.get("exit_code") if isinstance(metadata, dict) else None
        if isinstance(code, int) and not isinstance(code, bool):
            return code == 0
    return True


def _codex_item(payload: dict[str, Any], ctx: dict[str, Any]) -> list[dict[str, Any]]:
    """The calls a finished turn item stands for. Most models only have an ``exec`` tool, a
    script that calls the others: what those did is in their items alone, a command or files
    changed. The item of a call the rollout holds itself only says whether it worked."""
    item = payload.get("item") if payload.get("type") == "item_completed" else None
    if not isinstance(item, dict) or item.get("type") not in ("CommandExecution", "FileChange"):
        return []
    code = item.get("exit_code")
    ok = code == 0 if _integer(code) else item.get("status") == "completed"
    calls, name = ctx.get("calls") or {}, str(item.get("id"))
    if name in calls:
        calls[name] = ok
        return []
    if "scripts" not in ctx or item.get("source") == "user_shell":
        return []
    ctx["scripts"] = dict.fromkeys(ctx["scripts"], True)
    if item["type"] == "CommandExecution":
        line = _shell_line(item.get("command"))
        return [_codex_call("Bash", {"command": line} if line else {}, ok)]
    changes = item.get("changes")
    files = sorted(changes) if isinstance(changes, dict) else []
    return [_codex_call("Edit", {"file_path": path}, ok) for path in files]


def _codex_call(name: str, tool_input: dict[str, Any], ok: bool) -> dict[str, Any]:
    """A call already over: no result line follows, so it has no id to be matched by."""
    tool = {"id": None, "name": name, "label": _label(tool_input)}
    return {"role": "assistant", "kind": "tool", "tool": tool, "ok": ok}


def _codex_plan(payload: dict[str, Any], meta: dict[str, Any], line: int) -> None:
    """Codex's ``update_plan`` call folded into the plan as Claude's to-do list is."""
    if payload.get("type") != "function_call" or payload.get("name") != "update_plan":
        return
    arguments = _codex_arguments(payload)
    steps = arguments.get("plan") if isinstance(arguments, dict) else None
    if not isinstance(steps, list):
        return
    todos = [
        {"content": s.get("step"), "status": s.get("status")}
        for s in steps
        if isinstance(s, dict) and isinstance(s.get("step"), str)
    ]
    plan = meta.get("plan")
    if not isinstance(plan, dict):
        plan = meta["plan"] = new_plan()
    if plan_tool_use(plan, "TodoWrite", {"todos": todos}, payload.get("call_id"), clean_line):
        meta["plan_line"] = line


def convert_codex(
    entry: Any, line: int, ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool = False
) -> dict[str, Any] | None:
    """One rollout line as at most one message, in the shape ``convert`` gives a Claude
    Code line; folds the thread's facts into meta. A change of several files is a call per
    file: the first here, the others with the next lines that say nothing."""
    if not isinstance(entry, dict) or not isinstance(entry.get("payload"), dict):
        return None
    kind, payload = entry.get("type"), entry["payload"]
    if kind == "session_meta":
        _fold_codex_session(payload, meta)
        return None
    if meta.get("codex_skip"):
        return None
    if kind == "turn_context":
        for key, name in (("model", "model"), ("cwd", "cwd")):
            if isinstance(payload.get(key), str) and payload[key]:
                meta[name] = payload[key]
        return None
    stamp = entry.get("timestamp")
    base = {"line": line, "uuid": None, "ts": stamp if isinstance(stamp, str) else None}
    message: dict[str, Any] | None = None
    if kind == "event_msg":
        typed = _codex_typed(payload)
        answer = None if typed else _codex_answer(payload)
        if typed is not None:
            text, images = typed[0], typed[1]
            if not text.strip() and not images:
                return None
            script = str(meta.get("entrypoint") or "").startswith("codex-exec")
            from_app = script and prompt_mark(text) in (meta.get("app_prompts") or ())
            who = "sdk" if script and not from_app else "human"
            if not ctx.get("prompted"):
                ctx["prompted"] = True
                meta["scripted_hint"] = False
                if text.strip():
                    meta["first_prompt"] = clean_line(text, TITLE_LIMIT)
            if text.strip():
                meta["last_prompt"] = clean_line(text, MAX_LAST_PROMPT)
            message = {"role": "user", "kind": "prompt", "text": clean(text), "origin": who}
            if images:
                message["images"] = images
        elif answer is not None and answer.strip():
            message = {
                "role": "assistant",
                "kind": "text",
                "text": clean(answer),
            }
        else:
            calls = [{**call, "ts": base["ts"]} for call in _codex_item(payload, ctx)]
            if calls:
                ctx["more"] = (ctx.get("more") or []) + calls
    elif kind == "response_item":
        _codex_plan(payload, meta, line)
        tool, called = codex_tool(payload), str(payload.get("call_id"))
        if tool is not None and tool[0] == "exec" and meta.get("codex_items"):
            ctx["scripts"] = {**(ctx.get("scripts") or {}), called: False}
        elif tool is not None:
            name, tool_input = tool
            known = {**(ctx.get("calls") or {}), called: None}
            ctx["calls"] = dict(list(known.items())[-MAX_CODEX_CALLS:])
            message = {
                "role": "assistant",
                "kind": "tool",
                "tool": {"id": payload.get("call_id"), "name": name, "label": _label(tool_input)},
            }
        elif payload.get("type") in ("function_call_output", "custom_tool_call_output"):
            ok = (ctx.get("calls") or {}).get(called)
            ok = _codex_ok(payload.get("output")) if ok is None else ok
            shown = (ctx.get("scripts") or {}).pop(called, None)
            if shown is None:
                call_id = payload.get("call_id")
                message = {"role": "tool", "kind": "result", "tool_use_id": call_id, "ok": ok}
            elif not shown:
                message = _codex_call("exec", {}, ok)
    if message is None and ctx.get("more"):
        message = ctx["more"].pop(0)
    if message is None:
        return None
    if message["role"] == "assistant":
        message = {**message, "message_id": f"codex-{line}", "block": 0}
    return {**base, **message}


def count_codex_usage(entry: Any, line: int, meta: dict[str, Any]) -> dict[str, Any] | None:
    """A model request's tokens, from a ``token_count`` event's ``last_token_usage``: Codex
    counts cached input inside its input, Claude Code apart, so it is moved apart here. A
    count repeated with the same totals (a rate limit update) counts once."""
    if not isinstance(entry, dict) or entry.get("type") != "event_msg" or meta.get("codex_skip"):
        return None
    payload = entry.get("payload")
    if not isinstance(payload, dict) or payload.get("type") != "token_count":
        return None
    info = payload.get("info")
    last = info.get("last_token_usage") if isinstance(info, dict) else None
    if not isinstance(last, dict):
        return None
    total = info.get("total_token_usage")
    seen = _tokens(total.get("total_tokens")) if isinstance(total, dict) else None
    if seen is not None and seen and seen == meta.get("codex_total"):
        return None
    meta["codex_total"] = seen
    given = _tokens(last.get("input_tokens"))
    cached = min(_tokens(last.get("cached_input_tokens")), given)
    counts = {
        "input": given - cached,
        "output": _tokens(last.get("output_tokens")),
        "cache_read": cached,
        "cache_write": 0,
        "cache_write_1h": 0,
    }
    if not any(counts.values()):
        return None
    model = meta.get("model")
    model = model if isinstance(model, str) and _MODEL_ID.fullmatch(model) else None
    found = {"line": line, "id": f"codex-{line}", "model": model, **counts}
    at = entry.get("timestamp")
    if isinstance(at, str) and _INSTANT.fullmatch(at):
        found["at"] = at
    return found


# --- The other agents' transcripts (runner 1.23; Cursor and OpenCode since 1.24) ------------
#
# Read the way Codex's rollouts are: bounded, never a link out of the agent's folder. These
# formats belong to their agents and change without notice: one that does not read is skipped.
#
# Gemini CLI (google-gemini/gemini-cli, packages/core/src/services/chatRecordingService.ts and
# chatRecordingTypes.ts): `<home>/.gemini/tmp/<project>/chats/session-<time>-<id>.jsonl`, one
# record per line: the session's `{sessionId, projectHash, startTime, kind, ...}` first, then
# message records `{id, timestamp, type: user | gemini | info | error | warning, content,
# toolCalls?}` that are written again, whole, each time they change (the same `id`), plus
# `$set`, `$patch` and `$rewindTo` records (read as nothing). The project's folder is
# `<project>/.project_root` (a line of text, projectRegistry.ts). The older single-JSON
# `session-*.json` is not read.
#
# GitHub Copilot CLI (github/copilot-sdk, the generated session-events schema; the CLI's own
# docs.github.com/copilot/reference/copilot-cli-reference/cli-config-dir-reference names the
# file): `<COPILOT_HOME or ~/.copilot>/session-state/<session id>/events.jsonl`, one event per
# line, `{id, parentId, timestamp, type, data, agentId?}` (an event with an `agentId` is a
# sub-agent's); `session.start` carries the context (cwd, branch) and the CLI's version,
# `user.message` and `assistant.message` the text in `data.content`, `tool.execution_start` and
# `tool.execution_complete` the tool calls, `session.usage_record` each request's tokens (older
# releases only the session's totals, in `session.shutdown`).
#
# Cursor (its editor and its CLI): `~/.cursor/projects/<folder, its path in dashes>/
# agent-transcripts/<id>/<id>.jsonl` (older: `<id>.jsonl` there), a line per message, `{role,
# message: {content: [text | tool_use]}}`, with no time, no model and no tokens.
#
# OpenCode: `opencode.db` in its data folder (SQLite, opened read only: `session`, `message`,
# `part`, a JSON `data` in the last two), older releases the same objects as a tree of files
# (`storage/session/<project>/<id>.json`, `storage/message/<id>/`, `storage/part/<message>/`).
#
# The last two do not grow by whole lines of one thing each, so they are written as lines of
# our own first (``Source.load``, read by ``convert_item``): only messages that are finished,
# so what was already sent never changes. The runner writes the same lines for a session it
# drives whose agent left no transcript it knows (``AcpTranscript``).

ITEM_AGENTS = ("cursor", "opencode")
TRANSCRIPT_AGENTS = ("gemini", "copilot", *ITEM_AGENTS)
OWN_TRANSCRIPTS = "acp-transcripts"
TRANSCRIPT_PREFIXES = (*(f"{agent}/" for agent in TRANSCRIPT_AGENTS), "acp/")
MAX_TRANSCRIPT_BYTES = 200 * 1024 * 1024
MAX_TOOL_INPUT = 4096
_CURSOR_QUERY = re.compile(r"<user_query>\s*([\s\S]*?)\s*</user_query>")
MAX_SEEN = 3000
_GEMINI_SESSION = re.compile(r"session-[A-Za-z0-9._-]{1,120}\.jsonl")
_PROJECT_DIR = re.compile(r"[A-Za-z0-9._-]{1,120}")
MAX_ROOT_FILE = 4096


def _within(root: Path, path: Path) -> bool:
    """A regular file that is not a link and, once resolved, lies under ``root``: nothing an
    agent's folder links to is ever read."""
    try:
        return (
            not path.is_symlink()
            and path.is_file()
            and path.resolve().is_relative_to(root.resolve())
        )
    except OSError:
        return False


def acp_ids(paths: Paths, agent: str) -> dict[str, str]:
    """The hub's session id for each session of ``agent`` the runner opened through ACP, by the
    agent's own id (``acp-sessions.json``, written by the runner)."""
    data = read_json(paths.home / "acp-sessions.json", {})
    found: dict[str, str] = {}
    for hub_id, entry in (data if isinstance(data, dict) else {}).items():
        native = entry.get("acp") if isinstance(entry, dict) else None
        if (
            isinstance(hub_id, str)
            and SESSION_ID.fullmatch(hub_id)
            and isinstance(native, str)
            and entry.get("agent") == agent
        ):
            found[native] = hub_id
    return found


def _first_line(path: Path) -> Any:
    try:
        with path.open("rb") as fh:
            return parse(fh.readline(SCAN_LIMIT))
    except OSError:
        return None


def discover_gemini(paths: Paths) -> list[Source]:
    root = paths.gemini
    if root is None or not (root / "tmp").is_dir():
        return []
    named = acp_ids(paths, "gemini")
    found = []
    for chats in sorted((root / "tmp").glob("*/chats")):
        project = chats.parent
        if chats.is_symlink() or project.is_symlink() or not _PROJECT_DIR.fullmatch(project.name):
            continue
        marker = project / ".project_root"
        cwd = None
        if _within(root, marker):
            with contextlib.suppress(OSError):
                with marker.open("rb") as fh:
                    text = fh.read(MAX_ROOT_FILE).decode("utf-8", errors="replace").strip()
                cwd = text if text and "\n" not in text and os.path.isabs(text) else None
        for path in sorted(chats.glob("session-*.jsonl")):
            if not _GEMINI_SESSION.fullmatch(path.name) or not _within(root, path):
                continue
            head = _first_line(path)
            native = head.get("sessionId") if isinstance(head, dict) else None
            if not isinstance(native, str) or not SESSION_ID.fullmatch(native):
                continue
            if isinstance(head, dict) and head.get("kind") == "subagent":
                continue
            session_id = named.get(native, native)
            key = "gemini/" + path.relative_to(root / "tmp").as_posix()
            found.append(
                Source(
                    path,
                    key,
                    session_id,
                    "main",
                    None,
                    "gemini",
                    native if session_id != native else None,
                    cwd=cwd,
                    # It names no entry point; without one the hub takes a session for a script's.
                    facts={"entrypoint": "cli"},
                )
            )
    return found


def discover_copilot(paths: Paths) -> list[Source]:
    root = paths.copilot
    if root is None or not (root / "session-state").is_dir():
        return []
    named = acp_ids(paths, "copilot")
    found = []
    for folder in sorted((root / "session-state").iterdir()):
        if folder.is_symlink() or not SESSION_ID.fullmatch(folder.name):
            continue
        path = folder / "events.jsonl"
        if not _within(root, path):
            continue
        session_id = named.get(folder.name, folder.name)
        key = "copilot/" + folder.name + "/events.jsonl"
        native = folder.name if session_id != folder.name else None
        found.append(Source(path, key, session_id, "main", None, "copilot", native))
    return found


def session_uuid(agent: str, native: str) -> str:
    """The id the hub takes for a session: the agent's own when it is a UUID, else always the
    same one made from it."""
    if SESSION_ID.fullmatch(native):
        return native
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{agent}:{native}"))


def _item_lines(items: list[dict[str, Any]]) -> bytes:
    lines = (json.dumps(item, ensure_ascii=True, sort_keys=True) + "\n" for item in items)
    return "".join(lines).encode("ascii")


def _dashed(path: str) -> str:
    return re.sub(r"[^A-Za-z0-9]+", "-", path).strip("-")


# The folder behind each name Cursor gives a project, found once per run of this program.
_CURSOR_FOLDERS: dict[str, str | None] = {}


def cursor_folder(project: str) -> str | None:
    """The folder a Cursor project's name stands for. The name is its path with dashes, which
    says nothing of what the dashes were: the folders that exist are walked down, and the one
    whose own path reads the same is the answer."""
    if project in _CURSOR_FOLDERS:
        return _CURSOR_FOLDERS[project]
    wanted = project.lower()
    drive = re.match(r"([A-Za-z])-", project) if os.name == "nt" else None
    places = [Path(f"{drive.group(1)}:\\")] if drive else [Path("/")]
    if wanted.startswith(_dashed(str(Path.home())).lower() + "-"):
        places = [Path.home()]
    found = None
    for _ in range(40):
        deeper = []
        for place in places:
            try:
                children = [child for child in place.iterdir() if child.is_dir()]
            except OSError:
                continue
            for child in children:
                name = _dashed(str(child)).lower()
                if name == wanted:
                    found = str(child)
                elif wanted.startswith(name + "-") and name != _dashed(str(place)).lower():
                    deeper.append(child)
        if found or not deeper:
            break
        places = deeper[:50]
    _CURSOR_FOLDERS[project] = found
    return found


def _cursor_prompt(text: str) -> str:
    """What the user typed in a user line, without what Cursor puts around it."""
    typed = _CURSOR_QUERY.findall(text)
    return "\n".join(typed) if typed else strip_framing(text)


def cursor_items(path: Path) -> bytes:
    """A Cursor transcript as one line per prompt, reply and tool call."""
    items: list[dict[str, Any]] = []
    with path.open("rb") as fh:
        for number, raw in enumerate(fh, 1):
            if not raw.endswith(b"\n"):
                break
            entry = parse(raw)
            role = entry.get("role") if isinstance(entry, dict) else None
            if role not in ("user", "assistant"):
                continue
            body = entry.get("message")
            content = body.get("content") if isinstance(body, dict) else None
            blocks = content if isinstance(content, list) else [content]
            if role == "user":
                text = _cursor_prompt(_parts_text(content))
                if text.strip():
                    items.append({"k": "prompt", "text": text})
                continue
            for place, block in enumerate(blocks[:200]):
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    name = str(block.get("name") or "tool")
                    given = block.get("input")
                    if isinstance(given, str):
                        patched = _PATCH_FILE.search(given)
                        given = {"file_path": patched.group(1).strip()} if patched else {}
                    shown = _tool_input(given, name)
                    items.append({"k": "tool", "id": f"{number}-{place}", "name": name, **shown})
                elif _parts_text(block).strip():
                    items.append({"k": "text", "id": str(number), "text": _parts_text(block)})
    return _item_lines(items)


def _stamp_cursor(source: Source) -> None:
    source.stamp = source.path.stat().st_mtime
    source.facts["written_at"] = _iso_ms(source.stamp)


def discover_cursor(paths: Paths) -> list[Source]:
    root = paths.cursor
    if root is None or not (root / "projects").is_dir():
        return []
    named, state = acp_ids(paths, "cursor"), read_json(paths.home / "acp-sessions.json", {})
    found = []
    for folder in sorted((root / "projects").glob("*/agent-transcripts")):
        project = folder.parent
        if folder.is_symlink() or project.is_symlink():
            continue
        # A sub-agent's transcript sits deeper: it is its parent's work.
        for path in sorted([*folder.glob("*.jsonl"), *folder.glob("*/*.jsonl")]):
            if path.parent != folder and path.parent.name != path.stem:
                continue
            if not _within(root, path) or path.stat().st_size > MAX_TRANSCRIPT_BYTES:
                continue
            native, stamp = path.stem, path.stat().st_mtime
            session_id = named.get(native) or session_uuid("cursor", native)
            known = state.get(session_id) if isinstance(state, dict) else None
            cwd = known.get("cwd") if isinstance(known, dict) else None
            found.append(
                Source(
                    path,
                    "cursor/" + path.relative_to(root / "projects").as_posix(),
                    session_id,
                    "main",
                    None,
                    "cursor",
                    native if session_id != native and SESSION_ID.fullmatch(native) else None,
                    cwd=cwd or cursor_folder(project.name),
                    load=lambda path=path: cursor_items(path),
                    stamp=stamp,
                    facts={"entrypoint": "cli", "written_at": _iso_ms(stamp)},
                )
            )
    return found


def _opencode_json(raw: Any) -> dict[str, Any]:
    value = parse(raw.encode("utf-8", "replace")) if isinstance(raw, str) else None
    return value if isinstance(value, dict) else {}


def _opencode_message(message: dict[str, Any]) -> dict[str, Any]:
    """What is used of a message: it may hold a whole diff beside."""
    return {
        name: message[name]
        for name in ("role", "time", "error", "finish", "tokens", "modelID")
        if message.get(name)
    }


def _opencode_part(part: dict[str, Any]) -> dict[str, Any] | None:
    """What is used of a message's part, None when nothing is: a tool's output, a file or a
    reasoning may be megabytes."""
    if part.get("type") == "text":
        used = {name: part[name] for name in ("synthetic", "ignored") if part.get(name)}
        return {"type": "text", "text": "" if used else str(part.get("text") or ""), **used}
    if part.get("type") != "tool":
        return None
    name = str(part.get("tool") or "tool")
    state = part.get("state") if isinstance(part.get("state"), dict) else {}
    return {
        "type": "tool",
        "tool": name,
        "callID": part.get("callID"),
        "state": {
            "status": state.get("status"),
            "input": {
                key: value[:MAX_TOOL_INPUT]
                for key, value in _tool_input(state.get("input"), name).items()
            },
        },
    }


class _Kept:
    """The parts kept of a session as they are read, up to a transcript's size."""

    def __init__(self) -> None:
        self.size = 0
        self.parts: dict[str, list[dict[str, Any]]] = {}

    def add(self, message_id: str, raw: dict[str, Any]) -> None:
        part = _opencode_part(raw)
        if part is None:
            return
        self.size += len(part.get("text", "")) + 200
        if self.size > MAX_TRANSCRIPT_BYTES:
            raise ValueError("an OpenCode session too large to be read")
        self.parts.setdefault(message_id, []).append(part)


def _opencode_settled(message: dict[str, Any]) -> bool:
    """Whether a message will not change any more: a prompt, or an answer that ended."""
    if message.get("role") == "user":
        return True
    times = message.get("time")
    return bool(message.get("error")) or (isinstance(times, dict) and bool(times.get("completed")))


def opencode_items(messages: list[tuple[str, dict[str, Any], list[dict[str, Any]]]]) -> bytes:
    """An OpenCode session's messages (id, message, parts) as one line per prompt, reply, tool
    call, its end and each answer's tokens, up to the first message still being written."""
    items: list[dict[str, Any]] = []
    for place, (message_id, message, parts) in enumerate(messages):
        if place == len(messages) - 1 and not _opencode_settled(message):
            break
        role, times = message.get("role"), message.get("time")
        created = times.get("created") if isinstance(times, dict) else None
        at = _iso_ms(created / 1000) if _finite(created) and 0 < created < 4e12 else None
        texts = [
            str(part.get("text") or "")
            for part in parts
            if part.get("type") == "text" and not part.get("synthetic") and not part.get("ignored")
        ]
        if role == "user":
            text = "\n".join(t for t in texts if t.strip())
            if text:
                items.append({"k": "prompt", "text": text, "ts": at})
            continue
        if role != "assistant":
            continue
        for part in parts:
            if part.get("type") == "text" and not part.get("synthetic"):
                if str(part.get("text") or "").strip():
                    text = str(part["text"])
                    items.append({"k": "text", "id": message_id, "text": text, "ts": at})
            elif part.get("type") == "tool":
                name = str(part.get("tool") or "tool")
                state = part.get("state") if isinstance(part.get("state"), dict) else {}
                call = str(part.get("callID") or f"{message_id}-{len(items)}")
                shown = _tool_input(state.get("input"), name)
                items.append({"k": "tool", "id": call, "name": name, "ts": at, **shown})
                if state.get("status") in ("completed", "error"):
                    ok = state["status"] == "completed"
                    items.append({"k": "result", "id": call, "ok": ok, "ts": at})
        tokens = message.get("tokens") if isinstance(message.get("tokens"), dict) else {}
        cache = tokens.get("cache") if isinstance(tokens.get("cache"), dict) else {}
        counts = {
            "input": _tokens(tokens.get("input")),
            "output": _tokens(tokens.get("output")) + _tokens(tokens.get("reasoning")),
            "cache_read": _tokens(cache.get("read")),
            "cache_write": _tokens(cache.get("write")),
        }
        if any(counts.values()):
            model = message.get("modelID")
            items.append({"k": "usage", "id": message_id, "model": model, "ts": at, **counts})
    return _item_lines(items)


def _opencode_open(database: Path) -> Any:
    """The database, read only. One whose program is closed may have no ``-shm`` file, which a
    read-only connection cannot make: with nothing left in its log it is read as it is."""
    import sqlite3

    uri = database.resolve().as_uri()
    try:
        connection = sqlite3.connect(f"{uri}?mode=ro", uri=True, timeout=2)
        connection.execute("SELECT 1 FROM session LIMIT 1").fetchone()
        return connection
    except sqlite3.OperationalError:
        log_file = database.with_name(database.name + "-wal")
        if log_file.exists() and log_file.stat().st_size:
            raise
        return sqlite3.connect(f"{uri}?mode=ro&immutable=1", uri=True, timeout=2)


def _opencode_stored(database: Path, native: str) -> bytes:
    with contextlib.closing(_opencode_open(database)) as db:
        kept = _Kept()
        rows = db.execute(
            "SELECT message_id, data FROM part WHERE session_id = ? ORDER BY id", (native,)
        )
        for message_id, data in rows:
            kept.add(message_id, _opencode_json(data))
        return opencode_items(
            [
                (
                    message_id,
                    _opencode_message(_opencode_json(data)),
                    kept.parts.get(message_id, []),
                )
                for message_id, data in db.execute(
                    "SELECT id, data FROM message WHERE session_id = ? ORDER BY time_created, id",
                    (native,),
                )
            ]
        )


def _opencode_filed(storage: Path, native: str) -> bytes:
    messages, kept = [], _Kept()
    for path in (storage / "message" / native).glob("*.json"):
        message = read_json(path, None)
        if isinstance(message, dict):
            for file in sorted((storage / "part" / path.stem).glob("*.json")):
                part = read_json(file, None)
                if isinstance(part, dict):
                    kept.add(path.stem, part)
            messages.append((path.stem, _opencode_message(message), kept.parts.get(path.stem, [])))

    def created(message: dict[str, Any]) -> float:
        times = message.get("time")
        at = times.get("created") if isinstance(times, dict) else None
        return float(at) if _finite(at) else 0.0

    return opencode_items(sorted(messages, key=lambda m: (created(m[1]), m[0])))


def _headless(rights: Any) -> bool:
    """Whether ``opencode run`` made the session: it refuses, for the whole of it, what would
    need somebody to answer."""
    rules = parse(rights.encode("utf-8", "replace")) if isinstance(rights, str) else rights
    denied = {
        rule.get("permission")
        for rule in (rules if isinstance(rules, list) else [])
        if isinstance(rule, dict) and rule.get("action") == "deny" and rule.get("pattern") == "*"
    }
    return {"question", "plan_enter", "plan_exit"} <= denied


def _opencode_sessions(root: Path) -> list[tuple[str, dict[str, Any], float, Any, Path]]:
    """Each session of the user's own (never a sub-agent's): its id, its facts, when it last
    changed, what gives its lines and the file it is in."""
    database = root / "opencode.db"
    if _within(root, database):
        with contextlib.closing(_opencode_open(database)) as db:
            # Not in the first releases that had a database.
            columns = {row[1] for row in db.execute("PRAGMA table_info(session)")}
            rights = "s.permission" if "permission" in columns else "NULL"
            rows = db.execute(
                f"SELECT s.id, s.directory, s.title, s.version, {rights}, MAX(m.time_updated) "  # noqa: S608 (one of the two words above)
                "FROM session s JOIN message m ON m.session_id = s.id "
                "WHERE s.parent_id IS NULL GROUP BY s.id"
            ).fetchall()
        return [
            (
                native,
                {"cwd": cwd, "title": title, "version": version, "headless": _headless(rights)},
                (changed or 0) / 1000,
                lambda native=native: _opencode_stored(database, native),
                database,
            )
            for native, cwd, title, version, rights, changed in rows
        ]
    found = []
    storage = root / "storage"
    for path in storage.glob("session/*/*.json"):
        facts = read_json(path, None) if _within(root, path) else None
        if not isinstance(facts, dict) or facts.get("parentID"):
            continue
        messages = [m.stat().st_mtime for m in (storage / "message" / path.stem).glob("*.json")]
        if messages:
            load = lambda native=path.stem: _opencode_filed(storage, native)  # noqa: E731
            facts = {
                "cwd": facts.get("directory"),
                "title": facts.get("title"),
                "version": facts.get("version"),
                "headless": _headless(facts.get("permission")),
            }
            found.append((path.stem, facts, max(messages), load, path))
    return found


def discover_opencode(paths: Paths, unread: dict[str, str] | None = None) -> list[Source]:
    """``unread`` takes why its sessions could not be read, when they could not."""
    root = paths.opencode
    if root is None or not root.is_dir():
        return []
    named = acp_ids(paths, "opencode")
    try:
        sessions = _opencode_sessions(root)
    except Exception as error:  # noqa: BLE001 (another agent's database: never in the way)
        if unread is not None:
            unread["opencode"] = f"{type(error).__name__}: {error}"
        return []
    found = []
    for native, known, changed, load, path in sessions:
        # A script's own run, as ``codex exec`` is; one the app started is not.
        scripted = known["headless"] and native not in named
        facts = {"entrypoint": "opencode-run" if scripted else "cli"}
        for name, value in (("cwd", known["cwd"]), ("version", known["version"])):
            if isinstance(value, str) and value:
                facts[name] = value
        title = known["title"]
        # Before it names a session, OpenCode calls it "New session - <the time>".
        if isinstance(title, str) and title.strip() and not title.startswith("New session - "):
            facts["ai_title"] = clean_line(title, TITLE_LIMIT)
        session_id = named.get(native) or session_uuid("opencode", native)
        found.append(
            Source(
                path,
                f"opencode/{native}",
                session_id,
                "main",
                None,
                "opencode",
                load=load,
                stamp=changed,
                facts=facts,
            )
        )
    return found


def discover_own_transcripts(paths: Paths) -> list[Source]:
    """The sessions the runner drove and wrote down itself (``acp-transcripts/<session>.jsonl``)."""
    state = read_json(paths.home / "acp-sessions.json", {})
    found = []
    for path in sorted((paths.home / OWN_TRANSCRIPTS).glob("*.jsonl")):
        known = state.get(path.stem) if isinstance(state, dict) else None
        agent = known.get("agent") if isinstance(known, dict) else None
        if SESSION_ID.fullmatch(path.stem) and agent in ITEM_AGENTS:
            cwd = known.get("cwd") if isinstance(known.get("cwd"), str) else None
            facts = {"entrypoint": "cli"}
            found.append(
                Source(
                    path, f"acp/{path.name}", path.stem, "main", None, agent, cwd=cwd, facts=facts
                )
            )
    return found


def _first_prompt(source: Source) -> tuple[str, float] | None:
    """A session's first prompt and when it was typed (0 when its line does not say); None when
    it does not start with one."""
    try:
        with source.open() as fh:
            entry = parse(fh.readline())
    except (OSError, ValueError):
        return None
    if not isinstance(entry, dict) or entry.get("k") != "prompt":
        return None
    return " ".join(str(entry.get("text") or "").split()), _epoch(entry.get("ts")) or 0.0


def _epoch(stamp: Any) -> float | None:
    if not isinstance(stamp, str) or not _INSTANT.fullmatch(stamp):
        return None
    # Python 3.9 and 3.10 read three or six digits of a second only.
    text = re.sub(r"\.([0-9]+)", lambda m: "." + m.group(1)[:6].ljust(6, "0"), stamp)
    try:
        return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def _once_each(
    natives: list[Source], written: list[Source], streams: dict[str, Any]
) -> list[Source]:
    """The agents' own transcripts, and what the runner wrote only for the sessions that have
    none. What was sent first stays the source of a session: another one's lines would not
    follow. Cursor's CLI does not say that the id it gives through the protocol is its
    transcript's, so one of the same folder that starts with the same words is the same session."""

    def sent(source: Source) -> bool:
        record = streams.get(source.key)
        return isinstance(record, dict) and bool(record.get("sent"))

    if not written:
        return natives
    by_id = {source.session_id: source for source in natives}
    kept_written, dropped = [], set()
    for source in written:
        native = by_id.get(source.session_id)
        if native is not None and (sent(native) or not sent(source)):
            continue
        kept_written.append(source)
        if native is not None:
            dropped.add(native.key)
    starts: dict[tuple[str | None, str], float] = {}
    for source in kept_written:
        first = _first_prompt(source) if source.kind == "cursor" else None
        if first is not None:
            starts[(source.cwd, first[0])] = first[1]
    oldest = min(starts.values(), default=0.0)
    for source in natives if starts else []:
        if source.kind != "cursor" or source.key in dropped or sent(source):
            continue
        first = _first_prompt(source) if source.mtime() >= oldest else None
        began = starts.get((source.cwd, first[0])) if first is not None else None
        if began is not None and source.mtime() >= began:
            dropped.add(source.key)
    return [source for source in natives if source.key not in dropped] + kept_written


def discover_acp_agents(
    paths: Paths, streams: dict[str, Any] | None = None, unread: dict[str, str] | None = None
) -> tuple[list[Source], list[str]]:
    """The sources of the agents above, each session once, and the key prefixes whose folder is
    there and was read (a record of a transcript is dropped only when its agent's folder no
    longer lists it). ``unread``: why, for an agent whose sessions could not be."""
    unread = {} if unread is None else unread
    places = (
        ("gemini/", paths.gemini),
        ("copilot/", paths.copilot),
        ("cursor/", paths.cursor),
        ("opencode/", paths.opencode),
        ("acp/", paths.home / OWN_TRANSCRIPTS),
    )
    natives = discover_cursor(paths) + discover_opencode(paths, unread)
    present = [
        prefix
        for prefix, root in places
        if root is not None and root.is_dir() and prefix[:-1] not in unread
    ]
    written = _own_known(discover_own_transcripts(paths), streams or {}, unread)
    items = _once_each(natives, written, streams or {})
    return discover_gemini(paths) + discover_copilot(paths) + items, present


def _own_known(
    written: list[Source], streams: dict[str, Any], unread: dict[str, str]
) -> list[Source]:
    """What the runner wrote, but for an agent whose own sessions could not be read just now:
    it may well have the session, so only one already sent from here stays."""
    return [s for s in written if s.kind not in unread or (streams.get(s.key) or {}).get("sent")]


CURATION = "kb-curation-"


def _left_out(source: Source) -> bool:
    """A session of claude-code-kit's knowledge base curator, which runs an agent on its own in
    a folder made for it: nobody's session."""
    cwd = source.cwd or source.facts.get("cwd")
    if not isinstance(cwd, str) and source.kind == "codex":
        cwd = codex_meta(source.path).get("cwd")
    elif not isinstance(cwd, str) and source.kind == "copilot":
        head = _first_line(source.path)
        data = head.get("data") if isinstance(head, dict) else None
        context = data.get("context") if isinstance(data, dict) else None
        cwd = context.get("cwd") if isinstance(context, dict) else None
    elif source.kind == "claude" and f"-{CURATION}" in source.key:
        with contextlib.suppress(OSError), source.path.open("rb") as fh:
            heads = (parse(fh.readline(SCAN_LIMIT)) for _ in range(20))
            cwd = next((h["cwd"] for h in heads if isinstance(h, dict) and h.get("cwd")), None)
    if isinstance(cwd, str):
        return re.split(r"[\\/]", cwd.rstrip("\\/"))[-1].startswith(CURATION)
    # Cursor names a project's folder by its path, in dashes: all there is once it is gone.
    return source.kind == "cursor" and f"-{CURATION}" in source.key


def _parts_text(content: Any, depth: int = 0) -> str:
    """The text of a Gemini ``PartListUnion``: a string, a part with ``text``, or a list."""
    if depth > 3:
        return ""
    if isinstance(content, str):
        return content
    if isinstance(content, dict):
        text = content.get("text")
        return text if isinstance(text, str) else ""
    if isinstance(content, list):
        return "\n".join(t for t in (_parts_text(p, depth + 1) for p in content[:50]) if t)
    return ""


def _listed_once(ctx: dict[str, Any], key: str) -> bool:
    """Whether ``key`` was already listed; marks it when not (bounded, oldest forgotten)."""
    seen = ctx.get("seen")
    if not isinstance(seen, list):
        seen = ctx["seen"] = []
    if key in seen:
        return True
    seen.append(key)
    del seen[:-MAX_SEEN]
    return False


def _tool_input(arguments: Any, name: str) -> dict[str, Any]:
    """A tool call's input as the apps' labels read it, from the arguments' own names: a
    command, a file path, else the tool's name."""
    args = arguments if isinstance(arguments, dict) else {}
    command = args.get("command")
    if isinstance(command, str) and command.strip():
        return {"command": command}
    for key in ("file_path", "absolute_path", "path", "filePath"):
        if isinstance(args.get(key), str) and args[key].strip():
            return {"file_path": args[key]}
    return {"description": name}


def _prompt_message(
    text: str, ctx: dict[str, Any], meta: dict[str, Any], origin: str = "human"
) -> dict[str, Any] | None:
    if not text.strip():
        return None
    if not ctx.get("prompted"):
        ctx["prompted"] = True
        meta["scripted_hint"] = False
        meta["first_prompt"] = clean_line(text, TITLE_LIMIT)
    meta["last_prompt"] = clean_line(text, MAX_LAST_PROMPT)
    return {"role": "user", "kind": "prompt", "text": clean(text), "origin": origin}


def _gemini_typed(entry: dict[str, Any]) -> str:
    """What the user typed in a ``user`` record: not the ``<session_context>`` Gemini CLI opens
    each session with, and nothing for a tool's answer, which is written as one too."""
    shown = entry.get("displayContent")
    return strip_framing(_parts_text(shown if shown else entry.get("content")))


def convert_gemini(
    entry: Any, line: int, ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool = False
) -> dict[str, Any] | None:
    """One Gemini record as at most one message: the session's own facts are folded into
    meta; a message record is listed once however often it is written again (its text first,
    then each tool call, then each call's end, one for each line it comes in)."""
    if not isinstance(entry, dict) or meta.get("gemini_skip"):
        return None
    if isinstance(entry.get("sessionId"), str) and isinstance(entry.get("projectHash"), str):
        if entry.get("kind") == "subagent":
            meta["gemini_skip"] = True
        summary = entry.get("summary")
        if isinstance(summary, str) and summary.strip():
            meta["ai_title"] = clean_line(summary, TITLE_LIMIT)
        return None
    message_id, kind = entry.get("id"), entry.get("type")
    if not isinstance(message_id, str) or not isinstance(kind, str) or "$patch" in entry:
        return None
    stamp = entry.get("timestamp")
    base = {"line": line, "uuid": None, "ts": stamp if isinstance(stamp, str) else None}
    if kind == "user":
        text = _gemini_typed(entry)
        if _listed_once(ctx, f"t:{message_id}"):
            return None
        found = _prompt_message(text, ctx, meta)
        return {**base, **found} if found else None
    if kind != "gemini":
        return None
    model = entry.get("model")
    if isinstance(model, str) and _MODEL_ID.fullmatch(model):
        meta["model"] = model
    text = _parts_text(entry.get("content"))
    if text.strip() and not _listed_once(ctx, f"t:{message_id}"):
        return {
            **base,
            "role": "assistant",
            "kind": "text",
            "text": clean(text),
            "message_id": f"gemini-{message_id}",
            "block": 0,
        }
    calls = entry.get("toolCalls")
    for call in calls[:50] if isinstance(calls, list) else []:
        call_id = call.get("id") if isinstance(call, dict) else None
        if not isinstance(call_id, str) or not call_id:
            continue
        name = str(call.get("displayName") or call.get("name") or "tool")
        if not _listed_once(ctx, f"c:{call_id}"):
            shown = clean_line(name, 100) or "tool"
            return {
                **base,
                "role": "assistant",
                "kind": "tool",
                "tool": {
                    "id": call_id,
                    "name": shown,
                    "label": _label(_tool_input(call.get("args"), shown)),
                },
                "message_id": f"gemini-{message_id}",
                "block": 0,
            }
        status = call.get("status")
        if status in ("success", "error", "cancelled") and not _listed_once(ctx, f"r:{call_id}"):
            return {
                **base,
                "role": "tool",
                "kind": "result",
                "tool_use_id": call_id,
                "ok": status == "success",
            }
    return None


def convert_copilot(
    entry: Any, line: int, ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool = False
) -> dict[str, Any] | None:
    """One Copilot event as at most one message; the session's facts go into meta. A
    sub-agent's event (it names an ``agentId``) is part of its parent's work, not listed."""
    if not isinstance(entry, dict) or not isinstance(entry.get("type"), str):
        return None
    data = entry.get("data")
    data = data if isinstance(data, dict) else {}
    kind = entry["type"]
    if kind == "session.start":
        context = data.get("context")
        context = context if isinstance(context, dict) else {}
        for key, name in (("cwd", "cwd"),):
            if isinstance(context.get(key), str) and context[key]:
                meta[name] = context[key]
        branch = context.get("branch")
        if isinstance(branch, str) and branch:
            meta["branch"] = branch
            _fold_branch(branch, meta)
        if isinstance(data.get("copilotVersion"), str):
            meta["version"] = data["copilotVersion"]
        meta["entrypoint"] = "cli"
        return None
    if kind == "session.context_changed":
        if isinstance(data.get("cwd"), str) and data["cwd"]:
            meta["cwd"] = data["cwd"]
        if isinstance(data.get("branch"), str) and data["branch"]:
            meta["branch"] = data["branch"]
            _fold_branch(data["branch"], meta)
        return None
    if kind == "session.title_changed":
        title = data.get("title")
        if isinstance(title, str) and title.strip():
            meta["ai_title"] = clean_line(title, TITLE_LIMIT)
        return None
    if entry.get("agentId") or entry.get("ephemeral") is True:
        return None
    stamp = entry.get("timestamp")
    base = {"line": line, "uuid": None, "ts": stamp if isinstance(stamp, str) else None}
    content = data.get("content")
    if kind == "user.message" and isinstance(content, str):
        origin = "system" if data.get("isAutopilotContinuation") is True else "human"
        found = _prompt_message(content, ctx, meta, origin)
        return {**base, **found} if found else None
    if kind == "assistant.message":
        model = data.get("model")
        if isinstance(model, str) and _MODEL_ID.fullmatch(model):
            meta["model"] = model
        if isinstance(content, str) and content.strip():
            return {
                **base,
                "role": "assistant",
                "kind": "text",
                "text": clean(content),
                "message_id": f"copilot-{line}",
                "block": 0,
            }
        return None
    call_id = data.get("toolCallId")
    if not isinstance(call_id, str) or not call_id:
        return None
    if kind == "tool.execution_start":
        name = clean_line(str(data.get("toolTitle") or data.get("toolName") or "tool"), 100)
        return {
            **base,
            "role": "assistant",
            "kind": "tool",
            "tool": {
                "id": call_id,
                "name": clean_line(str(data.get("toolName") or "tool"), 100) or "tool",
                "label": _label(_tool_input(data.get("arguments"), name or "tool")),
            },
            "message_id": f"copilot-{line}",
            "block": 0,
        }
    if kind == "tool.execution_complete":
        return {
            **base,
            "role": "tool",
            "kind": "result",
            "tool_use_id": call_id,
            "ok": data.get("success") is True,
        }
    return None


def convert_item(
    entry: Any, line: int, ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool = False
) -> dict[str, Any] | None:
    """One of our own lines (``cursor_items``, ``opencode_items``, the runner's) as a message."""
    if not isinstance(entry, dict):
        return None
    kind, item_id = entry.get("k"), str(entry.get("id") or line)
    base = {"line": line, "uuid": None, "ts": entry.get("ts") or meta.get("written_at")}
    if kind == "prompt":
        found = _prompt_message(str(entry.get("text") or ""), ctx, meta)
        return {**base, **found} if found else None
    if kind == "text":
        return {
            **base,
            "role": "assistant",
            "kind": "text",
            "text": clean(entry.get("text")),
            "message_id": f"item-{line}",
            "block": 0,
        }
    if kind == "tool":
        name = clean_line(str(entry.get("name") or "tool"), 100) or "tool"
        shown = {k: entry[k] for k in ("command", "file_path", "description") if k in entry}
        return {
            **base,
            "role": "assistant",
            "kind": "tool",
            "tool": {"id": _item_id(item_id), "name": name, "label": _label(shown)},
            "message_id": f"item-{line}",
            "block": 0,
        }
    if kind == "result":
        return {
            **base,
            "role": "tool",
            "kind": "result",
            "tool_use_id": _item_id(item_id),
            "ok": entry.get("ok") is True,
        }
    return None


def _item_id(value: str) -> str:
    """A tool call's id as the hub takes one (visible ASCII, 200 characters)."""
    if _RESPONSE_ID.fullmatch(value):
        return value
    return hashlib.sha256(value.encode("utf-8", "replace")).hexdigest()[:40]


_CONVERTERS: dict[str, Callable[..., dict[str, Any] | None]] = {
    "gemini": convert_gemini,
    "copilot": convert_copilot,
    "cursor": convert_item,
    "opencode": convert_item,
}


def _usage(
    line: int, key: str, model: Any, at: Any, counts: dict[str, int]
) -> dict[str, Any] | None:
    if not any(counts.values()) or not _RESPONSE_ID.fullmatch(key):
        return None
    model = model if isinstance(model, str) and _MODEL_ID.fullmatch(model) else None
    found = {"line": line, "id": key, "model": model, "cache_write_1h": 0, **counts}
    if isinstance(at, str) and _INSTANT.fullmatch(at):
        found["at"] = at
    return found


def _apart(given: Any, read: Any, written: Any, output: int) -> dict[str, int]:
    """Counts whose input holds what the cache gave and took, with those moved apart."""
    given, read, written = _tokens(given), _tokens(read), _tokens(written)
    rest = max(given - read - written, 0)
    return {"input": rest, "output": output, "cache_read": read, "cache_write": written}


def count_gemini_usage(entry: Any, line: int) -> dict[str, Any] | None:
    """A Gemini reply's tokens (``tokens``), under its message's id: written again with the
    message, they count once on the hub. What it thought counts as output, as it is billed."""
    tokens = entry.get("tokens") if isinstance(entry, dict) else None
    if not isinstance(tokens, dict) or not isinstance(entry.get("id"), str):
        return None
    output = _tokens(tokens.get("output")) + _tokens(tokens.get("thoughts"))
    given = _tokens(tokens.get("input")) + _tokens(tokens.get("tool"))
    counts = _apart(given, tokens.get("cached"), 0, output)
    return _usage(line, f"gemini-{entry['id']}", entry.get("model"), entry.get("timestamp"), counts)


def count_copilot_usage(entry: Any, line: int, meta: dict[str, Any]) -> list[dict[str, Any]]:
    """Copilot's tokens: one ``session.usage_record`` per request, or, in the releases that
    write none, the totals of ``session.shutdown`` per model. Those grow each time the session
    is taken up again, so they keep one id per model and the hub keeps the largest."""
    data = entry.get("data") if isinstance(entry, dict) else None
    if not isinstance(data, dict):
        return []
    at = entry.get("timestamp")

    def counted(usage: Any, key: str, model: Any) -> dict[str, Any] | None:
        if not isinstance(usage, dict):
            return None
        read, written = usage.get("cacheReadTokens"), usage.get("cacheWriteTokens")
        output = _tokens(usage.get("outputTokens"))
        return _usage(line, key, model, at, _apart(usage.get("inputTokens"), read, written, output))

    if entry.get("type") == "session.usage_record":
        meta["copilot_records"] = True
        usage = data.get("usage")
        model = usage.get("model") if isinstance(usage, dict) else None
        found = [counted(usage, f"copilot-{line}", model)]
    elif entry.get("type") == "session.shutdown" and not meta.get("copilot_records"):
        totals = data.get("modelMetrics")
        found = [
            counted(metrics.get("usage"), f"copilot-total-{model}", model)
            for model, metrics in (totals.items() if isinstance(totals, dict) else [])
            if isinstance(metrics, dict)
        ]
    else:
        found = []
    return [usage for usage in found if usage]


def converter(source: Source) -> Callable[..., dict[str, Any] | None]:
    """The adapter that reads the source's lines."""
    if source.kind in _CONVERTERS:
        return _CONVERTERS[source.kind]
    return convert_codex if source.kind == "codex" else convert


def _counts(
    source: Source, entry: Any, line: int, meta: dict[str, Any]
) -> tuple[list[dict[str, Any]], dict[str, Any] | None]:
    """A line's tokens and edit lines, by the source's adapter."""
    edit = None
    if source.kind == "codex":
        usage = count_codex_usage(entry, line, meta)
    elif source.kind == "gemini":
        usage = count_gemini_usage(entry, line)
    elif source.kind == "copilot":
        return count_copilot_usage(entry, line, meta), None
    elif source.kind in ITEM_AGENTS:
        usage = None
        if isinstance(entry, dict) and entry.get("k") == "usage":
            counts = {name: _tokens(entry.get(name)) for name, _ in _USAGE_FIELDS}
            key = f"item-{_item_id(str(entry.get('id')))}"
            usage = _usage(line, key, entry.get("model"), entry.get("ts"), counts)
    else:
        usage, edit = count_usage(entry, line), count_edit(entry, line)
    return [usage] if usage else [], edit


def _wrapper_like(text: str, found: re.Match, line: int) -> bool:
    """An unknown element opened as Claude Code opens its wrappers: no attribute, at the
    start of its line (which starts at ``line``)."""
    if found.group(0) != f"<{found.group(1)}>":
        return False
    return _LINE_INDENT.match(text, line).end() == found.start()


def strip_framing(text: str, cut: bool = False) -> str:
    """The text without Claude Code's framing elements: the known ones, and any other
    element named with a hyphen or an underscore that opens as they do (no attribute, at
    the start of a line), but the command tags. Left open, a command's output takes the
    rest of the text with it; another known tag does when nothing typed comes before it,
    and any such tag does when the text was cut (its closing tag may be past the cut). An
    unknown tag left open is typed text (`<app-root> does not render`)."""
    parts: list[str] = []
    typed = False
    pos = 0
    # Every closing tag's place, read once: looking each one up stays linear however many
    # different tags the text opens.
    closes: dict[str, list[int]] = {}
    for found in _FRAMING_CLOSE.finditer(text):
        closes.setdefault(found.group(1), []).append(found.start())
    line = 0
    while True:
        found = _FRAMING_OPEN.search(text, pos)
        if not found:
            parts.append(text[pos:])
            break
        before = text[pos : found.start()]
        parts.append(before)
        typed = typed or bool(before.strip())
        line = max(line, text.rfind("\n", pos, found.start()) + 1)
        name = found.group(1)
        if name in COMMAND_TAGS:
            parts.append(found.group(0))
            pos = found.end()
            continue
        known = name in FRAMING_TAGS
        if not known and not _wrapper_like(text, found, line):
            # Markup the user typed (`<app-nav [items]="x">`, `<router-outlet>` mid-line).
            parts.append(found.group(0))
            typed = True
            pos = found.end()
            continue
        places = closes.get(name, [])
        after = bisect.bisect_left(places, found.end())
        if after < len(places):
            # A command's output may print its own closing tag (`!grep -r bash-stdout`): it
            # ends at the last one, so nothing it printed is taken for typed text.
            last = places[-1] if name in OUTPUT_TAGS else places[after]
            if _LINEUP_MARKERS.fullmatch(name):
                parts.append(text[found.end() : last].strip("\n"))
                typed = True
            pos = last + len(name) + 3
            continue
        if cut or name in OUTPUT_TAGS or (known and not typed):
            break
        parts.append(found.group(0))
        pos = found.end()
    stripped = "".join(parts)
    return stripped if stripped == text else stripped.strip()


def _inside(text: str, tag: str, cut: bool) -> str | None:
    """What the first <tag>…</tag> holds, stripped; None when the tag is missing or never
    closed, unless the text was cut: the tag then holds the rest."""
    start = text.find(f"<{tag}>")
    if start < 0:
        return None
    start += len(tag) + 2
    end = text.find(f"</{tag}>", start)
    if end < 0:
        return text[start:].strip() if cut else None
    return text[start:end].strip()


def _command(text: str, lead: str, who: str, cut: bool) -> dict[str, Any] | None:
    """A slash command or a `!` shell input; {} for Claude Code's tags with nothing in
    them; None when the tags do not make one (a typed prompt about them)."""
    if lead in ("command-name", "command-message"):
        name = _inside(text, "command-name", cut=False)
        if not name:
            return None if name is None else {}
        args = _inside(text, "command-args", cut)
        command = name if name.startswith("/") else f"/{name}"
        if args:
            command = f"{command} {args}"
        return {"role": "user", "kind": "command", "text": clean(command), "origin": who}
    shell = _inside(text, "bash-input", cut)
    if not shell:
        return None if shell is None else {}
    return {"role": "user", "kind": "shell", "text": clean(shell), "origin": who}


# The runner's mark on the transcript lines of a shell command the Lineup app sent.
SHELL_MARK = "lineup"
_OUT_OPEN, _OUT_SPLIT, _OUT_CLOSE = "<bash-stdout>", "</bash-stdout><bash-stderr>", "</bash-stderr>"


def shell_output(entry: dict[str, Any], content: str) -> dict[str, Any] | None:
    """The output of a shell command the Lineup app sent, as the runner wrote it into the
    transcript (API §8.4): stdout then stderr, redacted, and whether it exited 0. Only a
    line the runner marked, whose lengths match its text exactly; {} for a marked line that
    does not (nothing sent); None for any other line, whose `!` output is never sent."""
    mark = entry.get(SHELL_MARK)
    if not isinstance(mark, dict) or not isinstance(mark.get("shell"), str):
        return None
    if not content.startswith(_OUT_OPEN):
        return None
    out, err = mark.get("stdout"), mark.get("stderr")
    if type(out) is not int or type(err) is not int or out < 0 or err < 0:
        return {}
    split = len(_OUT_OPEN) + out
    stderr_at = split + len(_OUT_SPLIT)
    if (
        len(content) != stderr_at + err + len(_OUT_CLOSE)
        or content[split:stderr_at] != _OUT_SPLIT
        or not content.endswith(_OUT_CLOSE)
    ):
        return {}
    stdout = content[len(_OUT_OPEN) : split].rstrip("\n")
    stderr = content[stderr_at : stderr_at + err].rstrip("\n")
    text = "\n".join(part for part in (stdout, stderr) if part)
    message: dict[str, Any] = {"role": "user", "kind": "shell_output", "text": clean(text)}
    code = mark.get("exit")
    if type(code) is int:
        message["ok"] = code == 0
    return message


def _typed(texts: list[str]) -> tuple[str, bool]:
    """The user line's text blocks without framing, joined, at most SCAN_LIMIT long; and
    whether anything was cut."""
    kept = []
    cut = False
    for block in texts:
        over = len(block) > SCAN_LIMIT
        cut = cut or over
        kept.append(strip_framing(block[:SCAN_LIMIT], cut=over))
    text = "\n".join(t for t in kept if t.strip())
    if len(text) > SCAN_LIMIT:
        return text[:SCAN_LIMIT], True
    return text, cut


def _user(
    entry: dict[str, Any], ctx: dict[str, Any], meta: dict[str, Any], sidechain: bool
) -> dict[str, Any] | None:
    # A compaction summary is written by the model; the compact_boundary marker stands for it.
    if (
        entry.get("isMeta")
        or entry.get("isCompactSummary")
        or entry.get("isVisibleInTranscriptOnly")
    ):
        return None
    body = entry.get("message")
    content = body.get("content") if isinstance(body, dict) else None
    images = 0
    if isinstance(content, list):
        blocks = [b for b in content if isinstance(b, dict)]
        result = next((b for b in blocks if b.get("type") == "tool_result"), None)
        if result is not None:
            return {
                "role": "tool",
                "kind": "result",
                "tool_use_id": result.get("tool_use_id"),
                "ok": not result.get("is_error"),
            }
        images = sum(1 for b in blocks if b.get("type") == "image")
        texts = [str(b.get("text") or "") for b in blocks if b.get("type") == "text"]
    elif isinstance(content, str):
        output = shell_output(entry, content)
        if output is not None:
            return output or None
        texts = [content]
    else:
        return None
    origin = entry.get("origin")
    if isinstance(origin, dict) and origin.get("kind") == "task-notification":
        return None
    text, cut = _typed(texts)
    if text.lstrip().startswith(INTERRUPTED):
        return None
    who = _origin(entry, meta, sidechain)
    lead = _COMMAND_START.match(text)
    if lead:
        command = _command(text, lead.group(1), who, cut)
        if command is not None:
            return command or None
    if not text.strip() and not images:
        return None
    if not ctx.get("prompted"):
        ctx["prompted"] = True
        meta["scripted_hint"] = who != "human"
        if not sidechain and text.strip():
            meta["first_prompt"] = clean_line(text, TITLE_LIMIT)
    message: dict[str, Any] = {"role": "user", "kind": "prompt", "text": clean(text)}
    message["origin"] = who
    if images:
        message["images"] = images
    return message


def _assistant(entry: dict[str, Any], ctx: dict[str, Any]) -> dict[str, Any] | None:
    body = entry.get("message")
    if not isinstance(body, dict) or not isinstance(body.get("content"), list):
        return None
    for block in body["content"]:
        if not isinstance(block, dict):
            continue
        message = _block(block)
        if message is None:
            continue
        message_id = body.get("id")
        if message_id and message_id == ctx.get("message_id"):
            block_number = ctx.get("block")
            ctx["block"] = (block_number if _integer(block_number) else -1) + 1
        else:
            ctx["message_id"], ctx["block"] = message_id, 0
        return {"role": "assistant", **message, "message_id": message_id, "block": ctx["block"]}
    return None


def _block(block: dict[str, Any]) -> dict[str, Any] | None:
    if block.get("type") == "text":
        text = str(block.get("text") or "")
        return {"kind": "text", "text": clean(text)} if text.strip() else None
    if block.get("type") != "tool_use":
        return None
    name = str(block.get("name") or "")
    tool_input = block.get("input")
    tool = {"id": block.get("id"), "name": name, "label": _label(tool_input)}
    if name == "AskUserQuestion" and isinstance(tool_input, dict):
        questions = tool_input.get("questions")
        asked = [
            str(q.get("question") or "")
            for q in (questions if isinstance(questions, list) else [])
            if isinstance(q, dict) and q.get("question")
        ]
        return {"kind": "question", "tool": tool, "text": clean("\n".join(asked)) or None}
    if name == "ExitPlanMode" and isinstance(tool_input, dict):
        return {"kind": "plan", "tool": tool, "text": clean(tool_input.get("plan")) or None}
    return {"kind": "tool", "tool": tool}


def _marker(entry: dict[str, Any]) -> dict[str, Any] | None:
    subtype = entry.get("subtype")
    if subtype == "compact_boundary":
        return {"role": "marker", "kind": "compact"}
    duration = entry.get("durationMs")
    if subtype == "turn_duration" and _finite(duration) and 0 <= duration < 1e12:
        return {"role": "marker", "kind": "turn", "duration_ms": int(duration)}
    if subtype == "away_summary" and entry.get("content"):
        return {"role": "marker", "kind": "away", "text": clean(entry["content"])}
    return None


def _finite(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


_SURROGATE_ESCAPE = re.compile(r"\\u[dD][89a-fA-F]")


def _scrub(value: Any) -> Any:
    if isinstance(value, str):
        return safe_text(value)
    if isinstance(value, list):
        return [_scrub(item) for item in value]
    if isinstance(value, dict):
        return {safe_text(key): _scrub(item) for key, item in value.items()}
    return value


def parse(raw: bytes) -> Any:
    """One JSONL line, None when it is not JSON. Lone surrogates (`\\ud83d`, written when
    a string is cut inside an emoji) are replaced, so every string it holds can be sent."""
    text = raw.decode("utf-8", errors="replace")
    try:
        value = json.loads(text)
        return _scrub(value) if _SURROGATE_ESCAPE.search(text) else value
    except (ValueError, RecursionError):
        return None


def _meta_line(value: Any, limit: int = 500) -> str | None:
    """A one-line session fact as sent: redacted like every text, None when empty."""
    return clean_line(value, limit) or None if isinstance(value, str) and value else None


def _sent_prs(prs: Any) -> list[dict[str, Any]]:
    """The session's PR links, their repository redacted and a URL a rule would touch
    dropped (the server drops it too)."""
    sent = []
    for pr in prs if isinstance(prs, list) else []:
        if not isinstance(pr, dict):
            continue
        url = pr.get("url")
        url = url if isinstance(url, str) and not holds_secret(url) else None
        sent.append(
            {"repo": _meta_line(pr.get("repo"), 200), "number": pr.get("number"), "url": url}
        )
    return sent


def _sent_branches(branches: Any) -> list[str]:
    """The branches the session was on, latest last, each redacted like every session fact."""
    sent = []
    for branch in branches[-MAX_BRANCHES:] if isinstance(branches, list) else []:
        name = _meta_line(branch, 250)
        if name and name != "HEAD" and name not in sent:
            sent.append(name)
    return sent


def _names(meta: dict[str, Any]) -> dict[str, str | None]:
    """The session's latest name of each kind (API §8.2, ``titles``); a state written by an
    uploader before 1.3 kept only the winner, as ``title`` and ``title_source``."""
    names = {
        "custom": meta.get("custom_title"),
        "ai": meta.get("ai_title"),
        "agent": meta.get("agent_name"),
    }
    legacy = meta.get("title_source")
    if legacy in ("custom", "ai") and not names[legacy]:
        names[legacy] = meta.get("title")
    return {kind: _meta_line(name, MAX_LABEL) for kind, name in names.items()}


def _title_fields(meta: dict[str, Any]) -> dict[str, Any]:
    """The title as an older hub reads it (``title``, ``title_source`` custom or ai: an agent
    name goes as ai), only when it is a name and not the first prompt, which the hub finds
    itself; and every name, for the hub to pick with the same rule."""
    names = _names(meta)
    first = meta.get("first_prompt")
    title, source = pick_title(names["custom"], names["ai"], names["agent"], first)
    if source not in ("custom", "ai", "agent"):
        title = source = None
    return {
        "title": title,
        "title_source": "custom" if source == "custom" else "ai" if source else None,
        "titles": names,
    }


def _plan_fields(meta: dict[str, Any]) -> dict[str, Any]:
    """Claude's plan as the hub keeps it (API §8.2 ``plan``), with the line of its last
    change; nothing before the session made one."""
    view = plan_view(meta.get("plan"))
    if view is None:
        return {}
    line = meta.get("plan_line")
    return {"plan": {**view, "line": line if _integer(line) and line > 0 else None}}


def session_payload(source: Source, meta: dict[str, Any]) -> dict[str, Any]:
    cwd = str(meta.get("cwd") or "")
    repo, worktree = repo_of(cwd, os.environ.get("CLAUDE_DEV_ROOT"))
    branch = meta.get("branch")
    found = {
        **_plan_fields(meta),
        "id": source.session_id,
        # The coding agent (API §8.2 ``coding_agent``); ``agent`` names a sub-agent.
        "coding_agent": source.kind,
        "stream": source.stream,
        "parent_id": None if source.stream == "main" else source.session_id,
        "agent": source.agent,
        "cwd": _meta_line(cwd, 1000),
        "repo": _meta_line(repo, 200),
        "worktree": _meta_line(worktree, 200),
        "branch": None if branch in (None, "", "HEAD") else _meta_line(branch, 250),
        "entrypoint": _meta_line(meta.get("entrypoint"), 40),
        "version": _meta_line(meta.get("version"), 40),
        **_title_fields(meta),
        "last_prompt": meta.get("last_prompt"),
        "prs": _sent_prs(meta.get("prs")),
        "branches": _sent_branches(meta.get("branches")),
        "scripted_hint": bool(meta.get("scripted_hint")),
    }
    if source.native_id:
        # What resumes it in a terminal (`codex resume <id>`) when the hub named it first.
        found["native_id"] = source.native_id
    return found


# --- Hub client ------------------------------------------------------------------------


class HubError(Exception):
    def __init__(
        self,
        status: int,
        code: str,
        detail: str,
        body: dict[str, Any] | None = None,
        retry_after: float | None = None,
    ):
        super().__init__(f"{status} {code}: {detail}")
        self.status, self.code, self.detail, self.body = status, code, detail, body or {}
        self.retry_after = retry_after


class Unreachable(Exception):
    def __init__(self, message: str, timed_out: bool = False):
        super().__init__(message)
        self.timed_out = timed_out


def _timed_out(error: BaseException) -> bool:
    reason = getattr(error, "reason", None)
    return any(isinstance(e, (socket.timeout, TimeoutError)) for e in (error, reason))


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """No route of the Hub redirects: a redirect would carry the token to another origin."""

    def redirect_request(self, *args: Any, **kwargs: Any) -> None:
        return None


_OPENER = urllib.request.build_opener(_NoRedirect)


def _retry_after(value: str | None) -> float | None:
    try:
        seconds = float(value or "")
    except ValueError:
        return None
    return min(max(seconds, 0.0), 3600.0)


class Client:
    def __init__(self, url: str, token: str = "", timeout: Callable[[], float] | None = None):
        self.url = check_url(url)
        self.token = token
        self.timeout = timeout or (lambda: 30.0)
        # HTTP answers of any status: the Hub was reached.
        self.answers = 0
        self.accepted = 0

    def call(self, method: str, path: str, body: Any = None) -> dict[str, Any]:
        headers = {"Accept": "application/json", "User-Agent": USER_AGENT}
        data = None
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        if body is not None:
            raw_body = json.dumps(body, ensure_ascii=False).encode("utf-8", "replace")
            data = gzip.compress(raw_body, 6)
            headers["Content-Type"] = "application/json"
            headers["Content-Encoding"] = "gzip"
        request = urllib.request.Request(  # noqa: S310 (check_url allows https and local http)
            self.url + path, data=data, headers=headers, method=method
        )
        try:
            with _OPENER.open(request, timeout=self.timeout()) as response:
                raw = response.read()
        except urllib.error.HTTPError as error:
            self.answers += 1
            payload = _json_or_empty(error.read())
            code = "redirect" if 300 <= error.code < 400 else "http_error"
            raise HubError(
                error.code,
                str(payload.get("code") or code),
                str(payload.get("detail") or error.reason),
                payload,
                _retry_after(error.headers.get("Retry-After") if error.headers else None),
            ) from None
        except (urllib.error.URLError, OSError, socket.timeout) as error:
            message = str(getattr(error, "reason", error))
            raise Unreachable(message, _timed_out(error)) from None
        self.answers += 1
        self.accepted += 1
        return _json_or_empty(raw)


def _json_or_empty(raw: bytes) -> dict[str, Any]:
    try:
        value = json.loads(raw.decode("utf-8", "replace") or "{}")
    except (ValueError, RecursionError):
        return {}
    return value if isinstance(value, dict) else {}


# --- Upload ----------------------------------------------------------------------------


class Stop(Exception):
    """Ends the run: the token was refused, the Hub cannot be reached or is failing."""

    def __init__(self, message: str, retry_after: float | None = None, unreachable: bool = False):
        super().__init__(message)
        self.retry_after = retry_after
        self.unreachable = unreachable


def _head(source: Source) -> str:
    with source.open() as fh:
        first = fh.readline(HEAD_BYTES)
    return hashlib.sha256(first).hexdigest()


def _rewritten(source: Source, record: dict[str, Any]) -> bool:
    """Whether what was already read is not there any more. Lines of our own are written again
    from the agent's store, which may drop or change a message, so they are checked whole."""
    if source.size() < record["byte"] or _head(source) != record.get("head"):
        return True
    return bool(source.load) and _digest(source, record) != record.get("digest")


def _digest(source: Source, record: dict[str, Any]) -> str:
    return hashlib.sha256(source.content()[: record["byte"]]).hexdigest()


def _advance(source: Source, record: dict[str, Any], **changes: Any) -> None:
    record.update(changes)
    if source.load:
        record["digest"] = _digest(source, record)


def _fresh(source: Source) -> dict[str, Any]:
    return {
        "session_id": source.session_id,
        "stream": source.stream,
        "line": 0,
        "byte": 0,
        "head": None,
        "sent": False,
        "ctx": new_context(),
        "meta": {"cwd": source.cwd} if source.cwd else {},
    }


def _rebuild(source: Source, upto: int, run: Run) -> dict[str, Any] | None:
    """The stream's state as if exactly `upto` lines had been read and sent; None when the
    run's time is up first."""
    record = _fresh(source)
    record["meta"].update(source.facts)
    read = converter(source)
    with source.open() as fh:
        while record["line"] < upto:
            if record["line"] % CHECK_EVERY_LINES == 0 and run.expired():
                return None
            raw = fh.readline()
            if not raw.endswith(b"\n"):
                break
            record["line"] += 1
            record["byte"] += len(raw)
            entry = parse(raw)
            read(entry, record["line"], record["ctx"], record["meta"], _side(source))
            if source.kind in ("codex", "copilot"):
                # What was already counted is kept in the meta.
                _counts(source, entry, record["line"], record["meta"])
    record["head"] = _head(source) if record["line"] else None
    _advance(source, record)
    return record


def _side(source: Source) -> bool:
    return source.stream != "main"


@dataclass
class Run:
    client: Client
    machine: str
    deadline: float | None
    sent_messages: int = 0
    sent_streams: int = 0
    heartbeat: Callable[[], None] | None = None
    # What the Codex rollouts sent this run showed of the plan's windows (codex_rate_limits),
    # per account.
    codex_limits: dict[str, dict[str, Any]] = field(default_factory=dict)

    def note_codex(self, account: str, found: dict[str, Any] | None) -> None:
        merged = merge_codex_limits(self.codex_limits.get(account), found)
        if merged:
            self.codex_limits[account] = merged

    def expired(self) -> bool:
        return self.deadline is not None and time.monotonic() >= self.deadline


def pending(source: Source, record: dict[str, Any] | None) -> bool:
    if source.load:
        return record is None or record.get("stamp") != source.stamp
    try:
        size = source.path.stat().st_size
    except OSError:
        return False
    return record is None or size != record.get("byte")


def sync_stream(
    source: Source,
    record: dict[str, Any] | None,
    run: Run,
    keep: Callable[[dict[str, Any]], None] | None = None,
) -> dict[str, Any]:
    """Sends what the transcript gained since `record`; returns the new record. `keep` gets
    the record after each stored batch, so a run cut short keeps what the Hub took."""
    record = copy.deepcopy(record) if record else _fresh(source)
    if record["line"] and _rewritten(source, record):
        reset = bool(record.get("sent") or record.get("reset"))
        record = _fresh(source)
        # Kept in the record until a post carrying it succeeds, so a run cut short before
        # that still tells the Hub to drop the old lines next time.
        if reset:
            record["reset"] = True
    record["meta"].update(source.facts)
    gaps = 0
    stored = False
    read_whole = False
    # 413 shrinks the batch for this run only; a timeout shrinks it in the record too, and
    # quick answers let it grow back.
    size = _batch_size(record)
    too_large = False
    while not run.expired():
        batch = _read_batch(source, record, run, size)
        if batch is None:
            read_whole = not run.expired()
            break
        messages, line, byte, ctx, meta, counts = batch
        reset = bool(record.get("reset"))
        if not messages and not counts and not record.get("sent") and not reset:
            run.note_codex(source.account, counts.limits)
            _advance(source, record, line=line, byte=byte, ctx=ctx, meta=meta)
            continue
        payload = {
            "machine": run.machine,
            "session": session_payload(source, meta),
            "from_line": record["line"] if record.get("sent") else 0,
            "to_line": line,
            "messages": messages,
            "counts": True,
        }
        if counts.usage:
            payload["usage"] = counts.usage
        if counts.edits:
            payload["edits"] = counts.edits
        if reset:
            payload["reset"] = True
            payload["from_line"] = 0
        posted = time.monotonic()
        try:
            answer = run.client.call("POST", "/sessions/ingest", payload)
        except HubError as error:
            if error.code == "gap" and gaps < MAX_GAP_RETRIES:
                gaps += 1
                expected = error.body.get("expected_from_line")
                expected = expected if _integer(expected) and expected > 0 else 0
                rebuilt = _rebuild(source, min(expected, record["line"]), run)
                if rebuilt is None:
                    break
                for kept in ("batch", "stalled"):
                    if kept in record:
                        rebuilt[kept] = record[kept]
                record = rebuilt
                record["sent"] = True
                continue
            if error.status == 413 and size > 1:
                size = max(1, size // 2)
                too_large = True
                continue
            if error.status in (401, 403):
                raise Stop(f"token refused ({error.status} {error.code})") from None
            if 300 <= error.status < 400:
                raise Stop(f"hub redirected ({error.status}), not followed") from None
            if error.status == 429 or error.status >= 500:
                failing = f"hub failing ({error.status} {error.code})"
                raise Stop(failing, error.retry_after) from None
            raise
        except Unreachable as error:
            if error.timed_out:
                # A request the Hub could not take in time: smaller next time, and this
                # transcript goes after the others so it holds nobody back.
                size = max(1, size // 2)
                record["batch"] = size
                record["stalled"] = True
                if keep:
                    keep(copy.deepcopy(record))
            raise Stop(f"hub unreachable: {error}", unreachable=True) from None
        next_line = answer.get("next_line")
        if not _integer(next_line) or next_line < line:
            raise Stop(f"not an ingest answer (next_line {next_line!r}, sent to {line})")
        stored = True
        run.note_codex(source.account, counts.limits)
        count = answer.get("stored")
        run.sent_messages += count if _integer(count) else len(messages)
        for done in ("reset", "failures", "failed_at", "stalled"):
            record.pop(done, None)
        if "batch" in record and time.monotonic() - posted < FAST_POST_SECONDS:
            grown = _batch_size(record) * 2
            if grown >= MAX_BATCH_MESSAGES:
                record.pop("batch")
            else:
                record["batch"] = grown
            if not too_large:
                size = min(grown, MAX_BATCH_MESSAGES)
        _advance(source, record, line=line, byte=byte, ctx=ctx, meta=meta, sent=True)
        record["sent_at"] = iso(time.time())
        record["head"] = record.get("head") or _head(source)
        if keep:
            keep(copy.deepcopy(record))
        if run.heartbeat:
            run.heartbeat()
    if record["line"] and not record.get("head"):
        record["head"] = _head(source)
    if source.load and read_whole:
        record["stamp"] = source.stamp
    if stored:
        run.sent_streams += 1
    return record


def _integer(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _batch_size(record: dict[str, Any]) -> int:
    size = record.get("batch")
    return size if _integer(size) and 1 <= size < MAX_BATCH_MESSAGES else MAX_BATCH_MESSAGES


@dataclass
class Counts:
    """A batch's tokens per response and lines per edit (API §8.2)."""

    usage: list[dict[str, Any]] = field(default_factory=list)
    edits: list[dict[str, Any]] = field(default_factory=list)
    # The Codex plan's windows the batch's lines showed: not a count, never sent with it.
    limits: dict[str, Any] | None = None

    def __len__(self) -> int:
        return len(self.usage) + len(self.edits)


def _read_batch(
    source: Source, record: dict[str, Any], run: Run, limit: int
) -> tuple[list[dict[str, Any]], int, int, dict[str, Any], dict[str, Any], Counts] | None:
    """The complete lines after the record's offset, as messages and counts, up to `limit`
    of them, one request's worth or until the run's time is up. A last line still being
    written (no newline yet) waits for the next run."""
    ctx, meta = copy.deepcopy(record["ctx"]), copy.deepcopy(record["meta"])
    line, byte, size = record["line"], record["byte"], 0
    messages: list[dict[str, Any]] = []
    counts = Counts()
    read = converter(source)
    with source.open() as fh:
        fh.seek(byte)
        while len(messages) + len(counts) < limit and size < MAX_BATCH_BYTES:
            if line > record["line"] and (line - record["line"]) % CHECK_EVERY_LINES == 0:
                if run.expired():
                    break
            raw = fh.readline()
            if not raw.endswith(b"\n"):
                break
            line += 1
            byte += len(raw)
            entry = parse(raw)
            message = read(entry, line, ctx, meta, _side(source))
            if message:
                messages.append(message)
                size += len(json.dumps(message, ensure_ascii=False))
            usage, edit = _counts(source, entry, line, meta)
            if usage:
                counts.usage += usage
                size += 200 * len(usage)
            if edit:
                counts.edits.append(edit)
                size += 60
            if source.kind == "codex":
                counts.limits = merge_codex_limits(counts.limits, codex_rate_limits(entry))
    if line == record["line"]:
        return None
    return messages, line, byte, ctx, meta, counts


def backing_off(record: dict[str, Any] | None, now: float) -> bool:
    """A stream the Hub kept refusing waits a day before it is tried again."""
    if not record or _count_of(record.get("failures")) < MAX_FAILURES:
        return False
    failed_at = record.get("failed_at")
    return now - (failed_at if _finite(failed_at) else 0) < FAILURE_BACKOFF


def _count_of(value: Any) -> int:
    return value if _integer(value) and value > 0 else 0


def _candidates(
    sources: list[Source],
    streams: dict[str, Any],
    since: float,
    first: str | None,
    now: float | None = None,
) -> list[Source]:
    now = time.time() if now is None else now
    chosen = []
    for source in sources:
        try:
            mtime = source.mtime()
        except OSError:
            continue
        record = streams.get(source.key)
        if record is None and mtime < since:
            continue
        if backing_off(record, now):
            continue
        if pending(source, record):
            chosen.append((source, bool(record and record.get("stalled")), mtime))
    # A transcript that failed or timed out last time goes after the others.
    chosen.sort(key=lambda item: (item[1], item[0].session_id != first, -item[2]))
    return [source for source, _, _ in chosen]


@dataclass
class Settings:
    url: str
    token: str
    machine: str
    # The configured origin, when the token file (paired before origins were kept) lacks it.
    unrecorded: str | None = None


def settings(paths: Paths) -> Settings | None:
    """The Hub and token, or None before pairing. ValueError for a URL that is refused, or
    that is not the origin the token was paired with (the token goes nowhere else), or an
    override when no paired origin is known at all."""
    config = read_json(paths.config, {})
    config = config if isinstance(config, dict) else {}
    paired = config.get("url") if isinstance(config.get("url"), str) else ""
    url = os.environ.get(URL_OVERRIDE) or paired
    token = load_token(paths)
    if not url or not token:
        return None
    url = check_url(url)
    recorded = paired_origin(paths)
    bound = recorded or (origin_of(check_url(paired)) if paired else None)
    if not bound:
        raise ValueError(
            f"no paired address is known for this token, so {URL_OVERRIDE} is refused: "
            "pair again with 'pair'"
        )
    if origin_of(url) != bound:
        raise ValueError(f"the token was paired with {bound}, not with {origin_of(url)}")
    return Settings(url, token, machine_name(paths, config), None if recorded else bound)


def remember_origin(paths: Paths, found: Settings, client: Client) -> None:
    """Writes the configured origin next to a token paired before origins were kept, once
    the Hub took the token there."""
    if not found.unrecorded or not client.accepted:
        return
    if load_token(paths) != found.token or paired_origin(paths):
        return
    # Beside the token, then swapped in: a crash halfway never loses the token.
    temporary = paths.token.with_name(f"{paths.token.name}.{os.getpid()}.tmp")
    try:
        write_private(temporary, f"{found.token}\n{found.unrecorded}\n")
        os.replace(temporary, paths.token)
    except OSError as error:
        with contextlib.suppress(OSError):
            temporary.unlink()
        log(paths, f"could not record the Hub origin next to the token: {error}")


def _valid_record(record: Any) -> bool:
    if not isinstance(record, dict):
        return False
    if not all(_integer(record.get(k)) and record[k] >= 0 for k in ("line", "byte")):
        return False
    return isinstance(record.get("ctx"), dict) and isinstance(record.get("meta"), dict)


def load_state(paths: Paths) -> dict[str, Any]:
    """The state, with whatever does not have the expected shape dropped: a record dropped
    is rebuilt from its transcript (the Hub upserts what it already has)."""
    state = read_json(paths.state, {})
    state = state if isinstance(state, dict) else {}
    streams = state.get("streams")
    streams = streams if isinstance(streams, dict) else {}
    state["streams"] = {k: r for k, r in streams.items() if _valid_record(r)}
    for key in ("since", "retry_at"):
        # A time, up to 2100: past that `iso` cannot print it.
        if key in state and not (_finite(state[key]) and 0 <= state[key] < 4_102_444_800):
            del state[key]
    for key in ("last_run", "last_sent", "last_error"):
        if key in state and not isinstance(state[key], dict):
            del state[key]
    for key in ("last_ok", "retry_reason"):
        if key in state and not isinstance(state[key], str):
            del state[key]
    if not isinstance(state.get("unread"), dict):
        state["unread"] = {}
    aside = state.get("left_out")
    state["left_out"] = [k for k in aside if isinstance(k, str)] if isinstance(aside, list) else []
    return state


def _without(sources: list[Source], state: dict[str, Any]) -> list[Source]:
    """The sources but those a run found to be nobody's (``_left_out``): it read each once."""
    aside = set(state["left_out"])
    return [source for source in sources if source.key not in aside] if aside else sources


def _save_state(paths: Paths, state: dict[str, Any]) -> None:
    try:
        write_json(paths.state, state)
    except OSError as error:
        # On Windows the file can be held open for a moment by another reader.
        log(paths, f"upload: state not saved: {error}")


def _mark_running(paths: Paths, key: str | None) -> None:
    with contextlib.suppress(OSError):
        if key is None:
            paths.running.unlink()
        else:
            write_private(paths.running, json.dumps({"key": key}))


def _blame_interrupted(paths: Paths, streams: dict[str, Any], sources: list[Source]) -> None:
    """A hook ended at its hard deadline leaves behind the transcript it was on: that one
    counts a failure, so it goes last and, after three, waits a day."""
    marker = read_json(paths.running, None)
    if marker is None:
        return
    _mark_running(paths, None)
    key = marker.get("key") if isinstance(marker, dict) else None
    source = next((s for s in sources if s.key == key), None)
    if source is not None:
        _note_failure(streams, source)
        log(paths, f"upload: {key}: the last run was stopped on it, counted as a failure")


def _prune(streams: dict[str, Any], sources: list[Source], projects: list[Path]) -> None:
    """Drops the records of transcripts Claude Code has deleted (Codex's are its own). Nothing
    goes while one of the homes is out of reach (a disk not mounted): its transcripts would be
    sent again from the start."""
    if not all(root.is_dir() for root in projects):
        return
    known = {source.key for source in sources}
    own = ("codex/", *TRANSCRIPT_PREFIXES)
    for key in [key for key in streams if key not in known and not key.startswith(own)]:
        del streams[key]


def _time_left(deadline: float | None) -> Callable[[], float] | None:
    """The socket timeout for each request: what is left of the run's budget."""
    if deadline is None:
        return None
    return lambda: max(MIN_SOCKET_TIMEOUT, deadline - time.monotonic())


def _note_failure(streams: dict[str, Any], source: Source) -> None:
    record = streams.get(source.key) or _fresh(source)
    record["failures"] = _count_of(record.get("failures")) + 1
    record["failed_at"] = time.time()
    record["stalled"] = True
    streams[source.key] = record


def _describe(failure: Exception) -> str:
    if isinstance(failure, (HubError, OSError)):
        return str(failure)
    return f"unexpected {type(failure).__name__}: {failure}"


def _note_unreachable(state: dict[str, Any], unreachable: bool, answered: bool) -> None:
    """Two runs in a row that could not reach the Hub pause the next ones for 1 minute,
    then up to 5, so each Stop does not wait its whole budget while the Hub is away."""
    if answered:
        state.pop("unreachable", None)
        return
    if not unreachable:
        return
    count = _count_of(state.get("unreachable")) + 1
    state["unreachable"] = count
    if count >= 2:
        pause = min(MAX_UNREACHABLE_PAUSE, UNREACHABLE_PAUSE * (count - 1))
        state["retry_at"] = time.time() + pause
        state["retry_reason"] = "unreachable"


def upload(
    paths: Paths,
    *,
    budget: float | None,
    since: float | None = None,
    first: str | None = None,
    progress: Callable[[str], None] | None = None,
    manual: bool = False,
) -> dict[str, Any]:
    """One pass over the changed transcripts. Returns a summary; never raises on the Hub or
    on a transcript. `manual` (a backfill) does not wait out a pause the uploader took on
    its own because the Hub was unreachable; it does wait for a Retry-After."""
    started = time.time()
    deadline = time.monotonic() + budget if budget is not None else None
    try:
        found = settings(paths)
    except ValueError as error:
        log(paths, f"upload: bad Hub URL: {error}")
        return {"ok": False, "reason": "bad_url", "error": str(error)}
    if found is None:
        log(paths, "upload: not paired yet (no Hub URL or token)")
        return {"ok": False, "reason": "not_paired"}
    with locked(paths) as lock:
        if not lock:
            return {"ok": False, "reason": "busy"}
        state = load_state(paths)
        streams = state["streams"]
        retry_at = state.get("retry_at")
        waived = manual and state.get("retry_reason") == "unreachable"
        if retry_at is not None and retry_at > started and not waived:
            return {"ok": False, "reason": "retry_later", "retry_at": iso(retry_at)}
        state.pop("retry_at", None)
        state.pop("retry_reason", None)
        # A transcript never seen is taken only if it changed after the first run; older
        # history is for backfill.
        state.setdefault("since", started - FIRST_RUN_WINDOW)
        window = since if since is not None else state["since"]
        client = Client(found.url, found.token, _time_left(deadline))
        run = Run(client, found.machine, deadline, heartbeat=lock.touch)
        claude_sources = discover_all(paths)
        _prune(streams, claude_sources, paths.project_roots())
        codex_sources = discover_codex(paths)
        codex_roots = [root for _, root in paths.codex_session_roots()]
        if codex_roots and all(root.is_dir() for root in codex_roots):
            known = {source.key for source in codex_sources}
            for key in [k for k in streams if k.startswith("codex/") and k not in known]:
                del streams[key]
        unread: dict[str, str] = {}
        acp_sources, acp_present = discover_acp_agents(paths, streams, unread)
        for agent, why in unread.items():
            if (state.get("unread") or {}).get(agent) != why:
                log(paths, f"{agent}: its sessions were not read: {why}")
        state["unread"] = unread
        listed = {source.key for source in acp_sources}
        for key in [
            k
            for k in streams
            if k.startswith(tuple(acp_present)) and k.startswith(TRANSCRIPT_PREFIXES)
            if k not in listed
        ]:
            del streams[key]
        sources = claude_sources + codex_sources + acp_sources
        # Only a run with a budget can be ended by the watchdog.
        guarded = budget is not None
        _blame_interrupted(paths, streams, sources)
        chosen = _candidates(_without(sources, state), streams, window, first, started)
        aside = {source.key for source in chosen if _left_out(source)}
        if aside:
            chosen = [source for source in chosen if source.key not in aside]
            there = {source.key for source in sources}
            state["left_out"] = sorted(aside | {k for k in state["left_out"] if k in there})
        error = None
        logged = False
        unreachable = False
        done = 0
        saved_at = time.monotonic()
        for source in chosen:
            if run.expired():
                break
            if guarded:
                _mark_running(paths, source.key)
            try:
                streams[source.key] = sync_stream(
                    source,
                    streams.get(source.key),
                    run,
                    lambda record, key=source.key: streams.__setitem__(key, record),
                )
                done += 1
            except Stop as stop:
                error = safe_text(str(stop))
                logged = False
                unreachable = stop.unreachable
                if stop.retry_after:
                    state["retry_at"] = time.time() + stop.retry_after
                    state["retry_reason"] = "hub"
                break
            except Exception as failure:  # noqa: BLE001 (one bad transcript must not stop the rest)
                error = safe_text(f"{source.key}: {_describe(failure)}")
                _note_failure(streams, source)
                log(paths, f"upload: {error}")
                logged = True
            finally:
                source._loaded = None
                if guarded:
                    _mark_running(paths, None)
            lock.touch()
            if time.monotonic() - saved_at >= STATE_EVERY_SECONDS:
                _save_state(paths, state)
                saved_at = time.monotonic()
            if progress:
                progress(f"{done}/{len(chosen)}")
        summary = {
            "at": iso(started),
            "streams": run.sent_streams,
            "messages": run.sent_messages,
            "left": len(chosen) - done,
        }
        if error is None and not run.expired():
            for account_id, found_limits in run.codex_limits.items():
                keep_codex_limits(paths, found_limits, account=account_id)
            send_limits(paths, client, found.machine, state)
            send_limits(paths, client, found.machine, state, codex=True)
            if not run.expired():
                send_status(paths, client, found.machine, state)
        state["last_run"] = summary
        remember_origin(paths, found, client)
        _note_unreachable(state, unreachable, client.answers > 0)
        if run.sent_streams:
            state["last_sent"] = {k: summary[k] for k in ("at", "streams", "messages")}
        if error:
            state["last_error"] = {"at": iso(time.time()), "message": error}
            if not logged:
                log(paths, f"upload: {error}")
        else:
            state["last_ok"] = iso(time.time())
        _save_state(paths, state)
    return {"ok": error is None, "error": error, **summary}


# --- The plan's limits (API §8.6) --------------------------------------------------------


def _limit_window(value: Any, now: float) -> dict[str, float] | None:
    """A window as kept in rate-limits.json, while it runs; None once its reset passed."""
    if not isinstance(value, dict):
        return None
    used, resets_at = value.get("used_percentage"), value.get("resets_at")
    if not _finite(used) or not _finite(resets_at) or not now < resets_at < now + 8 * 86400:
        return None
    return {"used_percentage": round(min(max(float(used), 0.0), 1000.0), 2), "resets_at": resets_at}


def read_limits(
    paths: Paths, now: float | None = None, codex: bool = False, account: str | None = None
) -> dict[str, Any] | None:
    """What Claude Code last showed of the plan's windows on this computer (or, with
    `codex`, what Codex's rollouts showed of its own): when, from which output, and the
    windows still running. Of the active account, unless one is named."""
    now = time.time() if now is None else now
    seen = read_json(paths.limits_of("codex" if codex else "claude", account), None)
    if not isinstance(seen, dict) or not _finite(seen.get("observed_at")):
        return None
    if not now - 8 * 86400 < seen["observed_at"]:
        return None
    windows = {}
    for name in LIMIT_WINDOWS:
        window = _limit_window(seen.get(name), now)
        if window:
            windows[name] = window
    if codex:
        source = "codex"
    else:
        source = seen.get("source")
        source = source if source in ("statusline", "stream") else "statusline"
    return {"observed_at": min(float(seen["observed_at"]), now), "source": source, **windows}


def note_rate_limit(
    paths: Paths, event: Any, now: float | None = None, account: str | None = None
) -> bool:
    """A stream-json `rate_limit_event` of a headless run (session_remote.py), kept with
    the windows the status line showed: the one window it names is replaced. ``account`` is
    the one the run used (the active one when None)."""
    info = event.get("rate_limit_info") if isinstance(event, dict) else None
    if not isinstance(info, dict):
        return False
    kind = info.get("rateLimitType", info.get("rate_limit_type"))
    if kind not in LIMIT_WINDOWS:
        return False
    used = info.get("utilization")
    resets_at = info.get("resetsAt", info.get("resets_at"))
    if not _finite(used) or not _finite(resets_at) or resets_at <= 0:
        return False
    # The SDKs document utilization as a fraction of 1 and the reset in epoch seconds.
    percent = used * 100 if used <= 1 else used
    resets = resets_at / 1000 if resets_at > 1e11 else resets_at
    now = time.time() if now is None else now
    kept = read_limits(paths, now, account=account) or {}
    windows = {name: kept[name] for name in LIMIT_WINDOWS if name in kept}
    windows[kind] = {
        "used_percentage": round(min(max(percent, 0.0), 1000.0), 2),
        "resets_at": resets,
    }
    try:
        write_json(
            paths.limits_of("claude", account),
            {"observed_at": now, "source": "stream", **windows},
        )
    except OSError:
        return False
    return True


def _codex_window(value: Any, kind: str, observed: float) -> tuple[str, dict[str, float]] | None:
    """One of a Codex `rate_limits` entry's windows as (name, window): `used_percent`, and
    the reset as `resets_at` (epoch seconds) or `resets_in_seconds` from the reading. The
    window is the 5-hour one or the weekly one by its `window_minutes`, else by its place
    (primary, secondary)."""
    if not isinstance(value, dict):
        return None
    used = value.get("used_percent")
    resets_at = value.get("resets_at")
    if not _finite(resets_at):
        left = value.get("resets_in_seconds")
        resets_at = observed + left if _finite(left) and left > 0 else None
    if not _finite(used) or resets_at is None:
        return None
    minutes = value.get("window_minutes")
    if _finite(minutes) and minutes > 0:
        name = "five_hour" if minutes <= 360 else "seven_day" if minutes >= 6 * 1440 else None
    else:
        name = "five_hour" if kind == "primary" else "seven_day"
    if name is None:
        return None
    return name, {"used_percentage": float(used), "resets_at": float(resets_at)}


def codex_rate_limits(entry: Any) -> dict[str, Any] | None:
    """The plan's windows a Codex rollout's ``token_count`` event carries (``rate_limits``),
    as {"observed_at", "five_hour"?, "seven_day"?}; None for any other line."""
    if not isinstance(entry, dict) or entry.get("type") != "event_msg":
        return None
    payload = entry.get("payload")
    if not isinstance(payload, dict) or payload.get("type") != "token_count":
        return None
    limits = payload.get("rate_limits")
    if not isinstance(limits, dict):
        return None
    at = entry.get("timestamp")
    observed = time.time()
    if isinstance(at, str) and _INSTANT.fullmatch(at):
        with contextlib.suppress(ValueError):
            observed = datetime.fromisoformat(at.replace("Z", "+00:00")).timestamp()
    found: dict[str, Any] = {"observed_at": observed}
    for kind in ("primary", "secondary"):
        window = _codex_window(limits.get(kind), kind, observed)
        if window:
            found[window[0]] = window[1]
    return found if len(found) > 1 else None


def merge_codex_limits(
    kept: dict[str, Any] | None, found: dict[str, Any] | None
) -> dict[str, Any] | None:
    """The newer reading of each window wins, whichever order the lines come in."""
    if not found:
        return kept
    if not kept:
        return dict(found)
    merged = dict(kept)
    for name in LIMIT_WINDOWS:
        if name in found and (name not in kept or found["observed_at"] >= kept["observed_at"]):
            merged[name] = found[name]
    merged["observed_at"] = max(kept["observed_at"], found["observed_at"])
    return merged


def keep_codex_limits(
    paths: Paths,
    found: dict[str, Any] | None,
    now: float | None = None,
    account: str | None = None,
) -> bool:
    """What Codex's rollouts showed this run, joined with what was kept: a window shows
    the newer of the two readings. Never raises. Of the active account, unless one is named."""
    if not found:
        return False
    now = time.time() if now is None else now
    kept = read_limits(paths, now, codex=True, account=account)
    if kept:
        kept = {k: v for k, v in kept.items() if k != "source"}
    merged = merge_codex_limits(kept, found)
    if not merged:
        return False
    try:
        write_json(
            paths.limits_of("codex", account),
            {**merged, "observed_at": min(merged["observed_at"], now)},
        )
    except OSError:
        return False
    return True


def send_limits(
    paths: Paths,
    client: Client,
    machine: str,
    state: dict[str, Any],
    now: float | None = None,
    codex: bool = False,
) -> bool:
    """`PUT /sessions/usage` with the windows Claude Code last showed (or, with `codex`,
    the Codex plan's, source `codex`): when they changed, at most once a minute, and every
    ten minutes while they stay the same. Never raises."""
    now = time.time() if now is None else now
    seen = read_limits(paths, now, codex=codex)
    if seen is None:
        return False
    key = "codex_limits" if codex else "limits"
    last = state.get(key) if isinstance(state.get(key), dict) else {}
    sent_at = last.get("at") if _finite(last.get("at")) else 0.0
    paused = last.get("unsupported_until")
    if _finite(paused) and now < paused:
        return False
    windows = {name: seen[name] for name in LIMIT_WINDOWS if name in seen}
    digest = json.dumps(windows, sort_keys=True)
    account = paths.active_account("codex" if codex else "claude")
    # The account that was reported last (absent: the computer's own), so a switch is told at once.
    switched = last.get("account", DEFAULT_ACCOUNT) != account
    if not switched:
        if last.get("observed_at") == seen["observed_at"] or now - sent_at < LIMITS_MIN_GAP:
            return False
        if last.get("digest") == digest and now - sent_at < LIMITS_REFRESH:
            return False
    body: dict[str, Any] = {
        "machine": machine,
        "observed_at": iso(seen["observed_at"]),
        "source": seen["source"],
    }
    if account != DEFAULT_ACCOUNT:
        body["account"] = account
    for name, window in windows.items():
        body[name] = {
            "used_percentage": window["used_percentage"],
            "resets_at": iso(window["resets_at"]),
        }
    try:
        client.call("PUT", "/sessions/usage", body)
    except HubError as error:
        # An older hub: no route, or (Codex) a source it does not know.
        if error.status == 404 or (codex and error.status == 422):
            state[key] = {**last, "unsupported_until": now + LIMITS_UNSUPPORTED_PAUSE}
        else:
            log(paths, f"usage: {error}")
        return False
    except Unreachable as error:
        log(paths, f"usage: {error}")
        return False
    state[key] = {"at": now, "observed_at": seen["observed_at"], "digest": digest}
    if account != DEFAULT_ACCOUNT:
        state[key]["account"] = account
    return True


# --- The computer's status (API §8.9) ----------------------------------------------------
#
# Battery, CPU, memory, free disk and uptime, read with the standard library and the
# system's own tools: pmset, vm_stat and sysctl on macOS, /proc and /sys on Linux, the
# kernel's functions through ctypes on Windows. Every parser is a pure function of the text
# or the numbers the system gave, so each OS is tested from fixtures on any computer. A
# figure that cannot be read is None: nothing else leaves the computer (no process, path,
# volume or network name).

STATUS_MIN_GAP = 15 * 60.0
STATUS_UNSUPPORTED_PAUSE = 24 * 3600.0
STATUS_COMMAND_TIMEOUT = 3.0
# Windows has no load average: the busy share is measured over this long.
STATUS_CPU_SAMPLE = 0.25


def probe_platform(platform: str | None = None) -> str:
    """macos, linux, windows (a native Python) or other."""
    platform = sys.platform if platform is None else platform
    if platform == "darwin":
        return "macos"
    if platform.startswith("linux"):
        return "linux"
    if platform == "win32":
        return "windows"
    return "other"


def _percent(value: float) -> float:
    return round(min(max(value, 0.0), 100.0), 1)


def parse_pmset_battery(text: str) -> dict[str, Any] | None:
    """`pmset -g batt`: the internal battery, or None on a Mac without one."""
    source = re.search(r"Now drawing from '([^']*)'", text)
    found = re.search(r"(\d{1,3})%;\s*([^;\n]*)", text)
    if not found:
        return None
    percent = int(found.group(1))
    if percent > 100:
        return None
    word = found.group(2).strip().lower()
    on_ac = bool(source) and source.group(1).lower().startswith("ac")
    charging = word in ("charging", "finishing charge")
    plugged = on_ac or charging or word in ("charged", "ac attached", "not charging")
    return {"percent": percent, "charging": charging, "plugged": plugged}


def parse_vm_stat(text: str) -> int | None:
    """`vm_stat`: the bytes a program could take without waiting (free, inactive,
    speculative and purgeable pages), or None when the output is not vm_stat's."""
    size = re.search(r"page size of (\d+) bytes", text)
    if not size:
        return None
    pages = {}
    for key, count in re.findall(r"^Pages ([a-z ]+?):\s+(\d+)\.?\s*$", text, re.MULTILINE):
        pages[key] = int(count)
    if "free" not in pages:
        return None
    usable = sum(pages.get(key, 0) for key in ("free", "inactive", "speculative", "purgeable"))
    return usable * int(size.group(1))


def parse_integer(text: str) -> int | None:
    """`sysctl -n hw.memsize` and the like: one whole number."""
    found = re.fullmatch(r"\s*(\d+)\s*", text or "")
    return int(found.group(1)) if found else None


def parse_boottime(text: str, now: float) -> int | None:
    """`sysctl -n kern.boottime` ("{ sec = 1700000000, usec = 0 } Tue ..."): seconds up."""
    found = re.search(r"\bsec\s*=\s*(\d+)", text or "")
    if not found or int(found.group(1)) > now:
        return None
    return int(now - int(found.group(1)))


def parse_meminfo(text: str) -> tuple[int, int] | None:
    """/proc/meminfo: total and available bytes; where the kernel has no MemAvailable
    (before 3.14), free plus buffers and cache."""
    values = {}
    for key, kilobytes in re.findall(r"^(\w+):\s+(\d+)\s*kB", text, re.MULTILINE):
        values[key] = int(kilobytes) * 1024
    total = values.get("MemTotal")
    if not total:
        return None
    available = values.get("MemAvailable")
    if available is None:
        available = sum(values.get(key, 0) for key in ("MemFree", "Buffers", "Cached"))
    return total, min(available, total)


def parse_proc_uptime(text: str) -> int | None:
    found = re.match(r"\s*(\d+(?:\.\d+)?)", text or "")
    return int(float(found.group(1))) if found else None


def parse_power_supplies(supplies: dict[str, dict[str, str]]) -> dict[str, Any] | None:
    """/sys/class/power_supply: the files of each supply by its name. The first system
    battery (a mouse's or a headset's, scope Device, is not the computer's)."""
    for name in sorted(supplies):
        files = supplies[name]
        if files.get("type", "").strip().lower() != "battery":
            continue
        if files.get("scope", "").strip().lower() == "device":
            continue
        capacity = parse_integer(files.get("capacity", ""))
        if capacity is None or capacity > 100:
            continue
        word = files.get("status", "").strip().lower()
        charging = word == "charging"
        mains = any(
            other.get("type", "").strip().lower() in ("mains", "usb", "ups")
            and other.get("online", "").strip() == "1"
            for other in supplies.values()
        )
        plugged = mains or charging or word in ("full", "not charging")
        return {"percent": capacity, "charging": charging, "plugged": plugged}
    return None


def read_power_supplies(root: Path = Path("/sys/class/power_supply")) -> dict[str, dict[str, str]]:
    supplies: dict[str, dict[str, str]] = {}
    try:
        folders = sorted(root.iterdir())
    except OSError:
        return supplies
    for folder in folders:
        files = {}
        for key in ("type", "scope", "capacity", "status", "online"):
            try:
                files[key] = (folder / key).read_text(encoding="utf-8", errors="replace")[:64]
            except OSError:
                continue
        supplies[folder.name] = files
    return supplies


def parse_windows_power(ac_line: int, battery_flag: int, percent: int) -> dict[str, Any] | None:
    """GetSystemPowerStatus: ACLineStatus (1 on mains), BatteryFlag (8 charging, 128 no
    battery, 255 unknown) and BatteryLifePercent (255 unknown)."""
    if battery_flag in (128, 255) or not 0 <= percent <= 100:
        return None
    charging = bool(battery_flag & 8)
    return {"percent": percent, "charging": charging, "plugged": ac_line == 1 or charging}


def windows_cpu_percent(first: tuple[int, int, int], second: tuple[int, int, int]) -> float | None:
    """Two GetSystemTimes readings (idle, kernel, user; kernel includes idle): the busy
    share between them."""
    idle = second[0] - first[0]
    total = (second[1] - first[1]) + (second[2] - first[2])
    if total <= 0 or idle < 0:
        return None
    return _percent(100.0 * (total - idle) / total)


def load_percent(load: float, cores: int) -> float:
    """The 1-minute load average over the cores, as a share (a busy queue counts past 100)."""
    return _percent(100.0 * load / max(cores, 1))


def _probe_command(argv: list[str]) -> str | None:
    try:
        done = subprocess.run(  # noqa: S603 (a fixed list of the system's own tools, no shell)
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=STATUS_COMMAND_TIMEOUT,
            env={**os.environ, "LC_ALL": "C"},
            check=False,
        )
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    return done.stdout.decode("utf-8", "replace") if done.returncode == 0 else None


def _read_text(path: str) -> str | None:
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read(1 << 16)
    except OSError:
        return None


def _disk() -> dict[str, int] | None:
    try:
        usage = shutil.disk_usage(Path.home())
    except OSError:
        return None
    return {"total": int(usage.total), "free": int(usage.free)} if usage.total > 0 else None


def _load_cpu() -> dict[str, Any] | None:
    try:
        load = os.getloadavg()[0]
    except (AttributeError, OSError):
        return None
    cores = os.cpu_count() or 1
    return {"percent": load_percent(load, cores), "cores": cores}


def _macos_probes(now: float) -> dict[str, Any]:
    total = parse_integer(_probe_command(["sysctl", "-n", "hw.memsize"]) or "")
    available = parse_vm_stat(_probe_command(["vm_stat"]) or "")
    memory = None
    if total and available is not None:
        memory = {"total": total, "available": min(available, total)}
    boot = _probe_command(["sysctl", "-n", "kern.boottime"]) or ""
    return {
        "battery": parse_pmset_battery(_probe_command(["pmset", "-g", "batt"]) or ""),
        "cpu": _load_cpu(),
        "memory": memory,
        "disk": _disk(),
        "uptime_seconds": parse_boottime(boot, now),
    }


def _linux_probes(now: float) -> dict[str, Any]:
    memory = parse_meminfo(_read_text("/proc/meminfo") or "")
    return {
        "battery": parse_power_supplies(read_power_supplies()),
        "cpu": _load_cpu(),
        "memory": {"total": memory[0], "available": memory[1]} if memory else None,
        "disk": _disk(),
        "uptime_seconds": parse_proc_uptime(_read_text("/proc/uptime") or ""),
    }


def _windows_probes(now: float) -> dict[str, Any]:  # pragma: no cover (Windows only)
    import ctypes
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)  # type: ignore[attr-defined]

    class PowerStatus(ctypes.Structure):
        _fields_ = [
            ("ACLineStatus", ctypes.c_ubyte),
            ("BatteryFlag", ctypes.c_ubyte),
            ("BatteryLifePercent", ctypes.c_ubyte),
            ("SystemStatusFlag", ctypes.c_ubyte),
            ("BatteryLifeTime", wintypes.DWORD),
            ("BatteryFullLifeTime", wintypes.DWORD),
        ]

    class MemoryStatus(ctypes.Structure):
        _fields_ = [
            ("dwLength", wintypes.DWORD),
            ("dwMemoryLoad", wintypes.DWORD),
            ("ullTotalPhys", ctypes.c_ulonglong),
            ("ullAvailPhys", ctypes.c_ulonglong),
            ("ullTotalPageFile", ctypes.c_ulonglong),
            ("ullAvailPageFile", ctypes.c_ulonglong),
            ("ullTotalVirtual", ctypes.c_ulonglong),
            ("ullAvailVirtual", ctypes.c_ulonglong),
            ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
        ]

    def system_times() -> tuple[int, int, int] | None:
        parts = [wintypes.FILETIME() for _ in range(3)]
        if not kernel32.GetSystemTimes(*(ctypes.byref(part) for part in parts)):
            return None
        return tuple((p.dwHighDateTime << 32) | p.dwLowDateTime for p in parts)  # type: ignore[return-value]

    battery = None
    power = PowerStatus()
    if kernel32.GetSystemPowerStatus(ctypes.byref(power)):
        battery = parse_windows_power(
            power.ACLineStatus, power.BatteryFlag, power.BatteryLifePercent
        )
    memory = None
    ram = MemoryStatus()
    ram.dwLength = ctypes.sizeof(MemoryStatus)
    if kernel32.GlobalMemoryStatusEx(ctypes.byref(ram)) and ram.ullTotalPhys:
        memory = {"total": int(ram.ullTotalPhys), "available": int(ram.ullAvailPhys)}
    cpu = None
    first = system_times()
    time.sleep(STATUS_CPU_SAMPLE)
    second = system_times()
    if first and second:
        busy = windows_cpu_percent(first, second)
        if busy is not None:
            cpu = {"percent": busy, "cores": os.cpu_count() or 1}
    kernel32.GetTickCount64.restype = ctypes.c_ulonglong
    return {
        "battery": battery,
        "cpu": cpu,
        "memory": memory,
        "disk": _disk(),
        "uptime_seconds": int(kernel32.GetTickCount64() // 1000),
    }


def parse_hid_idle(text: str) -> int | None:
    """`ioreg -c IOHIDSystem`: whole seconds since the last key or mouse event (HIDIdleTime
    is in nanoseconds)."""
    found = re.search(r'"HIDIdleTime"\s*=\s*(\d+)', text)
    return int(found.group(1)) // 1_000_000_000 if found else None


def parse_console_locked(text: str) -> bool | None:
    """`ioreg -n Root -d1 -a`: whether the console's screen is locked (IOConsoleLocked)."""
    found = re.search(r"<key>IOConsoleLocked</key>\s*<(true|false)/>", text)
    return found.group(1) == "true" if found else None


def parse_login_session(text: str, now: float) -> tuple[int | None, bool | None]:
    """`loginctl show-session -p IdleHint -p IdleSinceHint -p LockedHint`: how long the
    session has been idle (0 when it is not), and whether it is locked."""
    values = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
    idle: int | None = None
    if values.get("IdleHint") == "no":
        idle = 0
    elif values.get("IdleHint") == "yes" and values.get("IdleSinceHint", "").isdigit():
        since = int(values["IdleSinceHint"]) / 1_000_000
        idle = max(0, int(now - since)) if since > 0 else None
    locked = {"yes": True, "no": False}.get(values.get("LockedHint", ""))
    return idle, locked


def computer_presence(
    now: float | None = None, platform: str | None = None
) -> dict[str, Any] | None:
    """Whether the user is at this computer, for the hub's "only when I'm away" (hub-api.md
    §11.3): seconds since the last key or mouse event and whether the screen is locked, each
    left out when this computer cannot tell. None when it can tell nothing. Never raises."""
    now = time.time() if now is None else now
    name = probe_platform(platform)
    idle: int | None = None
    locked: bool | None = None
    try:
        if name == "macos":
            idle = parse_hid_idle(_probe_command(["ioreg", "-c", "IOHIDSystem", "-d", "4"]) or "")
            locked = parse_console_locked(
                _probe_command(["ioreg", "-n", "Root", "-d1", "-a"]) or ""
            )
        elif name == "linux":
            session = os.environ.get("XDG_SESSION_ID")
            if session:
                shown = _probe_command(
                    ["loginctl", "show-session", session]
                    + [
                        arg
                        for key in ("IdleHint", "IdleSinceHint", "LockedHint")
                        for arg in ("-p", key)
                    ]
                )
                idle, locked = parse_login_session(shown or "", now)
    except Exception:  # noqa: BLE001 (presence is a hint: it must never break an upload)
        return None
    report: dict[str, Any] = {}
    if idle is not None:
        report["idle_seconds"] = idle
    if locked is not None:
        report["locked"] = locked
    return report or None


STATUS_PROBES: dict[str, Callable[[float], dict[str, Any]]] = {
    "macos": _macos_probes,
    "linux": _linux_probes,
    "windows": _windows_probes,
}


def computer_status(now: float | None = None, platform: str | None = None) -> dict[str, Any]:
    """What this computer is doing now, for `PUT /sessions/status`. Never raises: a probe
    that fails leaves its figures None."""
    now = time.time() if now is None else now
    name = probe_platform(platform)
    status: dict[str, Any] = {
        "os": name,
        "observed_at": iso(now),
        "battery": None,
        "cpu": None,
        "memory": None,
        "disk": None,
        "uptime_seconds": None,
    }
    probe = STATUS_PROBES.get(name)
    try:
        status.update(probe(now) if probe else {"disk": _disk()})
    except Exception:  # noqa: BLE001 (a probe that fails must never break the upload)
        status["disk"] = status["disk"] or _disk()
    return status


def status_due(state: dict[str, Any], now: float) -> bool:
    last = state.get("status") if isinstance(state.get("status"), dict) else {}
    paused = last.get("unsupported_until")
    if _finite(paused) and now < paused:
        return False
    return not (_finite(last.get("at")) and 0 <= now - last["at"] < STATUS_MIN_GAP)


def local_notes(folder: Path | None = None) -> dict[str, Any] | None:
    """Whether this computer writes notes from its own sessions (claude-code-kit's `kb
    curate`), the case as soon as the kit is there and not turned off: the last day it did
    (None: it has just started) and, when not all, the agents it reads. None: it does not, and
    the server does it. Never raises."""
    folder = folder or Path.home() / ".claude" / "kb"

    def read(name: str) -> str:
        try:
            return (folder / name).read_text(encoding="utf-8", errors="replace").strip()
        except OSError:
            return ""

    settings = dict(
        re.findall(r"(?m)^\s*(?:export\s+)?(KB_\w+)=[\"']?([^\"'\n#]*)", read("kb.env"))
    )
    until = read("curated-until")
    installed = any(
        (folder / name).exists()
        for name in ("version", "curated-until", "venv/bin/kb", "venv/Scripts/kb.exe")
    )
    if settings.get("KB_CURATE", "").strip() == "off" or not installed:
        return None
    named = settings.get("KB_CURATE_AGENTS", "").split(",")
    agents = [name.strip().lower() for name in named if name.strip()]
    version = re.match(r"(\d+)\.(\d+)", read("version"))
    if version and (int(version[1]), int(version[2])) < (1, 10):
        agents = ["claude"]  # Before 1.10 the kit read Claude Code's sessions only.
    done = until if re.fullmatch(r"\d{4}-\d{2}-\d{2}", until) else None
    return {"until": done, "agents": agents or None}


def send_status(
    paths: Paths, client: Client, machine: str, state: dict[str, Any], now: float | None = None
) -> bool:
    """`PUT /sessions/status`, at most every 15 minutes. Never raises."""
    now = time.time() if now is None else now
    if not status_due(state, now):
        return False
    body = {"machine": machine, **computer_status(now), "uploader_version": VERSION}
    body["notes"] = local_notes()
    presence = computer_presence(now)
    if presence:
        body["presence"] = presence
    try:
        client.call("PUT", "/sessions/status", body)
    except HubError as error:
        if error.status == 404:
            state["status"] = {"at": now, "unsupported_until": now + STATUS_UNSUPPORTED_PAUSE}
        else:
            log(paths, f"status: {error}")
        return False
    except Unreachable as error:
        log(paths, f"status: {error}")
        return False
    state["status"] = {"at": now}
    return True


# --- Open sessions ---------------------------------------------------------------------


def alive(pid: Any) -> bool:
    try:
        number = int(pid)
    except (TypeError, ValueError):
        return False
    if number <= 0:
        return False
    if os.name == "nt":
        return _alive_on_windows(number)
    try:
        os.kill(number, 0)
    except PermissionError:
        return True
    except OSError:
        return False
    return True


def _alive_on_windows(number: int) -> bool:
    """os.kill(pid, 0) would end the process on Windows: ask the kernel instead. Needs a
    native Windows Python: under MSYS or Cygwin os.name is "posix" and pids differ."""
    import ctypes
    from ctypes import wintypes

    if number > 0xFFFFFFFF:
        return False
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)  # type: ignore[attr-defined]
    kernel32.OpenProcess.restype = wintypes.HANDLE
    kernel32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    kernel32.GetExitCodeProcess.restype = wintypes.BOOL
    kernel32.GetExitCodeProcess.argtypes = (wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD))
    kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
    process_query_limited_information, still_active, access_denied = 0x1000, 259, 5
    handle = kernel32.OpenProcess(process_query_limited_information, False, number)
    if not handle:
        # Another account's process: it exists.
        return ctypes.get_last_error() == access_denied  # type: ignore[attr-defined]
    code = wintypes.DWORD()
    try:
        ok = kernel32.GetExitCodeProcess(handle, ctypes.byref(code))
    finally:
        kernel32.CloseHandle(handle)
    return bool(ok) and code.value == still_active


def open_sessions(paths: Paths, hook: dict[str, Any] | None = None) -> list[str]:
    """The sessions running now, from Claude Code's registry (~/.claude/sessions/<pid>.json)."""
    found = set()
    for record in paths.registry_glob():
        data = read_json(record, {})
        if isinstance(data, dict) and data.get("sessionId") and alive(data.get("pid")):
            found.add(str(data["sessionId"]))
    if hook and hook.get("session_id"):
        if hook.get("hook_event_name") == "SessionEnd":
            found.discard(str(hook["session_id"]))
        else:
            found.add(str(hook["session_id"]))
    return sorted(value for value in found if SESSION_ID.fullmatch(value))


def send_open(
    paths: Paths,
    hook: dict[str, Any] | None,
    budget: float,
    states: dict[str, str] | None = None,
) -> dict[str, Any]:
    """`PUT /sessions/open`; `states` (session id to running, waiting, silent or cut) is for
    a computer that tells where its sessions stand, as the coder does."""
    try:
        found = settings(paths)
    except ValueError as error:
        log(paths, f"open: bad Hub URL: {error}")
        return {"ok": False, "reason": "bad_url", "error": str(error)}
    if found is None:
        log(paths, "open: not paired yet (no Hub URL or token)")
        return {"ok": False, "reason": "not_paired"}
    sessions = open_sessions(paths, hook)
    client = Client(found.url, found.token, lambda: budget)
    try:
        body: dict[str, Any] = {"machine": found.machine, "open": sessions}
        if states is not None:
            body["states"] = {k: v for k, v in states.items() if SESSION_ID.fullmatch(k)}
        client.call("PUT", "/sessions/open", body)
    except (HubError, Unreachable) as error:
        log(paths, f"open: {error}")
        return {"ok": False, "error": str(error)}
    remember_origin(paths, found, client)
    return {"ok": True, "open": sessions}


# --- A session's own line and phase (API §8.19) -----------------------------------------

PHASES = ("todo", "in_progress", "in_review", "done")


def send_progress(
    paths: Paths,
    session_id: str,
    line: str | None = None,
    phase: str | None = None,
    clear: bool = False,
    budget: float = BUDGET_SECONDS,
) -> dict[str, Any]:
    """`PUT /sessions/{id}/progress`: what a session says of itself, as text for the app. The
    hub redacts it, cuts it at 140 characters and acts on none of it."""
    if not SESSION_ID.fullmatch(session_id):
        return {"ok": False, "error": "not a session id"}
    try:
        found = settings(paths)
    except ValueError as error:
        return {"ok": False, "reason": "bad_url", "error": str(error)}
    if found is None:
        return {"ok": False, "reason": "not_paired"}
    body: dict[str, Any] = {"machine": found.machine}
    if clear:
        body["clear"] = True
    if line is not None:
        body["line"] = redact(line)
    if phase is not None:
        body["phase"] = phase
    client = Client(found.url, found.token, lambda: budget)
    try:
        answer = client.call("PUT", f"/sessions/{session_id}/progress", body)
    except (HubError, Unreachable) as error:
        log(paths, f"progress: {error}")
        return {"ok": False, "error": str(error)}
    return {"ok": True, **answer}


# --- The live state of a terminal session (API §8.7) -------------------------------------

# Claude Code's StopFailure errors that need the user to sign in again.
AUTH_ERRORS = ("authentication_failed", "oauth_org_not_allowed", "cloud_credential_error")
# Tools that wait for the user by themselves, and why.
ASKING_TOOLS = {"AskUserQuestion": "question", "ExitPlanMode": "plan"}
NOTIFICATION_WAITS = {
    "permission_prompt": "permission",
    "elicitation_dialog": "question",
    "elicitation_url_dialog": "question",
    "agent_needs_input": "input",
    "auth_storage_failure": "auth",
}
_TOOL_NAME = re.compile(r"[A-Za-z0-9_.:@-]{1,100}")


def live_state(hook: dict[str, Any], last: dict[str, Any] | None) -> tuple | None:
    """(state, reason, tool) a hook's event says the session is in, or None when it says
    nothing new. ``last`` is what this computer sent last for the session. Only the event's
    name, its tool's name and its type are read: never a prompt, a command or a message."""
    event = hook.get("hook_event_name")
    tool = hook.get("tool_name") if isinstance(hook.get("tool_name"), str) else None
    tool = tool if tool and _TOOL_NAME.fullmatch(tool) else None
    last = last or {}
    if event == "UserPromptSubmit":
        return ("working", None, None)
    if event == "PreToolUse":
        # Only a tool that asks the user is news: any other tool is the turn going on.
        return ("needs_you", ASKING_TOOLS[tool], tool) if tool in ASKING_TOOLS else None
    if event == "PermissionRequest":
        return ("needs_you", ASKING_TOOLS.get(tool or "", "permission"), tool)
    if event in ("PostToolUse", "PostToolUseFailure"):
        # Tools run side by side: another one ending does not answer the prompt shown.
        if last.get("state") == "needs_you" and last.get("tool") and last["tool"] != tool:
            return None
        return ("working", None, None)
    if event == "Notification":
        kind = hook.get("notification_type")
        if kind in NOTIFICATION_WAITS:
            reason = NOTIFICATION_WAITS[kind]
            same = last.get("state") == "needs_you" and last.get("reason") == reason
            return ("needs_you", reason, last.get("tool") if same else None)
        if kind == "idle_prompt" and last.get("state") == "working":
            # The turn ended without a Stop (an interrupt): Claude waits for the next prompt.
            return ("done", None, None)
        if kind == "auth_success" and last.get("reason") == "auth":
            return ("idle", None, None)
        return None
    if event == "Stop":
        return ("done", None, None)
    if event == "StopFailure":
        if hook.get("error") in AUTH_ERRORS:
            return ("needs_you", "auth", None)
        return ("failed", None, None)
    if event in ("Interrupt", "SessionEnd"):
        return ("idle", None, None)
    return None


def _live_due(found: tuple, last: dict[str, Any] | None, now: float) -> bool:
    """A change goes at once; the same state again only as a heartbeat (working every two
    minutes, a wait or an end every ten), so a turn's many tool calls send one request."""
    if not last or (last.get("state"), last.get("reason")) != found[:2]:
        return True
    sent_at = last.get("sent_at") if _finite(last.get("sent_at")) else 0.0
    gap = LIVE_HEARTBEAT if found[0] == "working" else LIVE_REPEAT
    return now - sent_at >= gap


def _uploaded(paths: Paths, session_id: str) -> bool:
    streams = load_state(paths).get("streams") or {}
    return any(
        isinstance(r, dict) and r.get("session_id") == session_id and r.get("sent")
        for r in streams.values()
    )


def send_live(
    paths: Paths, hook: dict[str, Any], budget: float, now: float | None = None
) -> dict[str, Any]:
    """`POST /sessions/live` with what this hook's event says of its session, throttled
    and coalesced (``_live_due``). Never raises. A run from the app (the runner sets
    LINEUP_RUNNER) reports itself through the runner, so it is left alone here."""
    now = time.time() if now is None else now
    deadline = time.monotonic() + budget
    if os.environ.get("LINEUP_RUNNER") == "1":
        return {"ok": False, "reason": "runner"}
    session_id = str(hook.get("session_id") or "")
    if not SESSION_ID.fullmatch(session_id):
        return {"ok": False, "reason": "no_session"}
    found = live_state(hook, _kept_live(paths)[1].get(session_id))
    told = report_live(paths, session_id, found, str(hook.get("cwd") or ""), deadline, now)
    # A session never uploaded yet shows in the app's list only once its transcript is in:
    # send it now rather than at the end of its first answer.
    left = deadline - time.monotonic()
    if told["ok"] and hook.get("hook_event_name") not in ("Stop", "SessionEnd") and left > 0.5:
        if not _uploaded(paths, session_id):
            upload(paths, budget=left, first=session_id)
    return told


def _kept_live(paths: Paths) -> tuple[dict[str, Any], dict[str, dict[str, Any]]]:
    """What ``live.json`` holds, and in it the state last sent of each session."""
    kept = read_json(paths.live, {})
    kept = kept if isinstance(kept, dict) else {}
    sessions = kept.get("sessions") if isinstance(kept.get("sessions"), dict) else {}
    return kept, {k: v for k, v in sessions.items() if isinstance(v, dict)}


def report_live(
    paths: Paths, session_id: str, found: tuple | None, cwd: str, deadline: float, now: float
) -> dict[str, Any]:
    """Sends the state (state, reason, tool) of a session of this computer when it is news
    (``_live_due``). Never raises."""
    kept, sessions = _kept_live(paths)
    last = sessions.get(session_id)
    if found is None or (found[0] == "idle" and last is None):
        return {"ok": False, "reason": "nothing"}
    if not _live_due(found, last, now):
        return {"ok": False, "reason": "throttled"}
    paused = kept.get("unsupported_until")
    if _finite(paused) and now < paused:
        return {"ok": False, "reason": "unsupported"}
    recent = [t for t in kept.get("sent") or [] if _finite(t) and now - t < 60]
    if len(recent) >= LIVE_PER_MINUTE:
        log(paths, "live: over the limit of a minute, skipped")
        return {"ok": False, "reason": "limit"}
    try:
        settings_found = settings(paths)
    except ValueError as error:
        log(paths, f"live: bad Hub URL: {error}")
        return {"ok": False, "reason": "bad_url"}
    if settings_found is None:
        return {"ok": False, "reason": "not_paired"}
    retry_at = load_state(paths).get("retry_at")
    if _finite(retry_at) and retry_at > now:
        return {"ok": False, "reason": "retry_later"}
    state, reason, tool = found
    event: dict[str, Any] = {"session_id": session_id, "state": state, "at": _iso_ms(now)}
    presence = computer_presence(now) if state in ("done", "failed") else None
    if reason:
        event["reason"] = reason
        if tool:
            event["tool"] = tool
    repo = repo_of(cwd)[0]
    if repo:
        event["repo"] = safe_text(repo)[:120]
    client = Client(
        settings_found.url, settings_found.token, lambda: max(0.25, deadline - time.monotonic())
    )
    sent: dict[str, Any] = {"machine": settings_found.machine, "events": [event]}
    if presence:
        sent["presence"] = presence
    try:
        client.call("POST", "/sessions/live", sent)
    except HubError as error:
        if error.status == 404:
            kept["unsupported_until"] = now + LIVE_UNSUPPORTED_PAUSE
            _keep_live(paths, kept)
        else:
            log(paths, f"live: {error}")
        return {"ok": False, "reason": "refused", "status": error.status}
    except Unreachable as error:
        log(paths, f"live: {error}")
        return {"ok": False, "reason": "unreachable"}
    if state == "idle":
        sessions.pop(session_id, None)
    else:
        sessions[session_id] = {"state": state, "reason": reason, "tool": tool, "sent_at": now}
    kept["sessions"] = {
        k: v
        for k, v in sessions.items()
        if isinstance(v, dict) and _finite(v.get("sent_at")) and now - v["sent_at"] < 86400
    }
    kept["sent"] = [*recent, now]
    _keep_live(paths, kept)
    return {"ok": True, "event": event}


def _iso_ms(ts: float) -> str:
    moment = datetime.fromtimestamp(ts, timezone.utc)
    return moment.strftime("%Y-%m-%dT%H:%M:%S.") + f"{moment.microsecond // 1000:03d}Z"


def _keep_live(paths: Paths, kept: dict[str, Any]) -> None:
    try:
        write_json(paths.live, kept)
    except OSError as error:
        log(paths, f"live: {error}")


# --- The agents without hooks: what changed, and what each session does ------------------
#
# Claude Code tells this script itself, through its hooks. The other agents are looked at
# from the background program (session_remote.py run): their transcripts' size and time every
# few seconds, the end of the ones that changed, and an upload when there is something to
# send. What a transcript shows is a turn going on or ended, never a permission prompt: that
# one comes from Codex's own hook (session_remote.py codex-permission).

WATCH_EVERY = 15.0
# A transcript that keeps growing is sent this often; the end of a turn is sent at once.
WATCH_UPLOAD_GAP = 45.0
WATCH_RETRY = 60.0
MAX_HURRIED = 3
# How long after its last line a turn still counts as going on (the hub's own limit), and how
# late the end of one this program never saw begin is still said.
WORKING_FOR = 600.0
ENDED_LATELY = 120.0
# An end the hub could not be told is kept this long; and what may pass by itself.
UNTOLD_FOR = 3600.0
_TOLD_LATER = ("unreachable", "refused", "limit", "retry_later")
# Every transcript is looked at this often, and at each look only those written this lately.
WATCH_FULL = 600.0
WATCH_ACTIVE = 86400.0
TAIL_BYTES = 512 * 1024


def _tail(source: Source) -> list[dict[str, Any]]:
    """The last whole lines of a transcript, parsed."""
    size = source.size()
    with source.open() as fh:
        if size > TAIL_BYTES:
            fh.seek(size - TAIL_BYTES)
            fh.readline()
        lines = fh.read().split(b"\n")[:-1]
    return [entry for entry in map(parse, lines) if isinstance(entry, dict)]


def codex_turn(entries: list[dict[str, Any]]) -> tuple[str | None, float | None]:
    state, at = None, None
    for entry in entries:
        payload = entry.get("payload")
        event = payload.get("type") if entry.get("type") == "event_msg" else None
        if event in ("task_complete", "turn_complete"):
            state = "done"
        elif event == "turn_aborted":
            state = "idle"
        elif event in ("task_started", "turn_started"):
            state = "working"
        elif state in ("done", "idle"):
            # What Codex writes between two turns (counts, settings) starts none.
            continue
        elif entry.get("type") not in ("session_meta", "world_state"):
            state = "working"
        at = _epoch(entry.get("timestamp")) or at
    return state, at


def gemini_turn(entries: list[dict[str, Any]]) -> tuple[str | None, float | None]:
    state, at = None, None
    for entry in entries:
        kind = entry.get("type")
        if kind == "user":
            if state is None and not _gemini_typed(entry).strip():
                continue
            state = "working"
        elif kind == "gemini":
            answered = _parts_text(entry.get("content")).strip() and not entry.get("toolCalls")
            state = "done" if answered else "working"
        elif kind == "error":
            state = "failed"
        elif kind == "info" and "cancel" in _parts_text(entry.get("content")).lower():
            state = "idle"
        else:
            continue
        at = _epoch(entry.get("timestamp")) or at
    return state, at


def copilot_turn(entries: list[dict[str, Any]]) -> tuple[str | None, float | None]:
    state, at, asked = None, None, False
    for entry in entries:
        kind, data = str(entry.get("type")), entry.get("data")
        if entry.get("agentId"):
            continue
        if kind == "assistant.message":
            asked = isinstance(data, dict) and bool(data.get("toolRequests"))
            state = "working"
        elif kind == "assistant.turn_end":
            state = "working" if asked else "done"
        elif kind == "session.error":
            state = "failed"
        elif kind == "abort" or (kind == "session.shutdown" and state == "working"):
            state = "idle"
        elif kind == "user.message" or kind.startswith(("assistant.turn_start", "tool.")):
            state = "working"
        else:
            continue
        at = _epoch(entry.get("timestamp")) or at
    return state, at


def cursor_turn(path: Path) -> tuple[str | None, float | None]:
    """Its lines carry no time: the last one tells, at the time the file was written."""
    last = None
    for entry in _tail(Source(path, "", "", "main")):
        last = entry if entry.get("role") in ("user", "assistant") else last
    if last is None:
        return None, None
    body = last.get("message")
    blocks = body.get("content") if isinstance(body, dict) else None
    uses = any(
        isinstance(b, dict) and b.get("type") == "tool_use"
        for b in (blocks if isinstance(blocks, list) else [])
    )
    working = last["role"] == "user" or uses
    return ("working" if working else "done"), path.stat().st_mtime


def opencode_turn(message: dict[str, Any], changed: float) -> tuple[str | None, float | None]:
    if message.get("role") == "user":
        return "working", changed
    error = message.get("error")
    if error:
        name = error.get("name") if isinstance(error, dict) else None
        return ("idle" if name == "MessageAbortedError" else "failed"), changed
    ended = _opencode_settled(message) and message.get("finish") not in ("tool-calls", "unknown")
    return ("done" if ended else "working"), changed


def _opencode_last(source: Source) -> dict[str, Any]:
    native = source.key.split("/", 1)[1]
    if source.path.name == "opencode.db":
        with contextlib.closing(_opencode_open(source.path)) as db:
            row = db.execute(
                "SELECT data FROM message WHERE session_id = ? "
                "ORDER BY time_created DESC, id DESC LIMIT 1",
                (native,),
            ).fetchone()
        return _opencode_json(row[0]) if row else {}
    files = (source.path.parents[2] / "message" / native).glob("*.json")
    return read_json(max(files, key=lambda f: f.stem), {})


def turn_of(source: Source) -> tuple[str | None, float | None]:
    """What a session's transcript says it does (working, done, failed, idle; None when it says
    nothing) and when that was written."""
    if source.kind == "cursor":
        return cursor_turn(source.path)
    if source.kind == "opencode":
        return opencode_turn(_opencode_last(source), source.stamp or 0.0)
    read = {"codex": codex_turn, "gemini": gemini_turn, "copilot": copilot_turn}[source.kind]
    return read(_tail(source))


def _scripted(source: Source) -> bool:
    """A run nobody sits in front of (``codex exec`` or ``opencode run`` typed in a script, a
    coding job): its turns are no news. A session the app started is one too, and stays."""
    if source.facts.get("entrypoint") == "opencode-run":
        return True
    if source.kind != "codex" or source.native_id:
        return False
    meta = codex_meta(source.path)
    exec_run = str(meta.get("entrypoint") or "").startswith("codex-exec")
    return exec_run or bool(meta.get("codex_skip"))


def _agent_marks(paths: Paths, now: float) -> list[Any]:
    """What changes when an agent other than Codex has a new session, without listing them: the
    time of the folders a session is made in, of OpenCode's database and its log, and of the
    ids the runner keeps. A folder touched in the last minute counts as changing still (the
    transcript may come after its folder), an older OpenCode's files every minute."""
    folders = [paths.home / OWN_TRANSCRIPTS]
    if paths.gemini is not None:
        folders += [paths.gemini / "tmp", *(paths.gemini / "tmp").glob("*/chats")]
    if paths.copilot is not None:
        folders.append(paths.copilot / "session-state")
    if paths.cursor is not None:
        projects = paths.cursor / "projects"
        folders += [projects, *projects.glob("*/agent-transcripts")]
    files = [paths.home / "acp-sessions.json"]
    marks: list[Any] = []
    if paths.opencode is not None:
        database = paths.opencode / "opencode.db"
        files += [database, database.with_name("opencode.db-wal")]
        if not database.exists() and (paths.opencode / "storage").is_dir():
            marks.append(int(now // 60))
    for place in [*folders, *files]:
        with contextlib.suppress(OSError):
            stat = place.stat()
            recent = place in folders and abs(now - stat.st_mtime) < 60
            marks.append((str(place), stat.st_mtime_ns, stat.st_size, now if recent else 0))
    return marks


class AgentWatch:
    """The sessions of the agents that call no hook, looked at every ``WATCH_EVERY`` seconds
    by the background program. ``driven`` says whether the runner itself ran the session until
    then (it tells the hub what those do); ``send`` starts an upload."""

    def __init__(
        self,
        paths: Paths,
        send: Callable[[], None],
        driven: Callable[[str, float], bool] = lambda session_id, at: False,
    ) -> None:
        self.paths, self.send, self.driven = paths, send, driven
        self.seen: dict[str, tuple[float, int]] | None = None
        self.waiting = True
        self.sent_at = 0.0
        self.sources: dict[str, Source] = {}
        self.full_at = 0.0
        self.marks: Any = None
        # The ends of turns the hub was not told yet.
        self.untold: set[str] = set()
        # In how many uploads each transcript that changed went.
        self.tried: dict[str, int] = {}

    def _refresh(self, now: float) -> set[str]:
        """Brings ``sources`` up to date; the keys of those to look at. Every transcript now and
        then; in between only the recent ones, Codex's new days, and the other agents' folders
        when something was added there: a history of years costs nothing."""
        before = self.seen or {}
        marks = _agent_marks(self.paths, now)
        full = not 0 <= now - self.full_at < WATCH_FULL
        looked = {k for k in self.sources if now - before.get(k, (0.0, 0))[0] < WATCH_ACTIVE}
        if full:
            self.full_at = now
            found = discover_codex(self.paths)
        else:
            days = [time.strftime("%Y/%m/%d", time.localtime(now + d * 86400)) for d in (-1, 0, 1)]
            found = discover_codex(self.paths, days)
        others = full or marks != self.marks
        unread: dict[str, str] = {}
        if others:
            streams = None
            if (self.paths.home / OWN_TRANSCRIPTS).is_dir():
                streams = load_state(self.paths)["streams"]
            found += discover_acp_agents(self.paths, streams, unread)[0]
            self.marks = None if unread else marks
        kept = {
            key: source
            for key, source in self.sources.items()
            if (not full if key.startswith("codex/") else not others or source.kind in unread)
        }
        fresh = {source.key: source for source in found}
        for key in looked & (kept.keys() - fresh.keys()):
            if kept[key].kind == "cursor" and kept[key].load:
                with contextlib.suppress(OSError):
                    _stamp_cursor(kept[key])
        self.sources = {**kept, **fresh}
        return (looked & self.sources.keys()) | fresh.keys()

    def look(self, now: float | None = None) -> None:
        """One look: nothing is read of a transcript that did not change."""
        now = time.time() if now is None else now
        if settings(self.paths) is None:
            return
        looked = self._refresh(now)
        sources = list(self.sources.values())
        signatures = {k: v for k, v in (self.seen or {}).items() if k in self.sources}
        changed = []
        for key in looked:
            try:
                signature = self.sources[key].signature()
            except OSError:
                signatures.pop(key, None)
                continue
            if signatures.get(key) != signature:
                signatures[key] = signature
                changed.append(self.sources[key])
        first, self.seen = self.seen is None, signatures
        ended = False
        for source in changed:
            if now - signatures[source.key][0] < WORKING_FOR:
                ended = self._tell(source, now) or ended
        for key in self.untold - {source.key for source in changed}:
            if key in self.sources:
                ended = self._tell(self.sources[key], now) or ended
        self.untold &= self.sources.keys()
        self.waiting = self.waiting or bool(changed)
        gap = WATCH_UPLOAD_GAP if changed else WATCH_RETRY
        due = first or ended or not 0 <= now - self.sent_at < gap
        if self.waiting and (due or self._unheard_of(changed, now)):
            self.sent_at = now
            for source in changed:
                self.tried[source.key] = self.tried.get(source.key, 0) + 1
            self.send()
            self.waiting = self._left(sources, now)

    def _tell(self, source: Source, now: float) -> bool:
        """Says what the session does; whether its turn ended. An end the hub did not take is
        said again at the next looks, for an hour."""
        late = source.key in self.untold
        self.untold.discard(source.key)
        if source.key.startswith("acp/") or _scripted(source) or _left_out(source):
            return False
        try:
            state, at = turn_of(source)
        except Exception as error:  # noqa: BLE001 (another agent's file: never in the way)
            log(self.paths, f"live: {source.key} not read: {type(error).__name__}: {error}")
            return False
        if state is None:
            return False
        at = at or now
        if self.driven(source.session_id, at):
            return False
        last = _kept_live(self.paths)[1].get(source.session_id)
        ended_late = state != "working" and now - at > ENDED_LATELY and not late
        if last is None and (state == "idle" or ended_late):
            return False
        if now - at > (UNTOLD_FOR if late and state != "working" else WORKING_FOR):
            return False
        if last and last.get("state") == "needs_you" and at <= (last.get("sent_at") or 0.0):
            # Nothing was written since it asked: it still waits.
            return False
        cwd = source.cwd or source.facts.get("cwd")
        if cwd is None and source.kind == "codex":
            cwd = codex_meta(source.path).get("cwd")
        told = report_live(
            self.paths,
            source.session_id,
            (state, None, None),
            str(cwd or ""),
            time.monotonic() + BUDGET_SECONDS,
            now,
        )
        if state != "working" and told.get("reason") in _TOLD_LATER:
            self.untold.add(source.key)
        return state != "working" and told["ok"]

    def _unheard_of(self, changed: list[Source], now: float) -> bool:
        """Whether one of the transcripts just written is new to the hub: it goes at once, so
        its session shows. Again, a few times, when it was read and had nothing to send yet;
        never when the hub did not take it."""
        new = [
            source
            for source in changed
            if now - self.seen[source.key][0] < WATCH_UPLOAD_GAP
            if self.tried.get(source.key, 0) < MAX_HURRIED
        ]
        if not new:
            return False
        state = load_state(self.paths)
        records = [(s, state["streams"].get(s.key)) for s in _without(new, state)]
        return any(
            not record.get("sent") if record else source.key not in self.tried
            for source, record in records
        )

    def _left(self, sources: list[Source], now: float) -> bool:
        """Whether something still waits to be sent (the hub was away, the send was cut)."""
        state = load_state(self.paths)
        since = state.get("since") or now - FIRST_RUN_WINDOW
        left = _candidates(_without(sources, state), state["streams"], since, None, now)
        return bool(left)


# --- Installing the hooks ----------------------------------------------------------------

# Each hook this script adds to ~/.claude/settings.json: (event, matcher, command, async).
# Claude Code before 2.1.335 has no Interrupt event; those are added only when the version
# is known to have them.
LIVE_EVENTS = (
    ("UserPromptSubmit", None),
    ("PreToolUse", "AskUserQuestion|ExitPlanMode"),
    ("PermissionRequest", None),
    ("PostToolUse", None),
    ("Notification", None),
    ("Stop", None),
    ("SessionEnd", None),
)
NEWER_EVENTS = (("StopFailure", None), ("Interrupt", None))
NEWER_SINCE = (2, 1, 335)
OWN_SCRIPT = "session_upload.py"


def own_command(subcommand: str) -> str:
    script = Path(__file__).resolve()
    python = "py -3 -I" if os.name == "nt" else "python3 -I"
    return f'{python} "{script.as_posix()}" {subcommand} --hook'


def claude_version() -> tuple[int, ...] | None:
    """Claude Code's version on this computer, None when it cannot be read."""
    found = shutil.which("claude")
    if not found:
        return None
    try:
        done = subprocess.run(  # noqa: S603 (the user's own Claude Code, --version only)
            [found, "--version"], capture_output=True, text=True, timeout=10, check=False
        )
    except (OSError, subprocess.SubprocessError):
        return None
    match = re.search(r"(\d+)\.(\d+)\.(\d+)", done.stdout or "")
    return tuple(int(part) for part in match.groups()) if match else None


def wanted_hooks(version: tuple[int, ...] | None) -> list[tuple[str, str | None, str, bool]]:
    hooks = [
        ("Stop", None, own_command("upload"), False),
        ("SessionStart", None, own_command("open"), False),
        ("SessionEnd", None, own_command("open"), False),
    ]
    events = list(LIVE_EVENTS)
    if version is not None and version >= NEWER_SINCE:
        events += NEWER_EVENTS
    hooks += [(event, matcher, own_command("live"), True) for event, matcher in events]
    return hooks


def _is_own(entry: Any, subcommand: str | None = None) -> bool:
    command = entry.get("command") if isinstance(entry, dict) else None
    if not isinstance(command, str) or OWN_SCRIPT not in command:
        return False
    return subcommand is None or f" {subcommand} " in f" {command} "


def _write_settings(path: Path, settings_data: dict[str, Any]) -> None:
    temporary = path.with_name(f"{path.name}.{os.getpid()}.tmp")
    temporary.write_text(json.dumps(settings_data, indent=2, ensure_ascii=False) + "\n", "utf-8")
    os.replace(temporary, path)


def install_hooks(claude: Path, version: tuple[int, ...] | None = None) -> list[str]:
    """Adds this script's hooks to settings.json next to the user's own, which stay as they
    are; a hook of this script already there is left alone. A copy of the file is kept as
    settings.json.before-session-upload first. Answers what was added."""
    path = claude / "settings.json"
    data = read_json(path, None) if path.exists() else {}
    if not isinstance(data, dict):
        raise SystemExit(f"{path} is not a JSON object: add the hooks by hand (README).")
    hooks = data.get("hooks") if isinstance(data.get("hooks"), dict) else {}
    added = []
    for event, matcher, command, background in wanted_hooks(version):
        groups = hooks.get(event) if isinstance(hooks.get(event), list) else []
        subcommand = command.split()[-2]
        if any(
            _is_own(entry, subcommand)
            for group in groups
            if isinstance(group, dict)
            for entry in group.get("hooks") or []
        ):
            continue
        entry: dict[str, Any] = {"type": "command", "command": command, "timeout": 10}
        if background:
            entry["async"] = True
        group: dict[str, Any] = {"hooks": [entry]}
        if matcher:
            group["matcher"] = matcher
        hooks[event] = [*groups, group]
        added.append(f"{event} ({subcommand})")
    if not added:
        return []
    if path.exists():
        shutil.copyfile(path, path.with_name("settings.json.before-session-upload"))
    data["hooks"] = hooks
    path.parent.mkdir(parents=True, exist_ok=True)
    _write_settings(path, data)
    return added


def uninstall_hooks(claude: Path) -> list[str]:
    """Takes this script's hooks out of settings.json; every other hook stays."""
    path = claude / "settings.json"
    data = read_json(path, None)
    hooks = data.get("hooks") if isinstance(data, dict) else None
    if not isinstance(hooks, dict):
        return []
    removed = []
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept_groups = []
        for group in groups:
            entries = group.get("hooks") if isinstance(group, dict) else None
            if not isinstance(entries, list):
                kept_groups.append(group)
                continue
            mine = [e for e in entries if _is_own(e)]
            removed += [f"{event} ({e['command'].split()[-2]})" for e in mine]
            others = [e for e in entries if not _is_own(e)]
            if others:
                kept_groups.append({**group, "hooks": others})
        if kept_groups:
            hooks[event] = kept_groups
        else:
            del hooks[event]
    if removed:
        if not hooks:
            data.pop("hooks")
        _write_settings(path, data)
    return removed


# --- Pairing and status ----------------------------------------------------------------


def pair(
    paths: Paths, url: str, code: str, name: str | None, machine: str | None
) -> dict[str, Any]:
    base = check_url(url)
    config = {"machine": machine} if machine else {}
    machine = machine_name(paths, config)
    body = {
        "code": code.strip(),
        "name": (name or machine)[:60],
        "platform": platform_name(),
        "machine": machine,
        "app_version": f"session-upload {VERSION}",
    }
    answer = Client(base).call("POST", "/devices/pair", body)
    token = str(answer.get("token") or "")
    if not token:
        raise HubError(502, "upstream", "the Hub answered without a token")
    write_private(paths.token, f"{token}\n{origin_of(base)}\n")
    device = answer.get("device") if isinstance(answer.get("device"), dict) else {}
    write_json(paths.config, {"url": base, "machine": machine, "device_id": device.get("id")})
    return {"machine": machine, "device": device}


def _ago(stamp: str | None, now: float) -> str:
    if not stamp:
        return "never"
    try:
        then = datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return str(stamp)
    seconds = max(0, int(now - then.timestamp()))
    if seconds < 60:
        return "just now"
    if seconds < 3600:
        return f"{seconds // 60} min ago"
    if seconds < 86400:
        return f"{seconds // 3600} h ago"
    days = seconds // 86400
    return f"{days} d ago"


def _count(n: int, one: str, many: str) -> str:
    return f"{n} {one if n == 1 else many}"


def status(paths: Paths, check: bool = False) -> dict[str, Any]:
    config = read_json(paths.config, {})
    config = config if isinstance(config, dict) else {}
    state = load_state(paths)
    sources = discover_all(paths)
    streams = state["streams"]
    _prune(streams, sources, paths.project_roots())
    sources += discover_codex(paths) + discover_acp_agents(paths, streams)[0]
    now = time.time()
    since = state.get("since") or now - FIRST_RUN_WINDOW
    waiting = len(_candidates(_without(sources, state), streams, since, None, now))
    token = load_token(paths)
    retry_at = state.get("retry_at")
    pausing = retry_at is not None and retry_at > now
    report: dict[str, Any] = {
        "machine": machine_name(paths, config),
        "url": os.environ.get(URL_OVERRIDE) or config.get("url"),
        "token": bool(token),
        "token_private": _private(paths.token) if token else None,
        "home": str(paths.home),
        "home_private": _private(paths.home),
        "since": iso(since),
        "tracked": len(streams),
        "sessions": len({str(r.get("session_id")) for r in streams.values() if r.get("sent")}),
        "waiting": waiting,
        "refused": sum(1 for r in streams.values() if backing_off(r, now)),
        "retry_at": iso(retry_at) if pausing else None,
        "retry_reason": state.get("retry_reason") if pausing else None,
        "last_run": state.get("last_run"),
        "last_sent": state.get("last_sent"),
        "last_ok": state.get("last_ok"),
        "last_error": state.get("last_error"),
        # Without Claude Code here there is no status line to wrap.
        "claude": (paths.claude / "settings.json").exists() or paths.projects.is_dir(),
        "limits": read_limits(paths, now),
        "codex_limits": read_limits(paths, now, codex=True),
        "log": str(paths.log),
    }
    if check:
        try:
            found = settings(paths)
        except ValueError as error:
            found = None
            report["check"] = {"ok": False, "message": f"address refused ({error})"}
        if found is None:
            report.setdefault("check", {"ok": False, "message": "not paired"})
        else:
            client = Client(found.url, found.token, lambda: 10.0)
            try:
                me = client.call("GET", "/devices/me")
                remember_origin(paths, found, client)
                device = me.get("device") or {}
                report["check"] = {"ok": True, "device": device.get("name"), "id": device.get("id")}
            except (HubError, Unreachable) as error:
                report["check"] = {"ok": False, "message": str(error)}
    return report


def _private(path: Path) -> bool | None:
    """Whether only this account can read the file or folder; None where modes do not
    apply (Windows) or it does not exist."""
    if os.name == "nt":
        return None
    try:
        return (path.stat().st_mode & 0o077) == 0
    except OSError:
        return None


def render_status(report: dict[str, Any], now: float | None = None) -> str:
    now = now or time.time()
    rows: list[tuple[str, str]] = []
    rows.append(("Hub", report.get("url") or "not set up · run 'pair'"))
    if not report["token"]:
        held = "missing · run 'pair'"
    elif report.get("token_private") is False:
        held = "present · readable by other accounts (chmod 600)"
    else:
        held = "present"
    rows.append(("Token", held))
    if report.get("home_private") is False:
        rows.append(("Folder", f"{report['home']} · readable by other accounts (chmod 700)"))
    sent = report.get("last_sent") or {}
    if sent:
        what = (
            f"{_count(sent.get('streams', 0), 'transcript', 'transcripts')}, "
            f"{_count(sent.get('messages', 0), 'message', 'messages')}"
        )
        rows.append(("Last send", f"{_ago(sent.get('at'), now)} · {what}"))
    else:
        rows.append(("Last send", "never"))
    last = report.get("last_run") or {}
    if last:
        left = last.get("left") or 0
        rest = f" · {_count(left, 'transcript left', 'transcripts left')}" if left else ""
        rows.append(("Last run", f"{_ago(last.get('at'), now)}{rest}"))
    error = report.get("last_error")
    if error and (not report.get("last_ok") or str(error.get("at", "")) > report["last_ok"]):
        rows.append(("Error", f"{_ago(error.get('at'), now)} · {error.get('message')}"))
    if report.get("retry_at"):
        why = (
            "hub unreachable, next try after"
            if report.get("retry_reason") == "unreachable"
            else "the hub asked to wait until"
        )
        rows.append(("Paused", f"{why} {report['retry_at']}"))
    sessions = _count(report["sessions"], "session sent", "sessions sent")
    refused = report.get("refused") or 0
    rest = f" · {refused} refused by the hub, tried again tomorrow" if refused else ""
    rows.append(("Tracked", f"{sessions} · {report['waiting']} waiting{rest}"))
    limits = report.get("limits")
    if isinstance(limits, dict):
        shown = [
            f"{name.replace('_', ' ')} {limits[name]['used_percentage']:g}%"
            for name in LIMIT_WINDOWS
            if name in limits
        ]
        seen = f"{_ago(iso(limits['observed_at']), now)} ({limits['source']})"
        rows.append(("Plan usage", f"{', '.join(shown) or 'no window running'} · seen {seen}"))
    elif report.get("claude", True):
        rows.append(("Plan usage", "not seen · wrap the status line (statusline.py install)"))
    codex_limits = report.get("codex_limits")
    if isinstance(codex_limits, dict):
        shown = [
            f"{name.replace('_', ' ')} {codex_limits[name]['used_percentage']:g}%"
            for name in LIMIT_WINDOWS
            if name in codex_limits
        ]
        seen = _ago(iso(codex_limits["observed_at"]), now)
        rows.append(("Codex usage", f"{', '.join(shown) or 'no window running'} · seen {seen}"))
    check = report.get("check")
    if check:
        verdict = f"reachable · '{check.get('device')}'" if check["ok"] else check["message"]
        rows.append(("Check", verdict))
    rows.append(("Log", report["log"]))
    width = max(len(label) for label, _ in rows)
    lines = [f"Session upload · {report['machine']}", ""]
    lines += [f"  {label.ljust(width)}  {value}" for label, value in rows]
    return "\n".join(lines)


def preview(path: Path, limit: int | None) -> Iterator[dict[str, Any]]:
    ctx, meta = new_context(), {}
    sidechain = path.name.startswith("agent-")
    thread = codex_thread_of(path.name)
    kind = "codex" if thread else "claude"
    source = Source(path, path.name, thread or path.stem, "main", None, kind)
    read = converter(source)
    with path.open("rb") as fh:
        for line, raw in enumerate(fh, 1):
            entry = parse(raw)
            message = read(entry, line, ctx, meta, sidechain)
            usage, edit = _counts(source, entry, line, meta)
            sent = [message, *({"usage": u} for u in usage), edit and {"edit": edit}]
            for item in sent:
                if not item:
                    continue
                yield item
                if limit is not None:
                    limit -= 1
                    if limit <= 0:
                        return


# --- Command line ----------------------------------------------------------------------


def _hard_exit(paths: Paths, command: str) -> None:
    log(paths, f"{command}: stopped at the hard deadline")
    os._exit(0)


def _hook_input() -> dict[str, Any]:
    try:
        data = json.loads(sys.stdin.read() or "{}")
    except (ValueError, OSError):
        return {}
    return data if isinstance(data, dict) else {}


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="session_upload", description="Send coding agents' transcripts to the Hub."
    )
    commands = parser.add_subparsers(dest="command", required=True)
    up = commands.add_parser("upload", help="send what changed (Stop hook)")
    up.add_argument("--hook", action="store_true", help="read the hook's JSON on stdin")
    up.add_argument("--budget", type=float, default=BUDGET_SECONDS)
    back = commands.add_parser("backfill", help="send the history of the last N days")
    back.add_argument("--days", type=float, required=True)
    back.add_argument("--budget", type=float, default=None)
    op = commands.add_parser("open", help="send the open sessions (SessionStart/End hook)")
    op.add_argument("--hook", action="store_true", help="read the hook's JSON on stdin")
    op.add_argument("--budget", type=float, default=BUDGET_SECONDS)
    li = commands.add_parser("live", help="send what the session does now (hooks)")
    li.add_argument("--hook", action="store_true", help="read the hook's JSON on stdin")
    li.add_argument("--budget", type=float, default=LIVE_BUDGET)
    ho = commands.add_parser("hooks", help="add this script's hooks to settings.json, or remove")
    ho.add_argument("action", choices=("install", "uninstall"))
    st = commands.add_parser("status", help="what was sent and what waits")
    st.add_argument("--check", action="store_true", help="also ask the Hub who this token is")
    st.add_argument("--json", action="store_true")
    pa = commands.add_parser("pair", help="store this computer's uploader token")
    pa.add_argument("--url", required=True, help="https://<host>/hub/v1")
    pa.add_argument("--code", required=True)
    pa.add_argument("--name")
    pa.add_argument("--machine")
    pg = commands.add_parser("progress", help="say a session's own one-line status and phase")
    pg.add_argument("--session", default=os.environ.get("CLAUDE_SESSION_ID", ""))
    pg.add_argument("--line", help="one line, at most 140 characters (empty takes it back)")
    pg.add_argument("--phase", choices=PHASES)
    pg.add_argument("--clear", action="store_true", help="take the line and the phase back")
    pr = commands.add_parser("preview", help="print what would be sent for one transcript")
    pr.add_argument("transcript", type=Path)
    pr.add_argument("--limit", type=int)
    return parser


def main(argv: list[str] | None = None, paths: Paths | None = None) -> int:
    args = _parser().parse_args(argv)
    paths = paths or Paths.default(hook=bool(getattr(args, "hook", False)))
    if args.command in ("upload", "open", "live"):
        # A hook: whatever happens, the session goes on, and soon. The budget is checked
        # between steps; the watchdog ends the process if one step overruns it (a Hub
        # that trickles its answer, a slow name lookup).
        watchdog = threading.Timer(
            max(args.budget, 0.0) + HARD_DEADLINE_GRACE, _hard_exit, (paths, args.command)
        )
        watchdog.daemon = True
        watchdog.start()
        try:
            hook = _hook_input() if args.hook else {}
            if args.command == "upload":
                upload(paths, budget=args.budget, first=hook.get("session_id"))
            elif args.command == "live":
                send_live(paths, hook, args.budget)
            else:
                send_open(paths, hook, args.budget)
        except Exception as error:
            log(paths, f"{args.command}: unexpected {type(error).__name__}: {error}")
        finally:
            watchdog.cancel()
        return 0
    if args.command == "backfill":
        print(f"Sending the last {args.days:g} days…", flush=True)
        tty = sys.stderr.isatty()
        try:
            result = upload(
                paths,
                budget=args.budget,
                since=time.time() - args.days * 86400,
                progress=(lambda step: print(f"\r  {step}", end="", file=sys.stderr))
                if tty
                else None,
                manual=True,
            )
        except Exception as error:  # noqa: BLE001 (a message, not a traceback)
            log(paths, f"backfill: unexpected {type(error).__name__}: {error}")
            print(f"Unexpected error: {safe_text(str(error))} (see {paths.log}).", file=sys.stderr)
            return 1
        if tty:
            print(file=sys.stderr)
        if result.get("reason") == "not_paired":
            print("Not paired yet: run 'pair' first.", file=sys.stderr)
            return 1
        if result.get("reason") == "busy":
            print("A send is already running: try again in a moment.", file=sys.stderr)
            return 1
        if result.get("reason") == "bad_url":
            print(f"Hub address refused: {result['error']}.", file=sys.stderr)
            return 1
        if result.get("reason") == "retry_later":
            print(
                f"The hub asked to wait: try again after {result['retry_at']}.",
                file=sys.stderr,
            )
            return 1
        if result["streams"]:
            sent = (
                f"{_count(result['streams'], 'transcript', 'transcripts')} · "
                f"{_count(result['messages'], 'message sent', 'messages sent')}"
            )
        else:
            sent = "Nothing new to send"
        print(sent + (f" · {result['left']} left" if result["left"] else "") + ".")
        if result.get("error"):
            print(f"Error: {result['error']}", file=sys.stderr)
            return 1
        return 0
    if args.command == "progress":
        if args.line is None and args.phase is None and not args.clear:
            print("Give --line, --phase or --clear.", file=sys.stderr)
            return 2
        sent = send_progress(paths, args.session, args.line, args.phase, args.clear)
        if not sent["ok"]:
            reason = sent.get("reason") or sent.get("error") or "refused"
            print(f"Not sent: {safe_text(str(reason))}.", file=sys.stderr)
            return 1
        print("Sent.")
        return 0
    if args.command == "hooks":
        if args.action == "install":
            done = install_hooks(paths.claude, claude_version())
            print(f"Added: {', '.join(done)}." if done else "Already installed.")
        else:
            done = uninstall_hooks(paths.claude)
            print(f"Removed: {', '.join(done)}." if done else "None of its hooks was installed.")
        return 0
    if args.command == "status":
        report = status(paths, args.check)
        print(
            json.dumps(report, ensure_ascii=False, indent=2) if args.json else render_status(report)
        )
        return 0
    if args.command == "pair":
        try:
            done = pair(paths, args.url, args.code, args.name, args.machine)
        except ValueError as error:
            print(f"Address refused: {error}.", file=sys.stderr)
            return 2
        except HubError as error:
            message = {
                404: "unknown code, already used or expired",
                429: "too many tries, wait a minute",
            }.get(error.status, error.detail)
            print(f"Pairing refused: {message}.", file=sys.stderr)
            return 1
        except Unreachable as error:
            print(f"Hub unreachable: {error}.", file=sys.stderr)
            return 1
        name = done["device"].get("name") or done["machine"]
        print(f"Paired: '{name}'. Token saved in {paths.token}.")
        return 0
    for message in preview(args.transcript, args.limit):
        print(json.dumps(message, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
