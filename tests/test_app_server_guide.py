"""The app's first screen says how to get a server with the site's own words and command."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ONBOARDING = ROOT / "apple" / "App" / "Shared" / "Features" / "Onboarding"
SITE = ROOT / "site"
LANGUAGES = {"en": "en", "fr": "fr", "es": "es", "zh-Hans": "zh"}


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


def test_the_plain_words_name_the_sites_hostinger_button():
    strings = json.loads((SITE / "src" / "strings.json").read_text(encoding="utf-8"))
    for language, text in words("onboarding.simple.rent.detail").items():
        assert strings[LANGUAGES[language]]["hostinger_button"] in text, language


def test_the_guides_anchor_is_on_the_sites_page():
    assert 'id="get-it"' in (SITE / "src" / "index.html").read_text(encoding="utf-8")
    info = ROOT / "apple" / "App" / "Shared" / "Features" / "Settings" / "SettingsAppInfo.swift"
    assert "/#get-it" in info.read_text(encoding="utf-8")


def test_the_catalog_speaks_every_language():
    catalog = json.loads((ONBOARDING / "Onboarding.xcstrings").read_text(encoding="utf-8"))
    for key, entry in catalog["strings"].items():
        assert set(entry["localizations"]) == set(LANGUAGES), key
