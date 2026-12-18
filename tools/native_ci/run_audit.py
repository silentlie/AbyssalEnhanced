"""Run the real UE4SS audit in a dedicated, operator-provisioned Windows installation."""
import csv
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
MARKER = "ALE dedicated CI installation"
SOURCE = ROOT / "AbyssalEnhanced"
BRIDGE = Path(__file__).with_name("ale_ci_native.lua")
TIMEOUT = 420


def validate_report(report, token):
    if not isinstance(report, dict):
        raise ValueError("Expected an audit object")
    if report.get("ciRunId") != token or report.get("ciWorkshopVerified") is not True:
        raise ValueError("Report was not produced in this CI workshop session")
    if report.get("schema") != 1 or report.get("source") != "UE4SS loaded-object scan; metadata only":
        raise ValueError("Unexpected audit schema/source")
    if report.get("metadataOnly") is not True or report.get("mutations") != 0 or report.get("widgetInstantiation") != 0:
        raise ValueError("Audit was not metadata-only")
    if report.get("scanError"):
        raise ValueError("Native scan failed: " + str(report["scanError"]))
    visited = report.get("visited")
    widgets, candidates = report.get("widgets"), report.get("candidates")
    if type(visited) is not int or visited <= 0 or not isinstance(widgets, list) or not widgets:
        raise ValueError("No real Unreal objects or widget blueprints discovered")
    if not isinstance(candidates, list) or not candidates:
        raise ValueError("No relevant game assets discovered")
    summary = report.get("summary")
    if not isinstance(summary, dict) or summary.get("widgetBlueprints") != len(widgets) or summary.get("candidateAssets") != len(candidates):
        raise ValueError("Audit summary does not agree with its records")
    return summary


def game_install(exe):
    exe = Path(exe).resolve(strict=True)
    if not exe.is_file() or not exe.name.lower().endswith("-win64-shipping.exe"):
        raise ValueError("ALE_NATIVE_GAME_EXE must point to the actual Win64 shipping executable")
    win64 = exe.parent
    if win64.name.lower() != "win64" or win64.parent.name.lower() != "binaries":
        raise ValueError("Expected GCMC/Binaries/Win64 installation layout")
    marker = win64 / ".ale-ci-test-install"
    if not marker.is_file() or marker.read_text(encoding="utf-8-sig").strip() != MARKER:
        raise ValueError("Dedicated test-install marker is missing or incorrect")
    mods = win64 / "ue4ss" / "Mods"
    if not mods.is_dir():
        raise ValueError("UE4SS Mods directory is missing")
    mod = mods / "AbyssalEnhanced"
    if os.path.lexists(mod):
        raise ValueError("Refusing to overwrite existing AbyssalEnhanced installation")
    return exe, mod


def ensure_not_running(exe):
    output = subprocess.check_output(["tasklist", "/FO", "CSV", "/NH"], text=True, errors="replace")
    if any(row and row[0].casefold() == exe.name.casefold() for row in csv.reader(output.splitlines())):
        raise RuntimeError("A game process is already running; refusing to touch its installation")


def install_mod(mod, source=SOURCE, bridge=BRIDGE):
    # Caller owns the freshly created directory and cleans it in finally.
    shutil.copytree(source / "Scripts", mod / "Scripts")
    shutil.copyfile(source / "enabled.txt", mod / "enabled.txt")
    (mod / "output").mkdir()
    shutil.copyfile(bridge, mod / "Scripts" / "ale_ci_native.lua")
    with (mod / "Scripts" / "main.lua").open("a", encoding="utf-8") as main:
        main.write("\n-- Native CI copy only\nrequire('ale_ci_native').run()\n")


def arguments(raw):
    args = json.loads(raw or "[]")
    if not isinstance(args, list) or any(not isinstance(arg, str) for arg in args):
        raise ValueError("ALE_NATIVE_GAME_ARGS_JSON must be a JSON array of strings")
    return args


def wait_for_report(process, output, token, timeout=TIMEOUT):
    report_path = output / f"runtime-ui-audit-{token}.json"
    error_path = output / f"ci-error-{token}.json"
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if error_path.is_file():
            raise RuntimeError(json.loads(error_path.read_text(encoding="utf-8"))["error"])
        if report_path.is_file():
            report = json.loads(report_path.read_text(encoding="utf-8"))
            return validate_report(report, token)
        if process.poll() is not None:
            raise RuntimeError(f"Game exited before audit completed ({process.returncode})")
        time.sleep(1)
    raise TimeoutError("No fresh native audit; check UE4SS, game launch, workshop fixture and loader")


