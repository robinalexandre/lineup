"""The scripts the remote browser runs in pages, run in a real Chromium when one is
installed (`patchright install chromium`); skipped otherwise, as in CI."""

import pytest

from lineup_agent.tools import browser as browser_module

# An account's invoices page, in short: a long side bar, then rows with a check box and a
# download button that is a bare icon.
INVOICES = """
<html><body>
<aside>{links}</aside>
<main>
  <h1>Invoices</h1>
  <table>{rows}</table>
</main>
</body></html>
"""
ROW = """
<tr>
  <td><input type="checkbox" aria-label="Select"></td>
  <td>{month} 2026</td><td>6,00 €</td>
  <td><button class="btn-icon"><svg class="icon-download"><use href="#download"></use>
  </svg></button></td>
</tr>
"""
MONTHS = ["March", "May", "June", "July"]
MARK = "data-agent-0123456789abcdef"


@pytest.fixture
async def page():
    async_api = pytest.importorskip("patchright.async_api")
    async with async_api.async_playwright() as playwright:
        try:
            chromium = await playwright.chromium.launch()
        except Exception as exc:
            pytest.skip(f"no Chromium to run the page scripts: {exc}")
        page = await chromium.new_page()
        links = "".join(f'<a href="/s{n}">Setting {n}</a>' for n in range(200))
        rows = "".join(ROW.format(month=m) for m in MONTHS)
        await page.set_content(INVOICES.format(links=links, rows=rows))
        yield page
        await chromium.close()


async def snapshot(page):
    return await page.evaluate(browser_module._SNAPSHOT_JS, {"max": 20, "mark": MARK})


async def find(page, row, name):
    return await page.evaluate(
        browser_module._ROW_TARGET_JS, {"row": row, "name": name, "mark": MARK}
    )


async def test_the_main_area_comes_before_a_long_side_bar_and_icons_get_a_name(page):
    data = await snapshot(page)

    names = [e["text"] for e in data["elements"]]
    assert names[:8] == [
        "Select",
        "download icon in row «March 2026 6,00 €»",
        "Select",
        "download icon in row «May 2026 6,00 €»",
        "Select",
        "download icon in row «June 2026 6,00 €»",
        "Select",
        "download icon in row «July 2026 6,00 €»",
    ]
    assert names[8] == "Setting 0"
    assert data["more"] == 188


async def test_an_icon_keeps_its_label_or_title(page):
    await page.evaluate(
        "() => { const b = document.querySelectorAll('button');"
        " b[0].setAttribute('aria-label', 'Download invoice');"
        " b[1].title = 'Télécharger'; }"
    )
    names = [e["text"] for e in (await snapshot(page))["elements"] if e["tag"] == "button"]
    assert names[:2] == ["Download invoice", "Télécharger"]


async def test_numbers_stay_the_same_while_the_page_does(page):
    first = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    await page.check("input[type=checkbox] >> nth=0")
    second = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}

    assert second == first


async def test_a_rows_icon_is_found_by_the_rows_text_never_its_check_box(page):
    clicked = []
    await page.expose_function("clicked", lambda month: clicked.append(month))
    await page.evaluate(
        "() => document.querySelectorAll('tr').forEach((tr) => tr.querySelector('button')"
        ".addEventListener('click', () => window.clicked(tr.cells[1].innerText)))",
        isolated_context=False,  # the page's own world, where the exposed function lives
    )

    found = await find(page, "July 2026", "download")
    await page.click(f"[{MARK}='{found['id']}']")
    alone = await find(page, "may 2026", "")
    await page.click(f"[{MARK}='{alone['id']}']")

    assert found["name"] == "download icon in row «July 2026 6,00 €»"
    assert clicked == ["July 2026", "May 2026"]
    missing = await find(page, "August 2026", "")
    assert missing["error"] == "No row shows «August 2026»."
    several = await find(page, "2026", "download")
    assert several["error"].startswith("Several match in «2026»")


CLICKABLE = """
<table>
  <tr class="opens" style="cursor: pointer">
    <td><label><input type="checkbox"></label></td><td><span>Call no. 3/4</span></td><td>01/10</td>
  </tr>
  <tr><td>Call no. 2/4</td><td>01/07</td></tr>
</table>
"""


async def test_a_row_that_opens_on_a_click_is_the_target_when_it_has_no_button(page):
    clicked = []
    await page.expose_function("clicked", lambda tag: clicked.append(tag))
    await page.set_content(CLICKABLE)
    await page.evaluate(
        "() => document.querySelector('.opens').addEventListener("
        "'click', (e) => window.clicked(e.target.tagName))",
        isolated_context=False,
    )

    found = await find(page, "call no. 3/4", "")
    await page.click(f"[{MARK}='{found['id']}']")

    # On its text, never on the check box beside it.
    assert found["name"] == "Call no. 3/4" and clicked == ["SPAN"]
    assert not await page.is_checked("input")
    named = await find(page, "Call no. 3/4", "pdf")
    assert "id" not in named and "give row without text" in named["error"]
    # Nothing says this one opens on a click: the model is told what else to try.
    plain = await find(page, "Call no. 2/4", "")
    assert "id" not in plain and "Click the text it shows instead" in plain["error"]


