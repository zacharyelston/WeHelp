#!/usr/bin/env python3
"""Search the pill index by imprint, colour and shape. Returns a ranked shortlist
grouped by ingredient and strength, or says there is no confident match.

Usage: pillsearch.py pills.sqlite "L484" [--color white] [--shape oval] [--size 16] [--kind otc]

Matching is trigram similarity on the normalised imprint, the same idea as
Postgres pg_trgm, so partial and misread imprints still rank.
"""
import argparse, collections, re, sqlite3

CONFIDENT = 0.55          # below this, the top result is not offered as a match
# Characters that text recognition and people confuse on small imprints.
FOLD = str.maketrans({"O": "0", "Q": "0", "D": "0", "I": "1", "L": "1", "Z": "2", "S": "5", "B": "8", "G": "6"})
# Shapes people do not reliably tell apart on a caplet.
NEAR_SHAPES = [{"oval", "capsule", "rectangle", "bullet"}, {"round", "double circle"},
               {"diamond", "square"}, {"triangle", "tear"}]


def norm(s):
    return re.sub(r"[^A-Z0-9]", "", s.upper())


def trigrams(s):
    s = "  " + s + " "
    return {s[i:i + 3] for i in range(len(s) - 2)}


def tsim(ta, tb):
    """Similarity of two trigram sets: shared / total, as pg_trgm does."""
    if not ta or not tb:
        return 0.0
    inter = len(ta & tb)
    return inter / (len(ta) + len(tb) - inter)


def edit_sim(a, b):
    """1 - (edit distance / longer length). Catches a dropped or extra character
    on short imprints, where trigram similarity falls off too fast."""
    if abs(len(a) - len(b)) > 2:
        return 0.0
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return 1.0 - prev[-1] / max(len(a), len(b))


class Index:
    def __init__(self, path):
        db = sqlite3.connect(path)
        db.row_factory = sqlite3.Row
        self.rows = [dict(r) for r in db.execute("select * from products where imprint_parts != ''")]
        self.meta = dict(db.execute("select k, v from meta").fetchall())
        self.by_tri = collections.defaultdict(set)
        for i, r in enumerate(self.rows):
            r["parts"] = r["imprint_parts"].split(";")
            r["joined"] = "".join(r["parts"])
            r["colorset"] = set(r["colors"].split(",")) if r["colors"] else set()
            # Trigram sets are computed once here; searching only intersects them.
            r["t_joined"] = trigrams(r["joined"])
            r["t_fold"] = trigrams(r["joined"].translate(FOLD))
            multi = len(r["parts"]) > 1
            r["t_rev"] = trigrams("".join(reversed(r["parts"]))) if multi else None
            r["t_parts"] = [trigrams(p) for p in r["parts"]] if multi else []
            for ts in (r["t_joined"], r["t_fold"], *r["t_parts"]):
                for t in ts:
                    self.by_tri[t].add(i)

    def imprint_score(self, q, tq, tqf, r):
        """1.0 for the whole imprint; a little less for a misread; less again for one side only."""
        best = max(tsim(tq, r["t_joined"]), 0.9 * edit_sim(q, r["joined"]))
        if r["t_rev"] is not None:
            best = max(best, tsim(tq, r["t_rev"]))                             # sides entered in the other order
            best = max(best, 0.8 * max(tsim(tq, p) for p in r["t_parts"]))     # only one side entered
        return max(best, 0.95 * tsim(tqf, r["t_fold"]))

    def search(self, imprint, color=None, shape=None, kind=None, limit=5, size=None):
        q = norm(imprint)
        tq, tqf = trigrams(q), trigrams(q.translate(FOLD))
        # Candidates must share at least two trigrams with the query (one for very
        # short imprints); a single shared trigram cannot reach the score floor.
        hits = collections.Counter()
        for t in tq | tqf:
            hits.update(self.by_tri.get(t, ()))
        need = 2 if len(q) >= 3 else 1
        groups = {}
        for i, c in hits.items():
            if c < need:
                continue
            r = self.rows[i]
            if kind and r["label_type"] != kind:
                continue
            s = self.imprint_score(q, tq, tqf, r)
            if s < 0.2:
                continue
            if color:
                s *= 1.0 if color in r["colorset"] else 0.7
            if shape:
                if shape == r["shape"]:
                    pass
                elif any(shape in g and r["shape"] in g for g in NEAR_SHAPES):
                    s *= 0.9
                else:
                    s *= 0.7
            if size and r["size_mm"]:
                d = abs(size - r["size_mm"])
                s *= 1.0 if d <= 1.5 else 0.85 if d <= 3 else 0.6
            g = groups.setdefault(r["grp"], {"group": r["grp"], "score": 0.0, "products": 0, "labelers": set(), "best": r})
            g["products"] += 1
            g["labelers"].add(r["labeler"])
            if s > g["score"]:
                g["score"], g["best"] = s, r
        ranked = sorted(groups.values(), key=lambda g: (-g["score"], -g["products"], g["group"]))[:limit]
        return {"query": q, "confident": bool(ranked) and ranked[0]["score"] >= CONFIDENT,
                "candidates": ranked, "source": self.meta.get("source", "")}


def show(res):
    if not res["confident"]:
        print("No confident match." + (" Closest:" if res["candidates"] else ""))
    for g in res["candidates"]:
        b = g["best"]
        size = f"{b['size_mm']:g} mm" if b["size_mm"] else "size ?"
        print(f"  {g['score']:.2f}  {g['group']}")
        print(f"        imprint {b['imprint']} | {b['colors'] or '?'} | {b['shape'] or '?'} | {size}"
              f" | {b['label_type'].upper()}{' | DEA ' + b['dea'] if b['dea'] else ''}"
              f" | {len(g['labelers'])} labeler(s), e.g. {b['labeler']}")
    print("Appearance does not confirm contents. Poison Control: 1-800-222-1222.")
    print(f"Source: National Library of Medicine ({res['source']}).")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("db"); ap.add_argument("imprint")
    ap.add_argument("--color"); ap.add_argument("--shape")
    ap.add_argument("--size", type=float, help="longest dimension in mm")
    ap.add_argument("--kind", choices=["otc", "rx"])
    a = ap.parse_args()
    show(Index(a.db).search(a.imprint, a.color, a.shape, a.kind, size=a.size))
