#!/usr/bin/env python3
"""A one-page form for trying the pill search in a browser.

Usage: serve.py pills.sqlite [--port 8770] [--host 127.0.0.1]

Use --host 0.0.0.0 to try it from a phone on the same network. It holds
no patient data and stores nothing. Proof of concept only: not for clinical use.
"""
import argparse, html, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pillsearch import Index

COLORS = ["", "white", "yellow", "orange", "pink", "red", "brown", "blue", "green", "purple", "gray", "black", "turquoise"]
SHAPES = ["", "round", "oval", "capsule", "rectangle", "triangle", "square", "diamond", "pentagon", "hexagon", "octagon", "tear"]
PAGE = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Pill search (proof of concept)</title>
<style>body{font:16px system-ui;margin:1rem auto;max-width:40rem;padding:0 1rem}
input,select,button{font:inherit;padding:.4rem;margin:.2rem 0}label{display:block;margin-top:.5rem}
.c{border:1px solid #ccc;border-radius:.5rem;padding:.6rem;margin:.6rem 0}.s{color:#555;font-size:.9rem}
.w{background:#fff3cd;padding:.6rem;border-radius:.5rem}.n{background:#eee;padding:.6rem;border-radius:.5rem}</style>
<h1>Pill search</h1><p class=w>Proof of concept. Appearance does not confirm contents.
Poison Control: 1-800-222-1222.</p>
<form><label>Imprint (both sides, any order) <input name=q value="%(q)s" autofocus></label>
<label>Colour <select name=color>%(colors)s</select></label>
<label>Shape <select name=shape>%(shapes)s</select></label>
<label>Longest side in mm (optional) <input name=size value="%(size)s" inputmode=decimal size=5></label>
<button>Search</button></form>%(results)s
<p class=s>Source: National Library of Medicine (%(source)s). Supplements and vitamins are mostly not included.</p>"""


def options(values, chosen):
    return "".join(f"<option{' selected' if v == chosen else ''}>{html.escape(v)}</option>" for v in values)


def render(ix, q, color, shape, size):
    out = ""
    if q:
        try:
            mm = float(size) if size else None
        except ValueError:
            mm = None
        res = ix.search(q, color or None, shape or None, size=mm)
        if not res["confident"]:
            out += "<p class=n><b>No confident match.</b>" + (" Closest, for reference:" if res["candidates"] else "") + "</p>"
        for g in res["candidates"]:
            b = g["best"]
            mmtxt = f"{b['size_mm']:g} mm" if b["size_mm"] else "size not listed"
            dea = f" · DEA {html.escape(b['dea'])}" if b["dea"] else ""
            link = f"https://dailymed.nlm.nih.gov/dailymed/lookup.cfm?setid={html.escape(b['set_id'])}" if b["set_id"] else ""
            out += (f"<div class=c><b>{html.escape(g['group'].title())}</b> <span class=s>match {g['score']:.2f}</span><br>"
                    f"<span class=s>imprint {html.escape(b['imprint'])} · {html.escape(b['colors'] or '?')} · "
                    f"{html.escape(b['shape'] or '?')} · {mmtxt} · {b['label_type'].upper()}{dea}<br>"
                    f"{len(g['labelers'])} labeler(s), e.g. {html.escape(b['labeler'])}"
                    + (f" · <a href=\"{link}\">label</a>" if link else "") + "</span></div>")
    return PAGE % {"q": html.escape(q, quote=True), "colors": options(COLORS, color), "shapes": options(SHAPES, shape),
                   "size": html.escape(size, quote=True), "results": out, "source": html.escape(ix.meta.get("source", ""))}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("db"); ap.add_argument("--port", type=int, default=8770); ap.add_argument("--host", default="127.0.0.1")
    a = ap.parse_args()
    ix = Index(a.db)

    class H(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            u = urlparse(self.path)
            if u.path != "/":
                self.send_error(404)
                return
            p = {k: v[0].strip() for k, v in parse_qs(u.query).items()}
            body = render(ix, p.get("q", ""), p.get("color", ""), p.get("shape", ""), p.get("size", "")).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

    print(f"Pill search: http://{a.host}:{a.port}  (Ctrl-C to stop)")
    ThreadingHTTPServer((a.host, a.port), H).serve_forever()


if __name__ == "__main__":
    main()
