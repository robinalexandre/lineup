"""Bank accounts, read-only, through a PSD2 account-information aggregator (docs/banking.md).

One :class:`BankProvider` speaks to one aggregator (Enable Banking first); the rest of the
code never sees a bank's own API. Only account information (AIS) is reached: no payment,
no transfer, nothing that could move money exists here, and the provider's session is
asked for balances and transactions only.

The consent is the user's: they pick their bank in the app (``Banking.banks``), are sent
to it (``Banking.start`` gives the bank's page), and come back on CALLBACK_PATH with a
code the code exchanges for a session (``Banking.callback``). Sessions, one per bank,
are kept encrypted (``BankStore``, a Fernet key) and never leave the server: the app and
the model see each bank's name, its accounts with the IBAN's last four digits, and when
the consent ends.

``Banking.watch`` runs by itself: a sync of every account at BANKING_SYNC_MINUTES
(``Banking.sync``), which evaluates the alert rules the user set through the agent
(``BankAlert``: a balance under or over an amount, an incoming transfer, an expense over
an amount) and tells them in the chat, each transaction counted once and a balance rule
once per crossing; and a word before a consent runs out (``check_consents``).

Transaction labels are written by others (the merchant, the bank): the tools that return
them taint the request (tools/banking.py), and nothing here is remembered.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import json
import logging
import os
import re
import secrets
import time
import unicodedata
from collections.abc import Awaitable, Callable
from dataclasses import asdict, dataclass, field
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from typing import Any, Protocol

import httpx

from lineup_agent.i18n import strings
from lineup_agent.when import say_when

log = logging.getLogger(__name__)

CALLBACK_PATH = "/v1/banking/callback"
WEB_RETURN_PATH = "/lineup/settings/banking"
# The native app's own URL scheme: its sign-in sheet closes when the browser lands here.
APP_RETURN_URL = "hub://banking/consent"
RETURN_TARGETS = ("app",)
PROVIDERS = ("enable_banking",)
FLOW_SECONDS = 900
MIN_CONSENT_DAYS, MAX_CONSENT_DAYS = 1, 180
# The user is told this many days before a consent ends, once.
EXPIRY_WARNING_DAYS = 14
# A sync reads this many days back, so a movement booked late is still seen once.
SYNC_DAYS = 7
MAX_SEEN = 3000
ALERT_KINDS = ("balance_below", "balance_above", "incoming_transfer", "expense_above")
MAX_ALERTS = 50
MAX_LABEL_CHARS = 80


def amount_problem(kind: str, amount: float | None) -> str | None:
    """Why an alert of this kind can't take this amount; None when it can. A balance may be
    watched at 0 or in the red, a movement only above 0."""
    if amount is None:
        return None if kind == "incoming_transfer" else "amount is required for this kind of alert."
    if amount <= 0 and not kind.startswith("balance"):
        return "amount must be above 0 for this kind of alert."
    return None


class ProviderError(Exception):
    """What the aggregator refused or couldn't do, in words safe to show: never a token."""

    def __init__(self, detail: str, status: int = 502) -> None:
        super().__init__(detail)
        self.status = status


class BankingError(Exception):
    """A refusal of the app's routes (hub_banking.py), with its HTTP status and code."""

    def __init__(self, status: int, code: str, detail: str) -> None:
        super().__init__(detail)
        self.status, self.code, self.detail = status, code, detail


# --- What a provider gives -----------------------------------------------------------------


@dataclass
class Bank:
    name: str
    country: str
    logo: str | None = None
    psu_types: list[str] = field(default_factory=list)
    max_consent_days: int = 90
    beta: bool = False


@dataclass
class BankAccount:
    uid: str
    name: str
    iban: str | None = None
    currency: str = "EUR"
    product: str | None = None
    kind: str | None = None  # CACC, CARD, SVGS... as the bank says it
    # The same account in every session, where the uid only lives as long as its own.
    identification_hash: str | None = None

    @property
    def iban_tail(self) -> str | None:
        return self.iban[-4:] if self.iban and len(self.iban) >= 4 else None


@dataclass
class Balance:
    amount: float
    currency: str
    kind: str  # booked, available, or the bank's own code
    at: str | None = None


@dataclass
class Transaction:
    id: str
    amount: float  # signed: a debit is negative
    currency: str
    booked: date | None
    label: str
    counterparty: str | None = None
    counterparty_iban: str | None = None
    category: str | None = None
    status: str = "booked"  # booked or pending
    account_uid: str = ""


@dataclass
class Consent:
    session_id: str
    valid_until: datetime
    status: str  # authorized, expired, revoked
    accounts: list[BankAccount] = field(default_factory=list)


class BankProvider(Protocol):
    """One aggregator. Every method may raise ProviderError; none moves money."""

    name: str

    async def banks(self, country: str) -> list[Bank]: ...

    async def start(
        self,
        bank: str,
        country: str,
        psu_type: str,
        valid_until: datetime,
        state: str,
        redirect: str,
    ) -> str: ...

    async def finish(self, code: str) -> Consent: ...

    async def consent(self, session_id: str) -> Consent: ...

    async def revoke(self, session_id: str) -> None: ...

    async def balances(self, account_uid: str) -> list[Balance]: ...

    async def transactions(
        self, account_uid: str, since: date, until: date
    ) -> list[Transaction]: ...


# --- Enable Banking ------------------------------------------------------------------------


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def read_private_key(value: str) -> str:
    """The PEM of ENABLE_BANKING_PRIVATE_KEY: the key itself (line breaks may be written
    as ``\\n``, as Doppler or a one-line .env needs) or the path of a file holding it."""
    text = value.strip()
    if "-----BEGIN" not in text and os.path.isfile(text):
        text = Path(text).read_text().strip()
    return text.replace("\\n", "\n")


