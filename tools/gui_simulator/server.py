"""Local browser renderer for the production Lua UMG view. No game process needed."""
import argparse
import json
import os
from pathlib import Path
import queue
import secrets
import shutil
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

class Simulator:
    def __init__(self, lua=None):
        executable = lua or next((p for n in ("lua5.4", "lua54", "lua") if (p := shutil.which(n))), None)
        if not executable:
            raise RuntimeError("Lua 5.4 not found; add it to PATH or use --lua PATH")
        env = os.environ.copy()
        env["LUA_PATH"] = str(ROOT / "AbyssalEnhanced" / "Scripts" / "?.lua") + ";" + str(HERE / "?.lua") + ";;"
        subprocess.run([executable, "-e", "assert(_VERSION == 'Lua 5.4', _VERSION)"], check=True, timeout=10)
        self.proc = subprocess.Popen([executable, str(HERE / "runner.lua")], cwd=ROOT, env=env,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                     text=True, encoding="utf-8", bufsize=1)
        self.lines = queue.Queue()
        def read():
            for line in self.proc.stdout:
                self.lines.put(line)
            self.lines.put(None)
        threading.Thread(target=read, daemon=True).start()
        try:
            self.state = self.command("snapshot")
        except Exception:
            self.close()
            raise

    def command(self, line):
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        raw = self.lines.get(timeout=10)
        if raw is None:
            raise RuntimeError("Lua simulator exited")
        self.state = json.loads(raw)
        return self.state

    def event(self, event):
        action = event.get("action")
        if action in ("open", "close"):
            return self.command(action)
        ident = event.get("id")
        if type(ident) is not int or ident < 1:
            raise ValueError("Invalid widget ID")
        if action == "click":
            value = ""
        elif action == "text":
            text = event.get("value")
            if not isinstance(text, str) or len(text) > 2048:
                raise ValueError("Invalid text")
            value = text.encode("utf-8").hex()
        elif action == "select":
            idx = event.get("value")
            if type(idx) is not int or not 0 <= idx < 10000:
                raise ValueError("Invalid selection")
            value = str(idx)
        else:
            raise ValueError("Invalid action")
        return self.command(f"{action} {ident} {value}")

    def close(self):
        if self.proc.poll() is None:
            self.proc.stdin.close()
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        self.proc.stdout.close()

def serve(sim, port=8765):
    token = secrets.token_urlsafe(24)
    html = (HERE / "index.html").read_text(encoding="utf-8").replace("__ALE_TOKEN__", token)

    class Handler(BaseHTTPRequestHandler):
        def send(self, body, content_type, status=200):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(body)

        def as_json(self, obj, status=200):
            self.send(json.dumps(obj, ensure_ascii=False).encode("utf-8"), "application/json", status)

        def auth(self):
            return secrets.compare_digest(self.headers.get("X-ALE-Token", ""), token)

        def do_GET(self):
            if self.path == "/":
                self.send(html.encode("utf-8"), "text/html; charset=utf-8")
            elif self.path == "/state" and self.auth():
                self.as_json(sim.state)
            else:
                self.send_error(404)

        def do_POST(self):
            if self.path != "/event" or not self.auth():
                self.send_error(403)
                return
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= 16000:
                    raise ValueError("Invalid request length")
                self.as_json(sim.event(json.loads(self.rfile.read(size))))
            except (ValueError, TypeError, AttributeError) as exc:
                self.as_json({"ok": False, "message": str(exc)}, 400)
            except Exception as exc:
                self.as_json({"ok": False, "message": str(exc)}, 500)

        def log_message(self, *_):
            pass

    return HTTPServer(("127.0.0.1", port), Handler)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lua", help="Path to Lua 5.4 executable")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    sim = Simulator(args.lua)
    try:
        with serve(sim, args.port) as httpd:
            print(f"Open http://127.0.0.1:{httpd.server_port}/ (synthetic data; Ctrl+C to stop)", flush=True)
            httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        sim.close()

if __name__ == "__main__":
    main()
