"""Exercise real production GUI callbacks through the simulator transport."""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools" / "gui_simulator"))
from server import Simulator

def walk(node):
    if node:
        yield node
        for child in node["children"]:
            yield from walk(child)

def nodes(sim):
    return list(walk(sim.state.get("tree")))

def label(node):
    if node["kind"] != "Button":
        return node["text"]
    child = node["children"][0]
    if child["kind"] == "HorizontalBox":
        return " | ".join(c["text"] for c in child["children"] if c["kind"] == "TextBlock" and c["text"])
    return child.get("text") or node.get("tooltip", "")

def click(sim, text):
    node = next(n for n in nodes(sim) if n["kind"] == "Button" and label(n) == text)
    assert sim.event({"action": "click", "id": node["id"]})["ok"]

def fill(sim, hint, value):
    node = next(n for n in nodes(sim) if n.get("hint") == hint)
    assert sim.event({"action": "text", "id": node["id"], "value": value})["ok"]

def text(sim, needle):
    assert any(needle in n["text"] for n in nodes(sim) if n["kind"] == "TextBlock"), needle

def main():
    sim = Simulator()
    try:
        text(sim, "12 results")
        assert sim.state["active"] and sim.state["timerActive"]
        assert any(n.get("anchors") for n in nodes(sim))
        assert any(n["kind"] == "HorizontalBox" and len(n["children"]) == 8 and n.get("anchors") for n in nodes(sim))
        text(sim, "Hardness:")
        assert any(n.get("brush",{}).get("DrawAs")==4 for n in nodes(sim) if isinstance(n.get("brush"),dict))
        assert any(n["kind"]=="SizeBox" and n.get("widthOverride")==19 for n in nodes(sim))
        assert any(n["kind"]=="Image" and "T_Icon_NobleCrystal" in n.get("texturePath","") for n in nodes(sim)), "Native faceted gem icon missing"
        assert any("AveriaSerif" in n.get("fontPath","") for n in nodes(sim)), "Native body font missing"
        assert any("SourceHanSerifSC-SemiBold_Font" in n.get("fontPath","") for n in nodes(sim)), "Native heading font missing"
        assert any(n["kind"]=="Button" and "T_Codex_ItemSelected_Background" in n.get("brush",{}).get("ResourcePath","") for n in nodes(sim)), "Codex selected-row frame missing"
        fill(sim, "Search gemstone name", "amethyst")
        text(sim, "1 results")
        before = [n["id"] for n in nodes(sim) if n["kind"]=="Button" and "Amethyst |" in label(n)]
        click(sim, "Pin compare")
        text(sim, "Pinned: Amethyst")
        assert any(n["kind"]=="Button" and label(n).startswith("* |") and "Amethyst" in label(n) for n in nodes(sim)), "Pinned row indicator missing"
        assert before == [n["id"] for n in nodes(sim) if n["kind"]=="Button" and "Amethyst |" in label(n)]
        click(sim, "Reset")
        ruby = next(n for n in nodes(sim) if n["kind"] == "Button" and label(n).startswith("Ruby |"))
        assert sim.event({"action":"click","id":ruby["id"]})["ok"]
        click(sim, "Compare")
        text(sim, "Amethyst vs Ruby")
        click(sim, "Clear pin")
        text(sim, "Pinned: None")
        combo = next(n for n in nodes(sim) if n["kind"] == "ComboBoxString" and n["options"][0] == "Family: All")
        assert sim.event({"action":"select","id":combo["id"],"value":combo["options"].index("Corundum")})["ok"]
        text(sim,"2 results")
        click(sim,"Reset")
        click(sim,"Commissions"); click(sim,"Read quest records"); text(sim,"Synthetic quest snapshot")
        click(sim,"Offers"); text(sim,"Offer 1 | Not accepted")
        click(sim,"Journal"); text(sim,"Condition 1: Mineral_Color")
        fill(sim,"Name / ID","amethyst"); click(sim,"Find candidates"); text(sim,"1 candidates")
        assert not sim.event({"action":"click","id":ruby["id"]})["ok"]
        click(sim,"Inventory"); click(sim,"Read inventory"); text(sim,"Amethyst (faceted gem)")
        click(sim,"French  x1"); text(sim,"FaceNum:")
        fill(sim,"Filter item / merchant asset name","missing"); click(sim,"Filter"); text(sim,"No matching records")
        click(sim,"Clear filter"); text(sim,"Amethyst (faceted gem)")
        click(sim,"Extraction"); fill(sim,"Target mineral","Amethyst"); fill(sim,"Host mineral","Calcite"); click(sim,"Compare"); assert any(n["kind"] == "HorizontalBox" and [c["text"] for c in n["children"]] == ["Host/target acid multiplier ratio:", "4"] for n in nodes(sim))
        click(sim,"Host details"); text(sim,"Calcite")
        click(sim,"Swap"); click(sim,"Compare"); text(sim,"Calcite vs Amethyst")
        click(sim,"Faceting"); click(sim,"Read facet data"); text(sim,"Owned 1")
        click(sim,"Owned methods"); text(sim,"Owned 1")
        click(sim,"Score history"); text(sim,"Score: 92")
        click(sim,"Batch plans"); fill(sim,"Comma-separated mineral names","Amethyst, Ruby"); click(sim,"Build plan"); text(sim,"2 minerals")
        click(sim,"Ruby | 0"); text(sim,"0 candidates")
        click(sim,"Amethyst | 1"); text(sim,"1 candidates")
        click(sim,"Export plan"); text(sim,"simulation only")
        click(sim,"Settings"); click(sim,"Save preferences"); text(sim,"simulation only")
        click(sim,"Catalogue"); fill(sim,"Search gemstone name","ruby")
        click(sim,"Close [F1/F8]")
        assert not sim.state["active"] and not sim.state["timerActive"] and sim.state["inputMode"] == "game" and not sim.state["cursor"]
        assert sim.event({"action":"open"})["ok"]
        text(sim,"1 results")
        print("GUI simulator: real Lua search, selection, comparison, tabs, read-only fixtures and cleanup passed")
    finally:
        sim.close()

if __name__ == "__main__":
    main()
