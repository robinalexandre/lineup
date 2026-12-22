"""The App Store texts in apple/AppStore fit Apple's limits (apple/AppStore/check_metadata.py)."""

from __future__ import annotations

import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "apple" / "AppStore"


def load_checker():
    spec = importlib.util.spec_from_file_location("check_metadata", ROOT / "check_metadata.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


checker = load_checker()


def write(folder: Path, files: dict[str, str]) -> None:
    for name, text in files.items():
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text + "\n", encoding="utf-8")


BASE = {
    "name.txt": "Lineup - Home Agent",
    "subtitle.txt": "Your day, from your server",
    "description.txt": "A companion app.",
    "keywords.txt": "reminders,widgets",
    "support_url.txt": "https://support.example.org",
}


def test_the_repository_texts_pass():
    errors = checker.check(ROOT / "metadata", release=False, forbidden=checker.forbidden_words())
    assert errors == []


def test_the_docs_show_the_texts_as_they_are():
    assert checker.check_docs(ROOT / "metadata") == []
    copied = checker.DOC_BLOCK.findall(checker.DOCS[0].read_text(encoding="utf-8"))
    assert {"fr-FR/description.txt", "en-US/description.txt", "review_information/notes.txt"} <= {
        block[1] for block in copied
    }


def test_writing_the_docs_copies_each_file_into_its_block(tmp_path):
    write(tmp_path / "metadata" / "en-US", {**BASE, "description.txt": "Line one.\nLine two."})
    doc = tmp_path / "app-store.md"
    doc.write_text(
        "Intro\n\n<!-- metadata: en-US/description.txt -->\n```text\nold\n```\n\n"
        "<!-- metadata: en-US/missing.txt -->\n```text\nkept\n```\n",
        encoding="utf-8",
    )
    errors = checker.check_docs(tmp_path / "metadata", (doc,))
    assert "app-store.md: the copy of en-US/description.txt differs from the file" in errors[0]
    assert "en-US/missing.txt is not a metadata file" in errors[1]
    checker.write_docs(tmp_path / "metadata", (doc,))
    assert "```text\nLine one.\nLine two.\n```" in doc.read_text(encoding="utf-8")
    assert "```text\nkept\n```" in doc.read_text(encoding="utf-8")


def test_every_locale_folder_is_checked(tmp_path):
    write(tmp_path / "en-US", BASE)
    write(tmp_path / "de-DE", {**BASE, "subtitle.txt": "x" * 31})
    write(tmp_path / "screenshots", {"note.txt": "not a locale"})
    errors = checker.check(tmp_path, release=False)
    assert errors == ["de-DE/subtitle.txt: 31 characters, at most 30"]


def test_missing_fields_keywords_and_forbidden_words(tmp_path):
    write(
        tmp_path / "en-US",
        {**BASE, "keywords.txt": "agent, widgets,widgets", "promotional_text.txt": "Try beta"},
    )
    (tmp_path / "en-US" / "support_url.txt").unlink()
    forbidden = checker.re.compile(r"\b(beta)\b", checker.re.IGNORECASE)
    errors = checker.check(tmp_path, release=False, forbidden=forbidden)
    assert "en-US/support_url.txt: missing" in errors
    assert "en-US/keywords.txt: no space around the commas, it counts" in errors
    assert "en-US/keywords.txt: a keyword is repeated" in errors
    assert "en-US/keywords.txt: 'agent' is already in the name" in errors
    assert "en-US/promotional_text.txt: 'beta' must not appear in the store texts" in errors


def test_the_review_notes_of_each_platform_are_checked(tmp_path):
    write(tmp_path / "en-US", BASE)
    write(tmp_path / "review_information", {"notes.txt": "Fine", "notes_mac.txt": "x" * 4001})
    errors = checker.check(tmp_path, release=False)
    assert errors == ["review_information/notes_mac.txt: 4001 characters, at most 4000"]


def test_a_mark_the_description_may_name_stays_out_of_the_other_fields(tmp_path):
    texts = {"description.txt": "Talk to it on Acme.", "promotional_text.txt": "Acme inside"}
    write(tmp_path / "en-US", {**BASE, **texts})
    forbidden = checker.re.compile(r"\b(acme)\b", checker.re.IGNORECASE)
    errors = checker.check(tmp_path, release=False, forbidden=forbidden, marks=frozenset({"acme"}))
    assert errors == ["en-US/promotional_text.txt: 'Acme' must not appear in the store texts"]
    assert len(checker.check(tmp_path, release=False, forbidden=forbidden, marks=frozenset())) == 2
    assert {"whatsapp", "telegram"} <= checker.description_marks()


def test_french_spacing_only_for_french_locales(tmp_path):
    write(tmp_path / "en-US", {**BASE, "description.txt": "Hello: there"})
    write(tmp_path / "fr-CA", {**BASE, "description.txt": "Bonjour : toi"})
    errors = checker.check(tmp_path, release=False)
    assert len(errors) == 1 and errors[0].startswith("fr-CA/description.txt: no narrow")
    checker.fix(tmp_path)
    assert checker.check(tmp_path, release=False) == []


def test_release_refuses_placeholders_in_texts_and_pages(tmp_path):
    metadata = tmp_path / "metadata"
    write(metadata / "en-US", {**BASE, "support_url.txt": "{{SUPPORT_URL}}"})
    write(tmp_path, {"privacy-policy.md": "Contact: {{CONTACT_EMAIL}}"})
    assert checker.check(metadata, release=False) == []
    errors = checker.check(metadata, release=True)
    assert "en-US/support_url.txt: {{SUPPORT_URL}} is still a placeholder" in errors
    assert "privacy-policy.md: {{CONTACT_EMAIL}} is still a placeholder" in errors


def test_name_options(tmp_path):
    write(
        tmp_path / "en-US",
        {**BASE, "name_options.txt": "# names\nLineup - Agent | Your agent, at home"},
    )
    errors = checker.check(tmp_path, release=False)
    assert "en-US/name_options.txt: the first option is not name.txt" in errors
    assert "en-US name option 'Lineup - Agent': the subtitle repeats 'agent'" in errors
