"""Only the Claude Desktop window in the running PV Xpra session."""
import io
import os
import json
import socket
import socketserver
import subprocess
from http.server import BaseHTTPRequestHandler
from pathlib import Path

from PIL import Image, features
from Xlib import X, display, error
from Xlib.ext import composite, xtest

ORIGINS = set(os.environ.get("CW_ORIGINS", "").split())
WEBP = features.check("webp")
ASSETS = {"/mobile/": ("index.html", "text/html; charset=utf-8"),
          "/mobile/app.js": ("app.js", "application/javascript"),
          "/mobile/style.css": ("style.css", "text/css")}


def target(d):
    found = subprocess.run(["xdotool", "search", "--classname", r"^com\.anthropic\.claude$"],
                           capture_output=True, timeout=2)
    candidates = []
    for xid in found.stdout.split():
        w = d.create_resource_object("window", int(xid))
        try:
            pid = w.get_full_property(d.intern_atom("_NET_WM_PID"), X.AnyPropertyType)
            if (w.get_wm_class() != ("com.anthropic.claude", "com.anthropic.Claude")
                    or not w.get_wm_state() or not pid
                    or Path(f"/proc/{pid.value[0]}/exe").readlink() != Path("/usr/lib/claude-desktop/claude-desktop")):
                continue
            g = w.get_geometry()
            candidates.append((g.width*g.height, -w.id, w))
        except (error.XError, OSError):
            continue
    if not candidates:
        raise ValueError("closed")
    return max(candidates)[2]


def snapshot(w, g):
    pix = w.composite_name_window_pixmap()
    try:
        return pix.get_image(0, 0, g.width, g.height, X.ZPixmap, 0xffffffff).data
    finally:
        pix.free()


def frame(w, g, previous, pid=None, reader=False):
    raw = snapshot(w, g)
    tag = f'"{w.id}-{g.width}-{g.height}-{hash(raw)}-{pid or 0}"'
    if reader and pid:
        try:
            from reader import read
            return read(pid, g.width, g.height, w.id, tag, previous)
        except Exception:
            return 409, b"unsupported", "text/plain", {"X-PV-ID": str(w.id)}
    if tag == previous:
        return 204, b"", None, {}
    headers = {"ETag": tag, "X-PV-ID": str(w.id)}
    lines = []
    if pid:
        try:
            from reader import active_document, document_path, token
            uri = document_path(active_document(pid, g.width, g.height))
            if uri:
                headers["X-PV-Thread"] = token(uri)
        except Exception:
            # A non-chat page can still be controlled with remote taps.
            pass
        regions = {}
        try:
            from visible_text import visible_lines
            lines = visible_lines(pid, g.width, g.height, regions)
        except Exception:
            # AT-SPI can disappear during an app restart. Keep the lossless view usable.
            lines = []
        if "chat" in regions:
            headers["X-PV-Chat"] = ",".join(map(str, regions["chat"]))
        if "sidebar" in regions:
            headers["X-PV-Sidebar"] = str(regions["sidebar"])
        # The compositor can scroll while AT-SPI walks the document. Only
        # overlay text on a stable frame, and retry after the animation stops.
        if lines:
            current = snapshot(w, g)
            if current != raw:
                raw = current
                lines = []
                del headers["ETag"]
    image = Image.frombytes("RGB", (g.width, g.height), raw, "raw", "BGRX")
    buf = io.BytesIO()
    if WEBP:
        image.save(buf, "WEBP", lossless=True, method=1)
    else:
        image.save(buf, "PNG", compress_level=2)
    mime = "image/webp" if WEBP else "image/png"
    if lines:
        encoded = json.dumps(lines, ensure_ascii=False).encode()
        headers["X-PV-Text-Bytes"] = str(len(encoded))
        headers["X-PV-Image"] = mime
        return 200, encoded + buf.getvalue(), "application/octet-stream", headers
    return 200, buf.getvalue(), mime, headers


