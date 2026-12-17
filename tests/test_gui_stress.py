"""Large synthetic catalogue: browser geometry, long labels and scroll interactions."""
import os
import sys
import threading
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools" / "gui_simulator"))
from server import Simulator, serve

def main():
    os.environ["ALE_SIM_STRESS"] = "1"
    sim = Simulator()
    httpd = serve(sim, 0)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    out = ROOT / "gui-screenshots"
    out.mkdir(exist_ok=True)
    try:
        with sync_playwright() as p:
            browser = p.chromium.launch()
            page = browser.new_page(viewport={"width":1280,"height":720})
            page.goto(f"http://127.0.0.1:{httpd.server_port}/")
            canvas = page.locator("#canvas")
            expect(canvas).to_contain_text("106 results")
            listing = page.locator(".scroll").first
            assert listing.locator("button").count()==106
            listing.evaluate("(e)=>e.scrollTop=e.scrollHeight")
            name="Workshop specimen 094 with long mineral name"
            last=page.get_by_role("button",name=name+" | NobleCrystal",exact=False)
            expect(last).to_have_attribute("title", __import__("re").compile(name))
            last.click()
            expect(page.locator(".scroll").nth(1)).to_contain_text(name)
            expect(page.locator("#canvas > [data-kind=HorizontalBox]")).to_be_visible()
            page.screenshot(path=str(out / "1280x720-stress-long-names.png"))
            page.get_by_role("textbox",name="Search gemstone name").fill("Workshop specimen 094")
            expect(canvas).to_contain_text("1 results")
            page.get_by_role("button",name="Pin compare",exact=True).click()
            expect(canvas).to_contain_text("Pinned: "+name)
            page.screenshot(path=str(out / "1280x720-stress-pinned.png"))
            page.get_by_role("button",name="Close [F1/F8]",exact=True).click()
            expect(page.locator("#status")).to_contain_text("Input: game")
            browser.close()
        print("106-row synthetic catalogue, long names, fixed header and close passed")
    finally:
        httpd.shutdown()
        httpd.server_close()
        thread.join(timeout=3)
        sim.close()

if __name__ == "__main__":
    main()
