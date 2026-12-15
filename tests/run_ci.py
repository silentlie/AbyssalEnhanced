"""Run all self-contained tests with Lua 5.4; no game assets needed."""
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "AbyssalEnhanced" / "Scripts"
TESTS = ROOT / "tests"


def executable(*names):
    for name in names:
        found = shutil.which(name)
        if found:
            return found
    raise SystemExit(f"Install Lua 5.4 and luac (missing {names})")


def run(*args):
    print("+", *args, flush=True)
    subprocess.run(args, cwd=ROOT, check=True, timeout=60, env=env)


lua = executable("lua5.4", "lua54", "lua")
luac = executable("luac5.4", "luac54", "luac")
env = os.environ.copy()
env["LUA_PATH"] = str(SCRIPTS / "?.lua") + ";;"
run(lua, "-e", "assert(_VERSION == 'Lua 5.4', _VERSION)")
version = subprocess.check_output([luac, "-v"], text=True, stderr=subprocess.STDOUT)
if "Lua 5.4" not in version:
    raise SystemExit("Expected Lua 5.4 compiler: " + version)
sources = sorted(SCRIPTS.rglob("*.lua"))
tests = sorted(TESTS.rglob("test_*.lua"))
if not (SCRIPTS / "main.lua").is_file() or not tests:
    raise SystemExit("Missing entrypoint or tests")
for path in sources + sorted(TESTS.rglob("*.lua")):
    run(luac, "-p", str(path))
for path in tests:
    run(lua, str(path))
print(f"PASS: {len(sources)} production Lua files compiled; {len(tests)} test suites passed.")
