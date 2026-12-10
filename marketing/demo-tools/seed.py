"""Seeds a Folio storage root with the public-domain demo library: books, reading progress, highlights,
study material for Alice chapter 1, due review cards, a few saved words and a short Claude chat.
Launch the app with `-storageRoot <root>` to use it. Usage: python3 seed.py <epub dir> <storage root> [--skip <highlight-key>]"""
import hashlib, html, json, re, sys, zipfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

epubs, root = Path(sys.argv[1]), Path(sys.argv[2])
skip = sys.argv[sys.argv.index("--skip") + 1] if "--skip" in sys.argv else None
NOW = datetime(2026, 12, 6, 9, 0, tzinfo=timezone.utc)
iso = lambda d: d.strftime("%Y-%m-%dT%H:%M:%SZ")
ago = lambda **kw: iso(NOW - timedelta(**kw))

for d in ("Files", "Books", "Learn", "Covers"):
    (root / d).mkdir(parents=True, exist_ok=True)

def book_id(path: Path) -> str:
    data = path.read_bytes()
    return hashlib.sha256(str(len(data)).encode() + data[: 4 * 1024 * 1024]).digest()[:12].hex()

def body_text(epub: Path, href: str) -> str:
    """The chapter's body text as the reader's offsetOf() counts it: every text node under <body>."""
    x = zipfile.ZipFile(epub).read(href).decode()
    body = re.search(r"<body>(.*)</body>", x, re.S).group(1)
    return html.unescape(re.sub(r"<[^>]+>", "", body))

def write(path: Path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True))

BOOKS = {
    "alice": dict(file="alice.epub", title="Alice’s Adventures in Wonderland", author="Lewis Carroll", progress=0.24, opened=ago(minutes=20)),
    "walden": dict(file="walden.epub", title="Walden", author="Henry David Thoreau", progress=0.61, opened=ago(days=1)),
    "meditations": dict(file="meditations.epub", title="Meditations", author="Marcus Aurelius", progress=0.08, opened=ago(days=3)),
    "artofwar": dict(file="artofwar.epub", title="The Art of War", author="Sun Tzu", progress=1.0, opened=ago(days=9)),
    "origin": dict(file="origin.epub", title="On the Origin of Species", author="Charles Darwin", progress=0.0, opened=ago(days=14)),
}

ids = {}
for key, b in BOOKS.items():
    src = epubs / b["file"]
    bid = book_id(src)
    ids[key] = bid
    (root / "Files" / f"{bid}.epub").write_bytes(src.read_bytes())

# ─── Alice, chapter 1 ──────────────────────────────────────────────────────

ALICE = epubs / "alice.epub"
HREF = "OEBPS/ch1.xhtml"
CH1 = "Down the Rabbit-Hole"
text = body_text(ALICE, HREF)

HIGHLIGHTS = [
    ("use", "yellow", "“and what is the use of a book,” thought Alice “without pictures or conversations?”", 30),
    ("rabbit", "yellow", "White Rabbit with pink eyes", 29.5),
    ("curiosity", "green", "burning with curiosity, she ran across the field after it", 29),
    ("never", "yellow", "never once considering how in the world she was to get out again", 28),
    ("advice", "blue", "She generally gave herself very good advice, (though she very seldom followed it)", 27),
]

def highlight(key, color, quote, mins):
    start = text.index(quote)
    return {"id": f"demo-hl-{key}", "text": quote, "color": color, "createdAt": ago(minutes=mins),
            "chapterHref": HREF, "chapterTitle": CH1, "start": start, "end": start + len(quote)}

def record(key, highlights=(), position=None):
    b = BOOKS[key]
    r = {"bookID": ids[key], "title": b["title"], "author": b["author"], "kind": "epub",
         "highlights": list(highlights), "progress": b["progress"], "updatedAt": b["opened"], "lastReadAt": b["opened"]}
    if position: r["position"] = position
    return r

alice_hl = [highlight(*h) for h in HIGHLIGHTS if h[0] != skip]
write(root / "Books" / f"{ids['alice']}.json", record("alice", alice_hl, {"chapter": 0, "fraction": 0}))
for key in ("walden", "meditations", "artofwar", "origin"):
    write(root / "Books" / f"{ids[key]}.json", record(key, position={"chapter": 0, "fraction": BOOKS[key]["progress"] if key != "artofwar" else 0}))