def new_private_key() -> str:
    """A private key for the aggregator, PEM, made on this server: it never leaves it."""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    key = rsa.generate_private_key(public_exponent=65537, key_size=4096)
    return key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.TraditionalOpenSSL,
        serialization.NoEncryption(),
    ).decode()


def certificate_of(private_key_pem: str) -> str:
    """The self-signed certificate of the key, PEM, that the user uploads when registering
    the application. The same key always gives the same certificate: fixed dates, a serial
    drawn from the key, and an RSA signature that is deterministic."""
    import hashlib

    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.x509.oid import NameOID

    key = serialization.load_pem_private_key(private_key_pem.encode(), password=None)
    if not isinstance(key, rsa.RSAPrivateKey):
        raise ValueError("not an RSA key")
    public = key.public_key().public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Lineup")])
    certificate = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(int.from_bytes(hashlib.sha256(public).digest()[:16], "big") >> 1)
        .not_valid_before(datetime(2026, 1, 1, tzinfo=UTC))
        .not_valid_after(datetime(2046, 1, 1, tzinfo=UTC))
        .sign(key, hashes.SHA256())
    )
    return certificate.public_bytes(serialization.Encoding.PEM).decode()


def _float(value: Any) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def _day(value: Any) -> date | None:
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError:
        return None


def _moment(value: Any) -> datetime:
    text = str(value or "").replace("Z", "+00:00")
    try:
        moment = datetime.fromisoformat(text)
    except ValueError:
        return datetime.now(UTC)
    return moment if moment.tzinfo else moment.replace(tzinfo=UTC)


def _iso(moment: float) -> str:
    return datetime.fromtimestamp(moment, UTC).isoformat(timespec="seconds").replace("+00:00", "Z")


def fold(text: str) -> str:
    """Text as it is compared: lower case, no accents."""
    return "".join(
        c for c in unicodedata.normalize("NFKD", text.casefold()) if not unicodedata.combining(c)
    )


