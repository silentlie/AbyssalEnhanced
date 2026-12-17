"""Real Chromium interaction + screenshot artifacts of the simulated UMG layout."""
import sys
import threading
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools" / "gui_simulator"))
from server import Simulator, serve

def main():
    sim = Simulator()
    httpd = serve(sim, 0)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    out = ROOT / "gui-screenshots"
    out.mkdir(exist_ok=True)
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch()
            for width,height in [(1280,720),(1440,900),(1920,1080)]:
                page = browser.new_page(viewport={"width":width,"height":height})
                page.goto(f"http://127.0.0.1:{httpd.server_port}/")
                if not sim.state["active"]:
                    page.get_by_role("button",name="Open / reopen",exact=True).click()
                def button(label):
                    return page.get_by_role("button",name=label,exact=True)
                def see(value):
                    expect(page.locator("#canvas")).to_contain_text(value)
                def shot(name):
                    # Check actual browser geometry for visible top-level controls.
                    broken = page.locator("#canvas > button, #canvas > input, #canvas > select").evaluate_all(
                        "(els) => els.filter(e => e.clientWidth < 40 || e.clientHeight < 22 || (e.tagName === 'BUTTON' && e.scrollWidth > e.clientWidth+2)).map(e=>e.textContent||e.placeholder)"
                    )
                    assert not broken, f"{width}x{height} {name}: clipped controls {broken}"
                    cramped = page.locator("#canvas > button, #canvas > input, #canvas > select").evaluate_all(
                        "(els)=>els.filter(e=>{const s=getComputedStyle(e);return e.clientHeight-parseFloat(s.paddingTop)-parseFloat(s.paddingBottom)+1<parseFloat(s.fontSize)*1.2}).map(e=>e.textContent||e.placeholder)"
                    )
                    assert not cramped, f"{width}x{height} {name}: insufficient text space {cramped}"
                    input_fonts = page.locator("#canvas > input").evaluate_all("(els)=>els.map(e=>parseFloat(getComputedStyle(e).fontSize))")
                    assert all(size <= 16 for size in input_fonts), f"{width}x{height} {name}: oversized editable field {input_fonts}"
                    title = page.locator("#canvas > [data-kind=TextBlock]").filter(has_text="ABYSSAL ENHANCED")
                    assert title.evaluate("(e)=>e.scrollHeight <= e.clientHeight+2"), f"{width}x{height}: clipped title"
                    subtitle = page.locator("#canvas > [data-kind=TextBlock]").filter(has_text="Workshop reference")
                    assert subtitle.evaluate("(e)=>e.scrollHeight <= e.clientHeight+2"), f"{width}x{height}: clipped subtitle"
                    page.screenshot(path=str(out / f"{width}x{height}-{name}.png"))
                see("ABYSSAL ENHANCED")
                # Reset session state before each viewport.
                if not button("> Catalogue").count():
                    button("Catalogue").click()
                button("Reset").click()
                see("12 results")
                if width == 1280:
                    # Force old text response to render while a newer edit is queued.
                    page.evaluate("""() => {
                        const original = window.fetch.bind(window);
                        window.editGates = [];
                        window.fetch = async (url, opts) => {
                            const response = await original(url, opts);
                            if (url === '/event' && JSON.parse(opts.body).action === 'text'
                                && window.editGates.length < 2) {
                                await new Promise(resolve => window.editGates.push(resolve));
                            }
                            return response;
                        };
                    }""")
                    field = page.get_by_role("textbox", name="Search gemstone name")
                    assert float(field.evaluate("(e)=>parseFloat(getComputedStyle(e).fontSize)")) <= 16
                    field.fill("am"); field.press("Enter")
                    page.wait_for_function("window.editGates.length === 1")
                    field.fill("amethyst"); field.press("Enter")
                    page.evaluate("window.editGates[0]()")
                    page.wait_for_function("window.editGates.length === 2")
                    expect(field).to_have_value("amethyst")
                    page.evaluate("window.editGates[1]()")
                    see("1 results")
                    button("Reset").click(); see("12 results")
                page.get_by_role("button",name=__import__("re").compile(r"^>? ?Agate \|")).click()
                expect(page.locator(".scroll").nth(1)).to_contain_text("Agate")
                shot("catalogue")
                # Only the selected catalogue row should use the Codex selection texture;
                # all other rows remain flat parchment for readable dark text.
                row_buttons = page.locator(".scroll").first.locator(":scope > button")
                backgrounds = row_buttons.evaluate_all("(els)=>els.map(e=>getComputedStyle(e).backgroundImage)")
                assert sum(value != "none" for value in backgrounds) == 1, backgrounds
                button("My licence").click(); see("Raw entry weight:"); shot("catalogue-sources")
                button("Details").click(); see("PROPERTIES")
                header = page.locator("#canvas > [data-kind=HorizontalBox]")
                expect(header).to_contain_text("Mineral")
                expect(header).to_contain_text("Colour")
                nb = button("> Catalogue").bounding_box()
                assert nb and nb['x'] + nb['width'] < header.bounding_box()['x'], 'Sidebar overlaps workspace'
                listing = page.locator(".scroll").first
                hb, lb = header.bounding_box(), listing.bounding_box()
                assert hb and lb and hb["x"] >= lb["x"]-2 and hb["x"]+hb["width"] <= lb["x"]+lb["width"]+2, (hb, lb)
                cells = header.locator(":scope > .widget")
                assert cells.count() == 8
                for cell in cells.all():
                    cb = cell.bounding_box()
                    assert cb and cb["x"] >= hb["x"]-2 and cb["x"]+cb["width"] <= hb["x"]+hb["width"]+2, (cb, hb)
                listing.evaluate("(e) => e.scrollTop = e.scrollHeight")
                expect(header).to_be_visible()
                listing.evaluate("(e) => e.scrollTop = 0")
                page.get_by_role("textbox",name="Search gemstone name").fill("amethyst")
                see("1 results"); button("Pin compare").click(); see("Pinned: Amethyst")
                button("Reset").click(); see("12 results")
                page.get_by_role("button",name="Ruby | Corundum",exact=False).click()
                button("Compare").click(); see("Amethyst vs Ruby"); shot("comparison")
                button("Extraction").click()
                button("Use selected gem").click()
                button("Use pinned gem").click()
                expect(page.get_by_role("textbox",name="Target mineral")).to_have_value("Ruby")
                expect(page.get_by_role("textbox",name="Host mineral")).to_have_value("Amethyst")
                button("Compare").click(); see("Ruby vs Amethyst"); shot("extraction-handoff")
                button("Catalogue").click()
                button("Clear pin").click(); see("Pinned: None")
                for tab,action,expected in [
                    ("Commissions","Read quest records","Synthetic quest snapshot"),
                    ("Inventory","Read inventory","Synthetic inventory"),
                    ("Extraction",None,"Compare raw mineral properties"),
                    ("Faceting","Read facet data","Synthetic facets"),
                    ("Batch plans",None,"Batch source lookup"),
                    ("Settings",None,"Preferences | Read-only gameplay")]:
                    button(tab).click()
                    if action: button(action).click()
                    see(expected)
                    if tab == "Extraction":
                        page.get_by_role("textbox",name="Target mineral").fill("Amethyst")
                        page.get_by_role("textbox",name="Host mineral").fill("Calcite")
                        button("Compare").click(); see("Amethyst vs Calcite")
                        button("Host details").click(); expect(page.locator(".scroll").nth(1)).to_contain_text("Calcite")
                    elif tab == "Batch plans":
                        batch_input = page.get_by_role("textbox",name="Comma-separated mineral names")
                        batch_input.fill("")
                        button("Add selected gem").click()
                        expect(batch_input).to_have_value("Ruby")
                        batch_input.fill("Amethyst, Ruby")
                        button("Build plan").click(); see("2 minerals")
                    elif tab == "Commissions":
                        page.get_by_role("textbox",name="Name / ID").fill("amethyst")
                        button("Find candidates").click(); see("1 candidates")
                        button("Offers").click(); see("Offer 1 | Not accepted"); shot("commission-offers")
                        button("Journal").click(); see("Condition 1: Mineral_Color")
                    if tab == "Inventory":
                        button("French  x1").click(); expect(page.locator(".scroll").first).to_contain_text("French")
                        expect(page.locator(".scroll").first).to_contain_text("FaceNum:")
                        shot("inventory-item")
                        button("Read inventory").click(); expect(page.locator(".scroll").first).to_contain_text("MineralRowName: Amethyst")
                        selected = page.locator(".scroll").nth(1).get_by_role("button", name=__import__("re").compile(r"^>"))
                        expect(selected).to_have_count(1)
                        button("Export snapshot").click(); see("Exported: simulation only")
                        expect(selected).to_have_count(0)
                        button("Read inventory").click(); expect(page.locator(".scroll").first).to_contain_text("MineralRowName: Amethyst")
                    elif tab == "Faceting":
                        button("Score history").click(); see("Score: 92"); shot("facet-scores")
                        button("All methods").click(); see("Owned 1")
                    elif tab == "Batch plans":
                        button("Ruby | 0").click(); see("0 candidates")
                        button("Amethyst | 1").click(); see("1 candidates")
                    if tab == "Commissions":
                        guidance = page.get_by_text("Approximate colours; native probe in Settings.", exact=True)
                        expect(guidance).to_have_attribute("title", "Native probe: ale_native_colour RECORD CONDITION confirm (save first).")
                        assert guidance.evaluate("(e)=>e.scrollHeight <= e.clientHeight+2"), f"{width}x{height}: clipped commission guidance"
                    if tab == "Settings":
                        notes = page.locator("#canvas > [data-kind=TextBlock]").filter(has_text="ale_native_colour RECORD CONDITION confirm")
                        expect(notes).to_contain_text("save first")
                        assert notes.evaluate("(e)=>e.scrollHeight <= e.clientHeight+2"), f"{width}x{height}: clipped workshop notes"
                    shot(tab.lower().replace(" ","-"))
                button("Close [F1/F8]").click()
                expect(page.locator("#status")).to_contain_text("Input: game")
                expect(page.locator("#status")).to_contain_text("Timer: false")
                page.close()
            browser.close()
        print("Chromium interaction tests and screenshot capture passed")
    finally:
        httpd.shutdown()
        httpd.server_close()
        thread.join(timeout=3)
        sim.close()

if __name__ == "__main__":
    main()
