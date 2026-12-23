"""The app's first screen says how to get a server with the site's own words and command."""

from __future__ import annotations

import importlib.util
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ONBOARDING = ROOT / "apple" / "App" / "Shared" / "Features" / "Onboarding"
SITE = ROOT / "site"
LANGUAGES = {"en", "fr", "es", "zh-Hans"}
SELLING = re.compile(
    r"hostinger|€|\beuros?\b|欧元|\bbuy\b|\brent\b|subscri|\bach[eè]t|\bloue[rz]?\b|abonne"
    r"|\bcompra|\balquila\b|suscri|购买|订阅",
    re.IGNORECASE,
)


def words(key: str) -> dict[str, str]:
    catalog = json.loads((ONBOARDING / "Onboarding.xcstrings").read_text(encoding="utf-8"))
    entry = catalog["strings"][key]["localizations"]
    return {language: text["stringUnit"]["value"] for language, text in entry.items()}


def test_the_install_command_is_the_sites():
    spec = importlib.util.spec_from_file_location("site_build", SITE / "build.py")
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    swift = (ONBOARDING / "ServerChoice.swift").read_text(encoding="utf-8")
    assert f'"{build.INSTALL_COMMAND}"' in swift
    assert build.INSTALL_COMMAND in (ROOT / "docs" / "install.md").read_text(encoding="utf-8")


def test_the_guide_opens_the_page_that_explains_not_the_one_with_the_offers():
    assert (SITE / "src" / "start.html").is_file()
    info = ROOT / "apple" / "App" / "Shared" / "Features" / "Settings" / "SettingsAppInfo.swift"
    text = info.read_text(encoding="utf-8")
    assert '/start/")' in text and "/#get-it" not in text


def test_the_app_sells_nothing():
    """App Review 3.1.1(a): no price, no call to buy, no hosting company to order from."""
    catalog = json.loads((ONBOARDING / "Onboarding.xcstrings").read_text(encoding="utf-8"))
    for key in catalog["strings"]:
        for language, text in words(key).items():
            assert not SELLING.search(text), f"{key} ({language}): {text}"


def test_the_plain_words_name_only_providers_the_server_supports():
    supported = {
        "Claude": '"Anthropic (Claude)"',
        "Mistral": '"mistral": "Mistral"',
        "OpenAI": '"openai": "OpenAI"',
    }
    models = (ROOT / "src" / "lineup_agent" / "llm_models.py").read_text(encoding="utf-8")
    for language, text in words("onboarding.simple.ai.detail").items():
        for name, entry in supported.items():
            assert name in text, language
            assert entry in models


def test_the_catalog_speaks_every_language():
    catalog = json.loads((ONBOARDING / "Onboarding.xcstrings").read_text(encoding="utf-8"))
    for key, entry in catalog["strings"].items():
        assert set(entry["localizations"]) == LANGUAGES, key