def check(quote):
    assert quote in text, quote
    return quote

NODES = [
    ("n1", "Alice", "person", "A bored, imaginative girl whose curiosity carries the whole chapter.", "Alice was beginning to get very tired"),
    ("n2", "Boredom", "concept", "Alice is sleepy and has nothing to do; her sister's book has no pictures or conversations.", "tired of sitting by her sister on the bank"),
    ("n3", "White Rabbit", "person", "A rabbit with pink eyes, a waistcoat and a watch, worried about being late.", "a White Rabbit with pink eyes ran close by her"),
    ("n4", "Curiosity", "concept", "What makes Alice act: she follows the Rabbit without a thought for the way back.", "burning with curiosity, she ran across the field after it"),
    ("n5", "The rabbit-hole", "example", "The way into Wonderland: a tunnel that suddenly drops into a deep well.", "pop down a large rabbit-hole under the hedge"),
    ("n6", "The slow fall", "example", "The fall is so long that Alice has time to look around, talk and nearly fall asleep.", "or she fell very slowly"),
    ("n7", "Dinah", "person", "Alice's cat, whom she misses and talks about as she falls.", "Dinah’ll miss me very much to-night"),
    ("n8", "Half-learnt lessons", "concept", "Alice recites school facts she only half understands, like latitude and the Antipathies.", "I wonder what Latitude or Longitude I’ve got to"),
    ("n9", "Golden key", "example", "A tiny key on a glass table that opens a door only fifteen inches high.", "there was nothing on it except a tiny golden key"),
    ("n10", "DRINK ME", "example", "A bottle Alice drinks from only after checking it isn't marked poison.", "with the words “DRINK ME,” beautifully printed"),
    ("n11", "Changing size", "concept", "Drinking shrinks Alice to ten inches; the cake is meant to make her grow.", "she was now only ten inches high"),
    ("n12", "Nothing is impossible", "claim", "After so many odd events, Alice stops expecting the world to make ordinary sense.", "very few things indeed were really impossible"),
]
EDGES = [("n1", "n2", "starts out in"), ("n3", "n4", "sparks"), ("n1", "n4", "is driven by"), ("n4", "n5", "leads into"),
         ("n5", "n6", "becomes"), ("n6", "n7", "gives time to miss"), ("n6", "n8", "prompts"), ("n9", "n11", "needs"),
         ("n10", "n11", "causes"), ("n11", "n12", "convinces her that"), ("n12", "n1", "changes")]
concept_map = {"title": CH1, "createdAt": ago(minutes=26),
               "nodes": [{"id": i, "label": l, "kind": k, "summary": s, "quote": check(q)} for i, l, k, s, q in NODES],
               "edges": [{"from": a, "to": b, "label": l} for a, b, l in EDGES]}

primer = {
    "createdAt": ago(minutes=32),
    "overview": "The opening chapter takes Alice from a dull afternoon on a riverbank into Wonderland. It sets up the book's two engines: her curiosity, and a world whose rules keep changing under her.",
    "questions": ["What makes Alice follow the White Rabbit, when a talking rabbit doesn't surprise her?",
                  "How does Alice use what she learnt at school while she falls, and how well does it serve her?",
                  "Why does the chapter keep making Alice the wrong size for where she wants to go?"],
    "prerequisites": [],
    "terms": [{"term": "Antipathies", "meaning": "Alice's slip for the Antipodes, the far side of the Earth."},
              {"term": "Latitude and Longitude", "meaning": "The two coordinates that fix a place on the globe; Alice only likes the sound of them."},
              {"term": "Waistcoat", "meaning": "A sleeveless garment worn under a jacket, the Rabbit's surprising piece of clothing."}],
}

def card(n, front, back, quote, due, reps, interval, reviewed=None):
    c = {"id": f"demo-card-{n}", "front": front, "back": back, "quote": check(quote), "sectionKey": "c0", "sectionTitle": CH1,
         "createdAt": ago(days=4), "due": due, "interval": interval, "ease": 2.5, "reps": reps, "lapses": 0}
    if reviewed: c["lastReviewed"] = reviewed
    return c

