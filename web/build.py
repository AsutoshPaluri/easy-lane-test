"""Inline core.js into index.src.html to make the single-file index.html.

Writes web/index.html and a copy at the repo root, which is what GitHub Pages serves.
"""
from pathlib import Path
here = Path(__file__).resolve().parent
src = (here / "index.src.html").read_text()
core = (here / "core.js").read_text()
assert src.count("/*CORE*/") == 1
page = src.replace("/*CORE*/", core)
for out in (here / "index.html", here.parent / "index.html"):
    out.write_text(page)
    print("wrote", out)