def capture_game_window(pid, destination):
    """Optional evidence only: capture a visible window owned by this exact game PID."""
    import ctypes
    from ctypes import wintypes
    from PIL import ImageGrab

    user32 = ctypes.WinDLL("user32", use_last_error=True)
    user32.GetWindowThreadProcessId.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.DWORD)]
    user32.IsWindowVisible.argtypes = [wintypes.HWND]
    user32.GetClientRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
    callback_type = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
    user32.EnumWindows.argtypes = [callback_type, wintypes.LPARAM]
    windows = []

    @callback_type
    def consider(hwnd, _):
        owner = wintypes.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        rect = wintypes.RECT()
        if owner.value == pid and user32.IsWindowVisible(hwnd) and user32.GetClientRect(hwnd, ctypes.byref(rect)):
            area = (rect.right - rect.left) * (rect.bottom - rect.top)
            if area > 0:
                windows.append((area, hwnd))
        return True

    user32.EnumWindows(consider, 0)
    if not windows:
        raise RuntimeError("No visible game-owned window")
    # Pillow >=11.2.1 captures the selected window, never the entire desktop.
    image = ImageGrab.grab(window=max(windows)[1])
    if not image.convert("RGB").getbbox():
        raise RuntimeError("Game window capture was blank")
    image.save(destination)


def stop(process):
    if process is not None and process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=10)


def main():
    if sys.platform != "win32":
        raise RuntimeError("Native audit requires the dedicated Windows runner")
    exe, mod = game_install(os.environ["ALE_NATIVE_GAME_EXE"])
    ensure_not_running(exe)
    args = arguments(os.environ.get("ALE_NATIVE_GAME_ARGS_JSON"))
    # Optional runner-owned fixture loader, not repository-controlled game input.
    raw_loader = os.environ.get("ALE_NATIVE_WORKSHOP_LOADER")
    loader = Path(raw_loader).resolve(strict=True) if raw_loader else None
    if loader and (not loader.is_file() or loader.suffix.lower() != ".py"):
        raise ValueError("Workshop loader must be a runner-owned Python script")
    run_id = os.environ.get("GITHUB_RUN_ID", "0")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "0")
    if not run_id.isdecimal() or not attempt.isdecimal():
        raise ValueError("Invalid GitHub run identity")
    output = (ROOT / "native-audit-artifacts" / f"{run_id}-{attempt}").resolve()
    # A unique, newly created subdirectory prevents stale artifact reuse.
    token = uuid.uuid4().hex
    output = output / token
    output.mkdir(parents=True)
    env = os.environ.copy()
    env.update(ALE_CI_RUN_ID=token, ALE_CI_OUTPUT_DIR=str(output))
    # Do not pass GitHub's token to the normally licensed game/fixture process.
    for key in ("GITHUB_TOKEN", "GH_TOKEN", "ACTIONS_RUNTIME_TOKEN", "ACTIONS_ID_TOKEN_REQUEST_TOKEN"):
        env.pop(key, None)
    process = loader_process = None
    mod.mkdir(exist_ok=False)
    try:
        install_mod(mod)
        print("Launching dedicated game installation", flush=True)
        process = subprocess.Popen([str(exe), *args], cwd=exe.parent, env=env)
        if loader:
            loader_process = subprocess.Popen([sys.executable, str(loader), str(process.pid)], cwd=loader.parent, env=env)
        summary = wait_for_report(process, output, token)
        print(f"Native audit passed: {summary['widgetBlueprints']} widget blueprints, {summary['candidateAssets']} assets", flush=True)
        try:
            capture_game_window(process.pid, output / "workshop.png")
        except Exception as exc:
            print(f"::warning::Optional game-window screenshot unavailable: {exc}", flush=True)
    except Exception as exc:
        (output / "ci-failure.json").write_text(json.dumps({"ciRunId": token, "error": str(exc)}), encoding="utf-8")
        raise
    finally:
        # Stop only child processes created by this run. Leave the temporary mod
        # in place if a process cannot be stopped rather than deleting live files.
        stop(loader_process)
        stop(process)
        ensure_not_running(exe)
        shutil.rmtree(mod)


if __name__ == "__main__":
    main()