cards = [
    card(1, "Why does Alice run after the White Rabbit?",
         "Not because it talks, which seemed quite natural at the time, but because it takes a watch out of its waistcoat-pocket. Burning with curiosity, she follows it.",
         "burning with curiosity, she ran across the field after it", ago(hours=5), 1, 1, ago(days=1, hours=5)),
    card(2, "What does Alice find on the glass table, and why can't she use it at first?",
         "A tiny golden key. It opens a little door only fifteen inches high, far too small for her to go through.",
         "there was nothing on it except a tiny golden key", ago(hours=3), 1, 1, ago(days=1, hours=3)),
    card(3, "What does Alice check before drinking from the bottle?",
         "Whether it is marked ‘poison’: she has read stories of children who came to harm because they forgot simple rules.",
         "see whether it’s marked ‘poison’ or not", ago(hours=2), 2, 3, ago(days=3, hours=2)),
    card(4, "What does Alice mean by “the Antipathies”?",
         "The Antipodes, the people on the far side of the Earth who she imagines walk with their heads downward.",
         "The Antipathies, I think", ago(hours=1), 0, 0),
    card(5, "How does the narrator describe Alice's habit of advising herself?",
         "She generally gave herself very good advice, though she very seldom followed it, and sometimes scolded herself to the point of tears.",
         "She generally gave herself very good advice", ago(minutes=30), 0, 0),
    card(6, "How does the chapter prepare the reader for the nonsense to come?",
         "So many out-of-the-way things have happened that Alice has begun to think very few things are really impossible.",
         "very few things indeed were really impossible", iso(NOW + timedelta(days=2)), 2, 3, ago(days=1)),
]

chat = {"mode": "companion", "contextKey": "c0", "messages": [
    {"role": "note", "text": CH1},
    {"role": "user", "text": "Why does Alice follow the Rabbit at all?"},
    {"role": "assistant", "text": "Not because a talking rabbit is strange: the chapter says it seemed “quite natural” at the time. What sets her off is the watch. When the Rabbit takes “a watch out of its waistcoat-pocket”, she realises she has never seen a rabbit with either, and, “burning with curiosity”, she runs after it.\n\nThat curiosity drives the whole chapter. She jumps in “never once considering how in the world she was to get out again”, and Wonderland keeps rewarding the impulse."},
]}

write(root / "Learn" / f"{ids['alice']}.json", {"bookID": ids["alice"], "title": BOOKS["alice"]["title"], "author": BOOKS["alice"]["author"],
                                               "maps": {"c0": concept_map}, "primers": {"c0": primer}, "cards": cards, "chat": chat,
                                               "updatedAt": ago(minutes=20)})

# ─── Words ──────────────────────────────────────────────────────────────────

def word(n, w, pos, definition, example, context, key, chapter, mins):
    return {"id": f"demo-word-{n}", "word": w, "partOfSpeech": pos, "definition": definition, "example": example,
            "context": context, "bookID": ids[key], "source": f"{BOOKS[key]['title']} · {chapter}", "language": "en-US",
            "addedAt": ago(minutes=mins)}

meditations1 = body_text(epubs / "meditations.epub", "OEBPS/ch1.xhtml")
walden1 = body_text(epubs / "walden.epub", "OEBPS/ch1.xhtml")
def sentence(t, w):
    i = t.index(w)
    s = max(t.rfind(". ", 0, i), t.rfind("\n", 0, i)) + 1
    e = t.index(".", i) + 1
    return t[s:e].strip()

words = [
    word(1, "waistcoat", "noun", "A sleeveless garment worn over a shirt and under a jacket; a vest.", "He tucked the ticket into his waistcoat.",
         sentence(text, "waistcoat-pocket"), "alice", CH1, 15),
    word(2, "marmalade", "noun", "A preserve made from citrus fruit, especially bitter oranges, with the peel cut into it.", "She spread marmalade on her toast.",
         sentence(text, "MARMALADE"), "alice", CH1, 12),
    word(3, "shamefastness", "noun", "An old word for modesty: a becoming shyness or restraint.", "His shamefastness kept him from boasting.",
         sentence(meditations1, "shamefastness"), "meditations", "The First Book", 60 * 24 * 3),
    word(4, "husbandry", "noun", "The care and cultivation of crops and animals; farming.", "The village lived by husbandry.",
         sentence(walden1, "husbandry"), "walden", "Economy", 60 * 24),
]
write(root / "Learn" / "_words.json", {"words": words})
print(json.dumps(ids, indent=1))
print("highlights:", [h["id"] for h in alice_hl])