async def test_a_name_no_control_of_the_row_has_gets_the_ones_it_has(page):
    missing = await find(page, "July 2026", "pdf")

    icon = "download icon in row «July 2026 6,00 €»"
    ids = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    assert "no button or link named like «pdf»" in missing["error"]
    assert f"It has: {ids[icon]} «{icon}»" in missing["error"]


async def test_numbers_from_the_row_search_agree_with_the_snapshot(page):
    found = await find(page, "June 2026", "download")
    ids = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    assert ids["download icon in row «June 2026 6,00 €»"] == found["id"]


async def test_a_number_the_page_put_on_an_element_itself_comes_off(page):
    # The page plants a number before the first snapshot, then copies one and moves
    # another, as a page that read the attribute's name would.
    await page.evaluate(
        f"() => document.querySelector('aside a').setAttribute('{MARK}', '1')",
        isolated_context=False,
    )
    elements = (await snapshot(page))["elements"]
    ids = {e["text"]: e["id"] for e in elements}
    july, march = (
        ids["download icon in row «July 2026 6,00 €»"],
        ids["download icon in row «March 2026 6,00 €»"],
    )
    assert elements[0] == {**elements[0], "id": "1", "text": "Select"}
    assert ids["Setting 0"] != "1"
    await page.evaluate(
        "([mark, july, march]) => { const links = document.querySelectorAll('aside a');"
        " links[5].setAttribute(mark, july);"
        " document.querySelector(`[${mark}='${march}']`).removeAttribute(mark);"
        " links[6].setAttribute(mark, march); }",
        [MARK, july, march],
        isolated_context=False,
    )

    pinned = await browser_module.pin(page, MARK, july)

    assert await pinned.evaluate("el => el.closest('tr').cells[1].innerText") == "July 2026"
    assert await page.locator(f"[{MARK}='{july}']").count() == 1
    with pytest.raises(browser_module.ToolError, match="page changed"):
        await browser_module.pin(page, MARK, march)  # it left its element
    # Which element got which number stays in the scripts' own world.
    assert await page.evaluate(f"() => window['{MARK}']", isolated_context=False) is None
    again = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    assert again["download icon in row «July 2026 6,00 €»"] == july


async def clicks_of(page):
    clicked = []
    await page.expose_function("clicked", lambda month: clicked.append(month))
    await page.evaluate(
        "() => document.querySelectorAll('tr').forEach((tr) => tr.querySelector('button')"
        ".addEventListener('click', () => window.clicked(tr.cells[1].innerText)))",
        isolated_context=False,
    )
    return clicked


async def test_a_click_lands_on_the_element_resolved_even_if_the_number_moves_after(page):
    clicked = await clicks_of(page)
    ids = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    july = ids["download icon in row «July 2026 6,00 €»"]
    pinned = await browser_module.pin(page, MARK, july)
    # Between the check and the click, the page moves the number onto March's button.
    await page.evaluate(
        "([mark, july]) => { const b = document.querySelectorAll('button');"
        " b[3].removeAttribute(mark); b[0].setAttribute(mark, july); }",
        [MARK, july],
        isolated_context=False,
    )

    await pinned.click(timeout=5_000)

    assert clicked == ["July 2026"]


async def test_a_number_whose_element_left_the_page_is_refused(page):
    ids = {e["text"]: e["id"] for e in (await snapshot(page))["elements"]}
    july = ids["download icon in row «July 2026 6,00 €»"]
    await page.evaluate("() => document.querySelectorAll('tr')[3].remove()", isolated_context=False)

    with pytest.raises(browser_module.ToolError, match="page changed"):
        await browser_module.pin(page, MARK, july)
    with pytest.raises(browser_module.ToolError, match="number from the snapshot"):
        await browser_module.pin(page, MARK, "1'], a, [x='1")


async def test_a_check_box_without_a_label_is_named_as_one(page):
    await page.evaluate(
        "() => document.querySelectorAll('input').forEach((i) => i.removeAttribute('aria-label'))"
    )
    names = [e["text"] for e in (await snapshot(page))["elements"] if e["tag"] == "input"]
    assert names[0] == "checkbox in row «March 2026 6,00 €»"


async def test_the_signals_probe_reads_the_browser_from_the_pages_own_world(page):
    from lineup_agent import browser_signals

    signals = await page.evaluate(browser_signals.PROBE_JS, isolated_context=False)

    assert signals["time_zone"] and signals["languages"] and signals["user_agent"]
    assert isinstance(signals["webgl"], dict) and "available" in signals["webgl"]
    assert isinstance(signals["console_leak"], bool)
    assert "webdriver:" in browser_signals.report(signals)


async def test_a_text_is_clicked_where_it_shows_not_in_a_folded_menu(page):
    await page.set_content(
        '<nav style="display:none"><b>Annual files</b><b>Settings</b></nav>'
        "<ul><li><b id='row'>Annual files</b></li><li><b>Annual files</b></li></ul>"
    )

    shown = await browser_module.shown_first(page.locator("text=Annual files"))
    assert await shown.get_attribute("id") == "row"
    # Hidden everywhere, or not there yet: the first one, as the click itself decides.
    hidden = await browser_module.shown_first(page.locator("text=Settings"))
    assert await hidden.text_content() == "Settings"
    missing = await browser_module.shown_first(page.locator("text=Nowhere"))
    assert await missing.count() == 0