class EnableBanking:
    """Enable Banking's API (https://enablebanking.com/docs/api/reference/): every request
    signed with the application's RSA key as a short-lived JWT."""

    name = "enable_banking"
    BALANCE_KINDS = {"CLBD": "booked", "XPCD": "available", "ITAV": "available", "ITBD": "booked"}

    def __init__(
        self,
        http: httpx.AsyncClient,
        app_id: str,
        private_key_pem: str,
        base_url: str = "https://api.enablebanking.com",
    ) -> None:
        self._http = http
        self._app_id = app_id
        self._base = base_url.rstrip("/")
        from cryptography.hazmat.primitives import serialization

        self._key = serialization.load_pem_private_key(private_key_pem.encode(), password=None)

    def token(self, now: float | None = None) -> str:
        from cryptography.hazmat.primitives import hashes
        from cryptography.hazmat.primitives.asymmetric import padding

        now = int(now if now is not None else time.time())
        header = {"typ": "JWT", "alg": "RS256", "kid": self._app_id}
        claims = {
            "iss": "enablebanking.com",
            "aud": "api.enablebanking.com",
            "iat": now,
            "exp": now + 3600,
        }
        signing = f"{_b64url(json.dumps(header).encode())}.{_b64url(json.dumps(claims).encode())}"
        signature = self._key.sign(signing.encode(), padding.PKCS1v15(), hashes.SHA256())
        return f"{signing}.{_b64url(signature)}"

    async def _call(self, method: str, path: str, **kwargs: Any) -> dict[str, Any]:
        headers = {"Authorization": f"Bearer {self.token()}", "Accept": "application/json"}
        try:
            answer = await self._http.request(
                method, self._base + path, headers=headers, timeout=45, **kwargs
            )
        except httpx.HTTPError as exc:
            raise ProviderError(
                f"The bank aggregator did not answer ({type(exc).__name__})."
            ) from exc
        if answer.status_code >= 400:
            # Enable Banking's errors carry a code and a message, never a secret of ours.
            detail = ""
            try:
                body = answer.json()
                detail = str(body.get("message") or body.get("error") or "")[:200]
            except ValueError:
                pass
            raise ProviderError(
                f"The bank aggregator refused ({answer.status_code}): {detail or 'no detail'}.",
                answer.status_code,
            )
        if answer.status_code == 204 or not answer.content:
            return {}
        data = answer.json()
        return data if isinstance(data, dict) else {}

    async def application(self) -> dict[str, Any]:
        """The application the key signs for: its name, environment, whether it is active
        and its redirect URLs. A wrong ID or a certificate of another key is refused."""
        return await self._call("GET", "/application")

    async def banks(self, country: str) -> list[Bank]:
        data = await self._call("GET", "/aspsps", params={"country": country.upper()})
        banks = []
        for item in data.get("aspsps") or []:
            if not isinstance(item, dict) or not item.get("name"):
                continue
            seconds = item.get("maximum_consent_validity")
            banks.append(
                Bank(
                    name=str(item["name"]),
                    country=str(item.get("country") or country).upper(),
                    logo=str(item["logo"]) if item.get("logo") else None,
                    psu_types=[str(t) for t in item.get("psu_types") or []],
                    max_consent_days=max(1, int(seconds) // 86400) if seconds else 90,
                    beta=bool(item.get("beta")),
                )
            )
        return banks

    async def start(
        self,
        bank: str,
        country: str,
        psu_type: str,
        valid_until: datetime,
        state: str,
        redirect: str,
    ) -> str:
        body = {
            "access": {
                "valid_until": valid_until.astimezone(UTC).isoformat().replace("+00:00", "Z")
            },
            "aspsp": {"name": bank, "country": country.upper()},
            "state": state,
            "redirect_url": redirect,
            "psu_type": psu_type,
        }
        data = await self._call("POST", "/auth", json=body)
        url = str(data.get("url") or "")
        if not url.startswith("https://"):
            raise ProviderError("The bank aggregator gave no page to send the user to.")
        return url

    def _accounts(self, items: Any) -> list[BankAccount]:
        accounts = []
        for item in items or []:
            if not isinstance(item, dict) or not item.get("uid"):
                continue
            ids = item.get("account_id") if isinstance(item.get("account_id"), dict) else {}
            # Enable Banking's "name" is the holder's, the same on each of their accounts.
            name = item.get("details") or item.get("product") or item.get("name") or "Account"
            accounts.append(
                BankAccount(
                    uid=str(item["uid"]),
                    name=str(name),
                    iban=str(ids["iban"]) if ids.get("iban") else None,
                    currency=str(item.get("currency") or "EUR"),
                    product=str(item["product"]) if item.get("product") else None,
                    kind=str(item["cash_account_type"]) if item.get("cash_account_type") else None,
                    identification_hash=str(item.get("identification_hash") or "") or None,
                )
            )
        return accounts

    async def finish(self, code: str) -> Consent:
        data = await self._call("POST", "/sessions", json={"code": code})
        access = data.get("access") if isinstance(data.get("access"), dict) else {}
        return Consent(
            session_id=str(data.get("session_id") or ""),
            valid_until=_moment(access.get("valid_until")),
            status="authorized",
            accounts=self._accounts(data.get("accounts")),
        )

    async def consent(self, session_id: str) -> Consent:
        data = await self._call("GET", f"/sessions/{session_id}")
        access = data.get("access") if isinstance(data.get("access"), dict) else {}
        status = str(data.get("status") or "AUTHORIZED").lower()
        # No accounts: this answer only holds their uids, without a name or an IBAN.
        return Consent(
            session_id=session_id,
            valid_until=_moment(access.get("valid_until")),
            status=status if status in ("authorized", "expired") else "revoked",
        )

    async def revoke(self, session_id: str) -> None:
        await self._call("DELETE", f"/sessions/{session_id}")

    async def balances(self, account_uid: str) -> list[Balance]:
        data = await self._call("GET", f"/accounts/{account_uid}/balances")
        out = []
        for item in data.get("balances") or []:
            if not isinstance(item, dict):
                continue
            amount = (
                item.get("balance_amount") if isinstance(item.get("balance_amount"), dict) else {}
            )
            code = str(item.get("balance_type") or "")
            out.append(
                Balance(
                    amount=_float(amount.get("amount")),
                    currency=str(amount.get("currency") or "EUR"),
                    kind=self.BALANCE_KINDS.get(code, code.lower() or "other"),
                    at=str(item["reference_date"]) if item.get("reference_date") else None,
                )
            )
        return out

    async def transactions(self, account_uid: str, since: date, until: date) -> list[Transaction]:
        out: list[Transaction] = []
        params: dict[str, str] = {"date_from": since.isoformat(), "date_to": until.isoformat()}
        for _page in range(50):
            data = await self._call("GET", f"/accounts/{account_uid}/transactions", params=params)
            for item in data.get("transactions") or []:
                if isinstance(item, dict) and item.get("status") not in ("CNCL", "RJCT"):
                    out.append(self._transaction(item, account_uid))
            key = data.get("continuation_key")
            if not key:
                break
            params["continuation_key"] = str(key)
        self._name_unreferenced(out)
        return out

    @staticmethod
    def _name_unreferenced(found: list[Transaction]) -> None:
        """An id for the movements whose bank gives no entry_reference (transaction_id changes
        from one read to the next): what they say, and their rank among identical ones."""
        ranks: dict[str, int] = {}
        for t in found:
            if t.id:
                continue
            said = [t.status, str(t.booked), t.amount, t.currency, t.label, t.counterparty]
            digest = hashlib.sha256(json.dumps(said).encode()).hexdigest()[:16]
            ranks[digest] = ranks.get(digest, 0) + 1
            t.id = f"h_{digest}_{ranks[digest]}"

    def _transaction(self, item: dict[str, Any], account_uid: str) -> Transaction:
        amount = (
            item.get("transaction_amount")
            if isinstance(item.get("transaction_amount"), dict)
            else {}
        )
        value = abs(_float(amount.get("amount")))
        debit = str(item.get("credit_debit_indicator") or "").upper() == "DBIT"
        other = item.get("creditor" if debit else "debtor")
        other_account = item.get("creditor_account" if debit else "debtor_account")
        remittance = item.get("remittance_information")
        label = (
            " ".join(str(r) for r in remittance)
            if isinstance(remittance, list)
            else str(remittance or "")
        )
        code = (
            item.get("bank_transaction_code")
            if isinstance(item.get("bank_transaction_code"), dict)
            else {}
        )
        category = code.get("description") or code.get("code") or item.get("merchant_category_code")
        return Transaction(
            id=str(item.get("entry_reference") or ""),
            amount=-value if debit else value,
            currency=str(amount.get("currency") or "EUR"),
            booked=_day(item.get("booking_date") or item.get("value_date")),
            label=label.strip(),
            counterparty=(
                str(other.get("name")) if isinstance(other, dict) and other.get("name") else None
            ),
            counterparty_iban=(
                str(other_account.get("iban"))
                if isinstance(other_account, dict) and other_account.get("iban")
                else None
            ),
            category=str(category) if category else None,
            status="pending" if item.get("status") in ("PDNG", "HOLD", "SCHD") else "booked",
            account_uid=account_uid,
        )


def build_provider(settings: Any, http: httpx.AsyncClient) -> BankProvider | None:
    """The provider BANKING_PROVIDER names, or None while its keys are missing."""
    name = (settings.banking_provider or "").strip().lower()
    if name == "enable_banking":
        key = settings.enable_banking_private_key
        if not settings.enable_banking_app_id or key is None:
            return None
        return EnableBanking(
            http,
            settings.enable_banking_app_id,
            read_private_key(key.get_secret_value()),
            settings.enable_banking_url,
        )
    return None


# --- What is kept --------------------------------------------------------------------------


class BankStore:
    """The connections with their sessions, the alert rules and what each sync saw,
    encrypted with BANKING_STORE_KEY on the data volume (mode 600)."""

    def __init__(self, path: Path, key: str) -> None:
        from cryptography.fernet import Fernet

        self._path = path
        try:
            self._fernet = Fernet(key.encode())
        except ValueError as exc:
            raise ValueError(
                "BANKING_STORE_KEY is not a Fernet key (44 base64 characters)."
            ) from exc
        data = self._load()
        self.connections: list[dict[str, Any]] = [
            c for c in data.get("connections") or [] if isinstance(c, dict)
        ]
        self.alerts: list[dict[str, Any]] = [
            a for a in data.get("alerts") or [] if isinstance(a, dict)
        ]
        # Per account, the ids of the transactions a sync already saw: each is told once.
        self.seen: dict[str, list[str]] = {
            str(k): [str(i) for i in v]
            for k, v in (data.get("seen") or {}).items()
            if isinstance(v, list)
        }
        self.last_sync: str | None = data.get("last_sync") or None

    def _load(self) -> dict[str, Any]:
        if not self._path.exists():
            return {}
        from cryptography.fernet import InvalidToken

        try:
            data = json.loads(self._fernet.decrypt(self._path.read_bytes()))
        except (InvalidToken, ValueError):
            aside = self._path.with_suffix(".unreadable")
            self._path.replace(aside)
            log.warning(
                "banking.json cannot be read with BANKING_STORE_KEY: kept as %s, starting empty",
                aside.name,
            )
            return {}
        return data if isinstance(data, dict) else {}

    def save(self) -> None:
        self._path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self._path.with_suffix(".tmp")
        data = {
            "connections": self.connections,
            "alerts": self.alerts,
            "seen": self.seen,
            "last_sync": self.last_sync,
        }
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(self._fernet.encrypt(json.dumps(data).encode()))
        tmp.replace(self._path)

    def get(self, connection_id: str) -> dict[str, Any] | None:
        return next((c for c in self.connections if c.get("id") == connection_id), None)

    def alert(self, alert_id: str) -> dict[str, Any] | None:
        return next((a for a in self.alerts if a.get("id") == alert_id), None)


# --- A consent in progress -----------------------------------------------------------------


@dataclass
class BankFlow:
    id: str
    bank: str
    country: str
    expires_at: float
    state: str | None
    status: str = "waiting"  # waiting, done, declined, failed, expired
    authorize_url: str | None = None
    connection_id: str | None = None
    renews: str | None = None
    psu_type: str = "personal"
    error: str | None = None
    return_to: str | None = None  # "app": the callback sends the browser to APP_RETURN_URL


# --- Alert rules ---------------------------------------------------------------------------


@dataclass
class BankAlert:
    """A rule the user set through the agent, evaluated by the code at each sync."""

    id: str
    kind: str  # one of ALERT_KINDS
    amount: float | None = None  # the threshold, or the minimum of an incoming transfer
    account_id: str | None = None  # one account's uid, or None for every account
    match: str | None = None  # words looked for in the label and the counterparty
    created_at: str = ""
    muted: bool = False
    # Balance rules: per account, whether the rule is armed (the balance is on the quiet
    # side of the amount), so a crossing is told once.
    armed: dict[str, bool] = field(default_factory=dict)
    fired: int = 0
    last_fired: str | None = None

    def matches(self, transaction: Transaction) -> bool:
        if not self.match:
            return True
        text = fold(f"{transaction.label} {transaction.counterparty or ''}")
        return all(word in text for word in fold(self.match).split())


def alert_from(data: dict[str, Any]) -> BankAlert:
    return BankAlert(
        id=str(data.get("id") or ""),
        kind=str(data.get("kind") or ""),
        amount=float(data["amount"]) if data.get("amount") is not None else None,
        account_id=str(data["account_id"]) if data.get("account_id") else None,
        match=str(data["match"]) if data.get("match") else None,
        created_at=str(data.get("created_at") or ""),
        muted=bool(data.get("muted")),
        armed={str(k): bool(v) for k, v in (data.get("armed") or {}).items()},
        fired=int(data.get("fired") or 0),
        last_fired=str(data["last_fired"]) if data.get("last_fired") else None,
    )


class Banking:
    """The bank connections as the server uses them: the app's routes (hub_banking.py)
    and the agent's tools (tools/banking.py) both go through here."""

    def __init__(
        self,
        provider: BankProvider,
        store: BankStore,
        public_url: str,
        *,
        consent_days: int = 90,
        sync_minutes: int = 360,
        language: str = "en",
        timezone: str = "UTC",
        tell: Callable[[str, str], Awaitable[None]] | None = None,
        clock: Callable[[], float] = time.time,
    ) -> None:
        self.provider = provider
        self.store = store
        self.callback_url = public_url.rstrip("/") + CALLBACK_PATH
        self.consent_days = min(max(consent_days, MIN_CONSENT_DAYS), MAX_CONSENT_DAYS)
        self.sync_minutes = max(sync_minutes, 15)
        self.language = language
        self.timezone = timezone
        self.tell = tell
        self.clock = clock
        self.flows: dict[str, BankFlow] = {}
        # Told of each alert sent (kind, the rule, the account, the words): a later feature
        # (an automation started by a bank event) plugs in here.
        self.listeners: list[Callable[[dict[str, Any]], Awaitable[None]]] = []

    # --- What the app and the model read -----------------------------------------------------

    @staticmethod
    def account_json(account: dict[str, Any]) -> dict[str, Any]:
        iban = str(account.get("iban") or "")
        return {
            "id": account.get("uid"),
            "name": account.get("name"),
            "iban_tail": iban[-4:] if len(iban) >= 4 else None,
            "currency": account.get("currency"),
            "product": account.get("product"),
            "kind": account.get("kind"),
            # The last balance a sync or a refresh read, or None before the first.
            "balance": account.get("balance"),
        }

    def connection_json(self, connection: dict[str, Any]) -> dict[str, Any]:
        """A connection without its session: the app and the model see this and no more."""
        valid_until = _moment(connection.get("valid_until"))
        days_left = int((valid_until - datetime.now(UTC)).total_seconds() // 86400)
        status = connection.get("status") or "authorized"
        if status == "authorized" and days_left < 0:
            status = "expired"
        return {
            "id": connection["id"],
            "provider": connection.get("provider"),
            "bank": connection.get("bank"),
            "country": connection.get("country"),
            # personal, business, or None for a connection made before it was kept.
            "psu_type": connection.get("psu_type") or None,
            "status": status,
            "valid_until": valid_until.isoformat(timespec="seconds").replace("+00:00", "Z"),
            "days_left": max(days_left, 0) if status == "authorized" else 0,
            "expiring_soon": status == "authorized" and days_left <= EXPIRY_WARNING_DAYS,
            "created_at": connection.get("created_at"),
            "accounts": [self.account_json(a) for a in connection.get("accounts") or []],
        }

    def connections_json(self) -> list[dict[str, Any]]:
        return [self.connection_json(c) for c in self.store.connections]

    def flow_json(self, flow: BankFlow) -> dict[str, Any]:
        connection = self.store.get(flow.connection_id) if flow.connection_id else None
        return {
            "id": flow.id,
            "bank": flow.bank,
            "country": flow.country,
            "status": flow.status,
            "expires_at": _iso(flow.expires_at),
            "authorize_url": flow.authorize_url if flow.status == "waiting" else None,
            "connection": self.connection_json(connection) if connection else None,
            "error": flow.error,
        }

    async def banks(self, country: str, query: str = "") -> list[Bank]:
        if not re.fullmatch(r"[A-Za-z]{2}", country or ""):
            raise BankingError(400, "invalid", "country must be a two-letter code.")
        try:
            banks = await self.provider.banks(country.upper())
        except ProviderError as exc:
            raise BankingError(502, "upstream", str(exc)) from exc
        if words := [w for w in fold(query).split() if w]:
            banks = [b for b in banks if all(w in fold(b.name) for w in words)]
        return sorted(banks, key=lambda b: fold(b.name))

    # --- The consent -------------------------------------------------------------------------

    def _sweep(self) -> None:
        now = self.clock()
        for flow in self.flows.values():
            if flow.status == "waiting" and flow.expires_at <= now:
                flow.status, flow.error, flow.state = (
                    "expired",
                    "The sign-in ran out of time.",
                    None,
                )
        old = [
            i for i, f in self.flows.items() if f.status != "waiting" and f.expires_at + 3600 < now
        ]
        for flow_id in old:
            del self.flows[flow_id]

    async def _consent_length(self, bank: str, country: str) -> timedelta:
        """BANKING_CONSENT_DAYS, or what the bank allows when that is less: the aggregator
        refuses a consent past the bank's maximum, hence the hour kept under it."""
        try:
            banks = await self.provider.banks(country)
        except ProviderError:
            banks = []
        most = next((b.max_consent_days for b in banks if b.name == bank), None)
        if most is not None and most <= self.consent_days:
            return timedelta(days=most) - timedelta(hours=1)
        return timedelta(days=self.consent_days)

    async def start(
        self,
        bank: str,
        country: str,
        psu_type: str | None = None,
        renews: str | None = None,
        return_to: str | None = None,
    ) -> BankFlow:
        self._sweep()
        bank, country = bank.strip()[:200], country.strip().upper()
        if not bank or not re.fullmatch(r"[A-Z]{2}", country):
            raise BankingError(400, "invalid", "bank and country are required.")
        renewed = self.store.get(renews) if renews else None
        if renews and renewed is None:
            raise BankingError(404, "not_found", "No such bank connection.")
        psu_type = psu_type or (renewed or {}).get("psu_type") or "personal"
        if psu_type not in ("personal", "business"):
            raise BankingError(400, "invalid", "psu_type is personal or business.")
        now = self.clock()
        flow = BankFlow(
            id="bf_" + secrets.token_hex(6),
            bank=bank,
            country=country,
            expires_at=now + FLOW_SECONDS,
            state=secrets.token_urlsafe(24),
            renews=renews,
            psu_type=psu_type,
            return_to=return_to if return_to in RETURN_TARGETS else None,
        )
        length = await self._consent_length(bank, country)
        valid_until = datetime.fromtimestamp(now, UTC) + length
        try:
            flow.authorize_url = await self.provider.start(
                bank, country, psu_type, valid_until, flow.state or "", self.callback_url
            )
        except ProviderError as exc:
            raise BankingError(502, "upstream", str(exc)) from exc
        self.flows[flow.id] = flow
        return flow

    async def callback(self, state: str, code: str, error: str) -> BankFlow | None:
        """Where the bank sends the browser back: only a waiting flow's state lets a code in."""
        self._sweep()
        flow = next(
            (f for f in self.flows.values() if f.state and secrets.compare_digest(f.state, state)),
            None,
        )
        if flow is None or flow.status != "waiting":
            return None
        flow.state = None
        if error or not code:
            flow.status, flow.error = "declined", "The bank did not grant access."
            return flow
        try:
            consent = await self.provider.finish(code)
        except ProviderError as exc:
            flow.status, flow.error = "failed", str(exc)
            return flow
        if not consent.session_id:
            flow.status, flow.error = "failed", "The bank aggregator gave no session."
            return flow
        connection = self.store.get(flow.renews) if flow.renews else None
        if connection is None:
            connection = {"id": "bank_" + secrets.token_hex(4), "created_at": _iso(self.clock())}
            self.store.connections.append(connection)
        else:
            old = connection.get("session_id")
            if old and old != consent.session_id:
                await self._revoke_quietly(str(old))
        accounts = self._carry_over(connection.get("accounts") or [], consent.accounts)
        connection.update(
            {
                "provider": self.provider.name,
                "bank": flow.bank,
                "country": flow.country,
                "psu_type": flow.psu_type,
                "session_id": consent.session_id,
                "valid_until": consent.valid_until.isoformat(),
                "status": "authorized",
                "warned": False,
                "accounts": accounts,
            }
        )
        self.store.save()
        flow.connection_id, flow.status = connection["id"], "done"
        log.info("Bank connection %s to %s (%s) granted", connection["id"], flow.bank, flow.country)
        return flow

    def _carry_over(
        self, before: list[dict[str, Any]], accounts: list[BankAccount]
    ) -> list[dict[str, Any]]:
        """A new session gives each account a new uid: what was kept under the old one (the
        alert rules, the movements seen, the last balance) follows the account."""

        def key(account: dict[str, Any]) -> tuple[Any, Any]:
            number = account.get("identification_hash") or account.get("iban")
            return number or account.get("uid"), account.get("currency")

        old = {key(a): a for a in before}
        out = []
        for account in (asdict(a) for a in accounts):
            if known := old.pop(key(account), None):
                account["balance"] = known.get("balance")
                self._rename_account(str(known.get("uid") or ""), account["uid"])
            out.append(account)
        return out

    def _rename_account(self, old: str, new: str) -> None:
        if old == new:
            return
        if old in self.store.seen:
            self.store.seen[new] = self.store.seen.pop(old)
        for rule in self.store.alerts:
            if rule.get("account_id") == old:
                rule["account_id"] = new
            armed = rule.get("armed") or {}
            if old in armed:
                armed[new] = armed.pop(old)

    def flow(self, flow_id: str) -> BankFlow | None:
        self._sweep()
        return self.flows.get(flow_id)

    def cancel(self, flow_id: str) -> None:
        flow = self.flows.get(flow_id)
        if flow is not None and flow.status == "waiting":
            flow.status, flow.error, flow.state = "declined", "Given up.", None

    async def refresh(self, connection_id: str) -> dict[str, Any]:
        connection = self.store.get(connection_id)
        if connection is None:
            raise BankingError(404, "not_found", "No such bank connection.")
        try:
            consent = await self.provider.consent(str(connection.get("session_id") or ""))
        except ProviderError as exc:
            if exc.status in (401, 403, 404, 410):
                connection["status"] = "revoked"
                self.store.save()
                return connection
            raise BankingError(502, "upstream", str(exc)) from exc
        connection["status"] = consent.status
        connection["valid_until"] = consent.valid_until.isoformat()
        if consent.status == "authorized":
            for account in connection.get("accounts") or []:
                await self._read_balance(account)
        self.store.save()
        return connection

    async def _read_balance(self, account: dict[str, Any]) -> Balance | None:
        """The account's balance, read at the aggregator and kept with the account."""
        try:
            balance = self._balance(await self.provider.balances(str(account.get("uid") or "")))
        except ProviderError as exc:
            log.warning("A bank account's balance could not be read: %s", exc)
            return None
        account["balance"] = {**asdict(balance), "read_at": _iso(self.clock())} if balance else None
        return balance

    async def _revoke_quietly(self, session_id: str) -> None:
        try:
            await self.provider.revoke(session_id)
        except ProviderError as exc:
            log.warning("A bank session could not be revoked at the aggregator: %s", exc)

    async def remove(self, connection_id: str) -> None:
        connection = self.store.get(connection_id)
        if connection is None:
            return
        if session := connection.get("session_id"):
            await self._revoke_quietly(str(session))
        # Told apart by id: a second tap may have removed it during the revocation.
        self.store.connections = [c for c in self.store.connections if c["id"] != connection_id]
        gone = {str(a.get("uid") or "") for a in connection.get("accounts") or []}
        for uid in gone:
            self.store.seen.pop(uid, None)
        self.store.alerts = [a for a in self.store.alerts if a.get("account_id") not in gone]
        self.store.save()
        log.info("Bank connection %s removed", connection_id)

    # --- What the tools read -----------------------------------------------------------------

    def _usable(self) -> list[dict[str, Any]]:
        return [
            c for c in self.store.connections if self.connection_json(c)["status"] == "authorized"
        ]

    def _accounts(self) -> list[tuple[dict[str, Any], dict[str, Any]]]:
        """Every account of an authorized connection, with its connection."""
        return [(c, a) for c in self._usable() for a in c.get("accounts") or []]

    def account_known(self, account_id: str) -> bool:
        return any(str(a.get("uid")) == account_id for _c, a in self._accounts())

    async def accounts_with_balances(self) -> list[dict[str, Any]]:
        out = []
        for connection in self.store.connections:
            shown = self.connection_json(connection)
            for account in shown["accounts"]:
                entry = {
                    **account,
                    "bank": shown["bank"],
                    "connection": shown["id"],
                    "consent": shown["status"],
                }
                if shown["status"] == "authorized":
                    try:
                        balances = await self.provider.balances(str(account["id"]))
                        entry["balances"] = [asdict(b) for b in balances]
                    except ProviderError as exc:
                        entry["error"] = str(exc)
                out.append(entry)
        return out

    async def transactions(
        self, since: date, until: date, account_id: str | None = None
    ) -> list[Transaction]:
        found: list[Transaction] = []
        for _connection, account in self._accounts():
            uid = str(account.get("uid") or "")
            if account_id and uid != account_id:
                continue
            try:
                found.extend(await self.provider.transactions(uid, since, until))
            except ProviderError as exc:
                log.warning("Transactions of a bank account could not be read: %s", exc)
        found.sort(key=lambda t: (t.booked or date.min, t.id))
        return found

    async def account_transactions(self, account_id: str, days: int) -> list[dict[str, Any]]:
        """One account's movements of the last ``days``, read at the bank now, newest first."""
        connection, account = next(
            (
                (c, a)
                for c in self.store.connections
                for a in c.get("accounts") or []
                if str(a.get("uid")) == account_id
            ),
            (None, None),
        )
        if connection is None or account is None:
            raise BankingError(404, "not_found", "No such bank account.")
        if self.connection_json(connection)["status"] != "authorized":
            raise BankingError(409, "consent_ended", "This bank's consent has ended: renew it.")
        today = datetime.now(UTC).date()
        try:
            found = await self.provider.transactions(
                account_id, today - timedelta(days=days), today
            )
        except ProviderError as exc:
            raise BankingError(502, "upstream", str(exc)) from exc
        found.sort(key=lambda t: (t.booked or date.max, t.id), reverse=True)
        return [
            {
                "id": t.id,
                "date": t.booked.isoformat() if t.booked else None,
                "amount": abs(t.amount),
                "currency": t.currency,
                "direction": "in" if t.amount > 0 else "out",
                "status": "pending" if t.status == "pending" else "booked",
                "label": t.label[:200],
                "counterparty": t.counterparty,
            }
            for t in found
        ]

    # --- The alert rules ---------------------------------------------------------------------

    def alerts(self) -> list[BankAlert]:
        return [alert_from(a) for a in self.store.alerts]

    def alert_json(self, alert: BankAlert) -> dict[str, Any]:
        accounts = [a for c in self.store.connections for a in c.get("accounts") or []]
        account = next((a for a in accounts if str(a.get("uid")) == alert.account_id), None)
        watched = [account] if account else accounts
        currencies = {str(a.get("currency")) for a in watched if a.get("currency")}
        return {
            "id": alert.id,
            "kind": alert.kind,
            "amount": alert.amount,
            # None when the accounts it watches don't share one.
            "currency": currencies.pop() if len(currencies) == 1 else None,
            "account_id": alert.account_id,
            "account": account.get("name") if account else None,
            "match": alert.match,
            "created_at": alert.created_at,
            "muted": alert.muted,
            "fired": alert.fired,
            "last_fired": alert.last_fired,
        }

    def add_alert(
        self,
        kind: str,
        amount: float | None,
        account_id: str | None = None,
        match: str | None = None,
    ) -> BankAlert:
        """A rule as the agent sets it for the user; what could never run is refused here."""
        if kind not in ALERT_KINDS:
            raise ValueError(f"kind is one of {', '.join(ALERT_KINDS)}.")
        if problem := amount_problem(kind, amount):
            raise ValueError(problem)
        if account_id and not self.account_known(account_id):
            raise ValueError("No such account: account_id comes from list_bank_accounts.")
        if kind.startswith("balance") and match:
            raise ValueError("A balance alert has no words to match.")
        if len(self.store.alerts) >= MAX_ALERTS:
            raise ValueError(f"At most {MAX_ALERTS} bank alerts.")
        alert = BankAlert(
            id="ba_" + secrets.token_hex(4),
            kind=kind,
            amount=round(float(amount), 2) if amount is not None else None,
            account_id=account_id or None,
            match=(match or "").strip()[:MAX_LABEL_CHARS] or None,
            created_at=_iso(self.clock()),
        )
        self.store.alerts.append(asdict(alert))
        self.store.save()
        return alert

    def remove_alert(self, alert_id: str) -> bool:
        found = self.store.alert(alert_id)
        if found is None:
            return False
        self.store.alerts.remove(found)
        self.store.save()
        return True

    def mute_alert(self, alert_id: str, muted: bool) -> bool:
        found = self.store.alert(alert_id)
        if found is None:
            return False
        found["muted"] = muted
        self.store.save()
        return True

    # --- The sync ----------------------------------------------------------------------------

    @staticmethod
    def _balance(balances: list[Balance]) -> Balance | None:
        for kind in ("booked", "available"):
            for b in balances:
                if b.kind == kind:
                    return b
        return balances[0] if balances else None

    async def sync(self) -> list[dict[str, Any]]:
        """Reads every account once, tells the user of what their rules catch, and
        remembers what it saw so nothing is told twice."""
        told: list[dict[str, Any]] = []
        today = datetime.now(UTC).date()
        rules = [a for a in self.store.alerts if not a.get("muted")]
        for connection, account in self._accounts():
            uid = str(account.get("uid") or "")
            where = {
                "bank": str(connection.get("bank") or ""),
                "account": str(account.get("name") or ""),
                "account_id": uid,
                "currency": str(account.get("currency") or "EUR"),
            }
            balance = await self._read_balance(account)
            try:
                movements = await self.provider.transactions(
                    uid, today - timedelta(days=SYNC_DAYS), today
                )
            except ProviderError as exc:
                log.warning("Bank sync of an account failed: %s", exc)
                continue
            first = uid not in self.store.seen
            seen = set(self.store.seen.get(uid, []))
            new = [t for t in movements if t.status == "booked" and t.id not in seen]
            for rule in rules:
                if rule.get("account_id") and rule["account_id"] != uid:
                    continue
                alert = alert_from(rule)
                if alert.kind.startswith("balance"):
                    if balance is not None:
                        told += await self._balance_rule(rule, alert, balance, where)
                elif not first:
                    for t in new:
                        if self._catches(alert, t):
                            told.append(await self._fire(rule, alert, where, transaction=t))
            kept = list(self.store.seen.get(uid, [])) + [t.id for t in new]
            self.store.seen[uid] = kept[-MAX_SEEN:]
        self.store.last_sync = _iso(self.clock())
        self.store.save()
        return told

    @staticmethod
    def _catches(alert: BankAlert, t: Transaction) -> bool:
        if alert.kind == "incoming_transfer":
            return (
                t.amount > 0
                and (alert.amount is None or t.amount >= alert.amount)
                and alert.matches(t)
            )
        if alert.kind == "expense_above":
            return t.amount < 0 and -t.amount >= (alert.amount or 0) and alert.matches(t)
        return False

    async def _balance_rule(
        self, rule: dict[str, Any], alert: BankAlert, balance: Balance, where: dict[str, str]
    ) -> list[dict[str, Any]]:
        uid = where["account_id"]
        below = alert.kind == "balance_below"
        crossed = (
            balance.amount <= (alert.amount or 0)
            if below
            else balance.amount >= (alert.amount or 0)
        )
        armed = alert.armed.get(uid, True)
        rule.setdefault("armed", {})[uid] = not crossed
        if crossed and armed:
            return [await self._fire(rule, alert, where, balance=balance)]
        return []

    async def _fire(
        self,
        rule: dict[str, Any],
        alert: BankAlert,
        where: dict[str, str],
        *,
        transaction: Transaction | None = None,
        balance: Balance | None = None,
    ) -> dict[str, Any]:
        s = strings(self.language)
        money = f"{{:,.2f}} {where['currency']}".format
        if transaction is not None:
            who = transaction.counterparty or ""
            label = transaction.label[:MAX_LABEL_CHARS]
            text = (
                s.bank_alert_incoming if alert.kind == "incoming_transfer" else s.bank_alert_expense
            ).format(
                account=where["account"],
                bank=where["bank"],
                amount=money(abs(transaction.amount)),
                who=who or label or "?",
                label=f" ({label})" if who and label else "",
            )
        else:
            text = (
                s.bank_alert_below if alert.kind == "balance_below" else s.bank_alert_above
            ).format(
                account=where["account"],
                bank=where["bank"],
                balance=money(balance.amount if balance else 0),
                amount=money(alert.amount or 0),
            )
        rule["fired"] = int(rule.get("fired") or 0) + 1
        rule["last_fired"] = _iso(self.clock())
        if self.tell is not None:
            try:
                await self.tell(s.banking_title, text)
            except Exception:  # noqa: BLE001 - the sync goes on, and keeps what it saw
                log.exception("A bank alert could not be told")
        event = {
            "kind": alert.kind,
            "alert_id": alert.id,
            **where,
            "amount": abs(transaction.amount)
            if transaction
            else (balance.amount if balance else None),
            "text": text,
        }
        for listener in self.listeners:
            try:
                await listener(event)
            except Exception:  # noqa: BLE001 - one listener must not stop the others
                log.exception("A bank alert listener failed")
        return event

    # --- The watch ---------------------------------------------------------------------------

    async def check_consents(self) -> list[str]:
        """Tells the user, once per consent, that a bank's access ends soon."""
        told = []
        s = strings(self.language)
        for connection in self.store.connections:
            shown = self.connection_json(connection)
            if (
                connection.get("warned")
                or shown["status"] != "authorized"
                or not shown["expiring_soon"]
            ):
                continue
            when = say_when(_moment(connection.get("valid_until")), self.timezone, self.language)
            text = s.banking_consent_expiring.format(bank=shown["bank"], when=when)
            if self.tell is not None:
                await self.tell(s.banking_title, text)
            connection["warned"] = True
            told.append(connection["id"])
        if told:
            self.store.save()
        return told

    async def watch(self) -> None:
        while True:
            try:
                await self.check_consents()
                await self.sync()
            except Exception:  # noqa: BLE001 - the watch must not die on one failure
                log.exception("Bank sync failed")
            await asyncio.sleep(self.sync_minutes * 60)
