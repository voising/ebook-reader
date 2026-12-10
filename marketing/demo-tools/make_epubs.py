"""Builds small, clean EPUB3 files from Project Gutenberg plain texts (public domain), so the demo
library has no Gutenberg covers or boilerplate. Usage: python3 make_epubs.py <src dir> <out dir>"""
import html, re, sys, uuid, zipfile
from pathlib import Path

src, out = Path(sys.argv[1]), Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)

def lines(name): return (src / name).read_text(encoding="utf-8-sig").splitlines()

def cut(L, start, end):
    """Lines [start, end) as 1-based line numbers."""
    return L[start - 1:end - 1]

def paras(block):
    text = "\n".join(block)
    ps = [re.sub(r"\s+", " ", p).strip() for p in re.split(r"\n\s*\n", text)]
    return [p for p in ps if p]

BOOKS = [
    dict(file="alice.epub", src="pg11.txt", title="Alice’s Adventures in Wonderland", author="Lewis Carroll",
         chapters=[("Down the Rabbit-Hole", 60, 277), ("The Pool of Tears", 279, 482),
                   ("A Caucus-Race and a Long Tale", 484, 692), ("The Rabbit Sends in a Little Bill", 694, 956)]),
    dict(file="walden.epub", src="pg205.txt", title="Walden", author="Henry David Thoreau",
         chapters=[("Economy", 82, 2364), ("Where I Lived, and What I Lived For", 2365, 2880), ("Reading", 2881, 3205)]),
    dict(file="meditations.epub", src="pg2680.txt", title="Meditations", author="Marcus Aurelius",
         chapters=[("The First Book", 580, 911), ("The Second Book", 912, 1110), ("The Third Book", 1111, 1403)]),
    dict(file="origin.epub", src="pg1228.txt", title="On the Origin of Species", author="Charles Darwin",
         chapters=[("Introduction", 314, 480), ("Variation under Domestication", 484, 1589), ("Variation under Nature", 1591, 2064)]),
    dict(file="artofwar.epub", src="pg132.txt", title="The Art of War", author="Sun Tzu",
         chapters=[("Laying Plans", 1615, 1838), ("Waging War", 1839, 2039), ("Attack by Stratagem", 2040, 2340), ("Tactical Dispositions", 2341, 2551)]),
]

def em(s): return re.sub(r"_([^_]+)_", r"<em>\1</em>", s)

CSS = "body{font-family:serif;line-height:1.5} h1{font-weight:600} p{margin:0 0 1em}"

def xhtml(title, body):
    return f"""<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" lang="en">
<head><meta charset="utf-8"/><title>{html.escape(title)}</title><link rel="stylesheet" href="style.css"/></head>
<body>
{body}
</body>
</html>"""

for b in BOOKS:
    L = lines(b["src"])
    chaps = []
    for i, (t, s, e) in enumerate(b["chapters"]):
        ps = paras(cut(L, s, e))
        # Drop a leading repeat of the heading and the Gutenberg-style section titles.
        while ps and (ps[0].upper().startswith("CHAPTER") or ps[0].strip(". ").lower() == t.lower()):
            ps.pop(0)
        body = f"<h1>{html.escape(t)}</h1>\n" + "\n".join(f"<p>{em(html.escape(p))}</p>" for p in ps)
        chaps.append((f"ch{i+1}.xhtml", t, xhtml(t, body)))
    uid = f"urn:uuid:{uuid.uuid5(uuid.NAMESPACE_URL, b['file'])}"
    manifest = "\n".join(f'<item id="c{i+1}" href="{f}" media-type="application/xhtml+xml"/>' for i, (f, _, _) in enumerate(chaps))
    spine = "\n".join(f'<itemref idref="c{i+1}"/>' for i in range(len(chaps)))
    opf = f"""<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="en">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">{uid}</dc:identifier>
<dc:title>{html.escape(b['title'])}</dc:title>
<dc:creator>{html.escape(b['author'])}</dc:creator>
<dc:language>en</dc:language>
<meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
</metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="css" href="style.css" media-type="text/css"/>
{manifest}
</manifest>
<spine>
{spine}
</spine>
</package>"""
    nav = xhtml("Contents", '<nav epub:type="toc"><ol>' + "".join(f'<li><a href="{f}">{html.escape(t)}</a></li>' for f, t, _ in chaps) + "</ol></nav>")
    container = """<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"""
    with zipfile.ZipFile(out / b["file"], "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
        z.writestr("META-INF/container.xml", container, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/content.opf", opf, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/nav.xhtml", nav, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/style.css", CSS, compress_type=zipfile.ZIP_DEFLATED)
        for f, _, x in chaps:
            z.writestr(f"OEBPS/{f}", x, compress_type=zipfile.ZIP_DEFLATED)
    print(b["file"], [len(c[2]) for c in chaps])