def control(d, w, g, data):
    action = data["action"]
    if data["id"] != w.id:
        raise ValueError("changed")
    if action == "wake":
        # With no Mac display, Xpra may map the client but leave its wrapper hidden.
        if w.get_attributes().map_state == X.IsUnviewable:
            parent = w.query_tree().parent
            if (parent.query_tree().parent == d.screen().root and
                    parent.query_tree().children == [w]):
                parent.map()
                d.sync()
                if w.get_attributes().map_state == X.IsViewable:
                    return
        subprocess.run(["xdotool", "windowmap", str(w.id), "windowactivate", str(w.id)],
                       timeout=2, check=True)
        return
    if [g.width, g.height] != data["size"]:
        raise ValueError("changed")
    if action in ("selectChat", "reply"):
        pid = w.get_full_property(d.intern_atom("_NET_WM_PID"), X.AnyPropertyType)
        try:
            import reader
            def write(text):
                control(d, w, g, dict(action="text", id=w.id, size=data["size"], text=text))
            if action == "reply":
                w.set_input_focus(X.RevertToParent, X.CurrentTime)
                d.sync()
            return reader.action(int(pid.value[0]), g.width, g.height, data, write)
        except Exception as exc:
            raise ValueError("control") from exc
    if action == "sidebar":
        if type(data.get("open")) is not bool:
            raise ValueError("sidebar")
        pid = w.get_full_property(d.intern_atom("_NET_WM_PID"), X.AnyPropertyType)
        try:
            from visible_text import set_sidebar
            if pid and set_sidebar(int(pid.value[0]), g.width, g.height, data["open"]):
                return
        except Exception as exc:
            raise ValueError("sidebar") from exc
        raise ValueError("sidebar")
    if action in ("tap", "scroll"):
        x, y = data["x"], data["y"]
        if not (type(x) is type(y) is int and 0 <= x < g.width and 0 <= y < g.height):
            raise ValueError("bounds")
        steps = 1 if action == "tap" else data["steps"]
        if type(steps) is not int or not 1 <= abs(steps) <= 6:
            raise ValueError("steps")
        button = 1 if action == "tap" else (5 if steps > 0 else 4)
        root = d.screen().root
        parent = w.query_tree().parent
        top = w if parent == root else parent
        top.configure(stack_mode=X.Above)
        w.set_input_focus(X.RevertToParent, X.CurrentTime)
        d.sync()
        d.grab_server()
        try:
            pos = root.translate_coords(w, x, y)
            xtest.fake_input(d, X.MotionNotify, x=pos.x, y=pos.y)
            p = root.query_pointer()
            if (p.child != top or p.root_x != pos.x or p.root_y != pos.y or
                    (top != w and top.query_pointer().child != w) or
                    p.mask & ~(X.LockMask | X.Mod2Mask)):
                raise ValueError("focus")
            for _ in range(abs(steps)):
                xtest.fake_input(d, X.ButtonPress, button)
                xtest.fake_input(d, X.ButtonRelease, button)
        finally:
            d.ungrab_server()
            d.sync()
        return
    if (d.get_input_focus().focus != w or
            d.screen().root.query_pointer().mask & ~(X.LockMask | X.Mod2Mask)):
        raise ValueError("focus")
    if action == "text":
        s = data["text"]
        if not isinstance(s, str) or not 0 < len(s) <= 128 or not all(
                c.isprintable() or c in "\u200d\u3000\xa0" for c in s):
            raise ValueError("text")
        result = subprocess.run([str(Path(__file__).with_name("ime"))],
                                input=json.dumps([w.id, s]).encode()+b"\n",
                                capture_output=True, timeout=10)
        if result.stdout != b"ok\n":
            raise ValueError("focus")
    elif action == "key" and data["key"] in ("Return", "BackSpace", "Escape"):
        subprocess.run(["xdotool", "key", "--window", str(w.id), data["key"]],
                       check=True, timeout=2)
    else:
        raise ValueError("action")


def request(data, previous, hd=False, reader=False):
    d = display.Display()
    try:
        w = target(d)
        if w.get_attributes().map_state != X.IsViewable and (data is None or data.get("action") != "wake"):
            return 409, b"hidden", "text/plain", {"X-PV-ID": str(w.id)}
        g = w.get_geometry()
        if data is None:
            pid = w.get_full_property(d.intern_atom("_NET_WM_PID"), X.AnyPropertyType)
            return frame(w, g, previous, int(pid.value[0]) if (hd or reader) and pid else None, reader)
        control(d, w, g, data)
        return 204, b"", None, {}
    finally:
        d.close()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, code, body=b"", kind=None, headers=None):
        self.send_response(code)
        if kind:
            self.send_header("Content-Type", kind)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_api(self, data=None):
        if self.headers.get("X-PV") != "1":
            return self.reply(403)
        try:
            response = request(data, self.headers.get("If-None-Match"),
                               self.headers.get("X-PV-HD") == "1",
                               self.headers.get("X-PV-Reader") == "1")
        except (KeyError, TypeError, ValueError) as exc:
            return self.reply(409, b"closed" if str(exc) == "closed" else b"retry")
        except (error.XError, error.DisplayError, OSError, subprocess.SubprocessError):
            return self.reply(503)
        self.reply(*response)

    def do_GET(self):
        if self.path in ASSETS:
            name, kind = ASSETS[self.path]
            self.reply(200, Path(name).read_bytes(), kind)
        elif self.path == "/mobile/frame":
            self.handle_api()
        else:
            self.reply(404)

    def do_POST(self):
        if (self.path != "/mobile/input" or self.headers.get("Origin") not in ORIGINS
                or self.headers.get_content_type() != "application/json"):
            return self.reply(403)
        try:
            length = int(self.headers["Content-Length"])
            if not 0 < length <= 8192:
                raise ValueError
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                raise ValueError
        except (ValueError, TypeError):
            return self.reply(400)
        self.handle_api(data)


if __name__ == "__main__":
    with socketserver.UnixStreamServer("/run/cw-mobile.sock", Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)
        server.serve_forever()
