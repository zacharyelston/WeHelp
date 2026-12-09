#!/usr/bin/env python3
"""Evaluate the pill search proof of concept.

Usage: evaluate.py pills.sqlite [--sample 2000] [--seed 1]

1. Ambiguity: how often one appearance maps to more than one ingredient and strength.
2. Robustness: take real products from the index, damage the imprint the way a
   person or text recognition would, search, and check where the right answer ranks.
3. Household list: well-known over-the-counter imprints.

This tests the search against the index. It does not test photos or real pills.
"""
import argparse, collections, os, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pillsearch import Index

# Imprints and expected ingredients for common US over-the-counter products.
# Not taken from physical pills. 21 of the 25 came from general knowledge; the
# four marked "from the index" replaced guesses that were wrong (those brands
# do not print their name on the tablet), so those four are not independent.
HOUSEHOLD = [
    ("TYLENOL 500", None, None, "ACETAMINOPHEN 500 MG"),
    ("L484", "white", "oval", "ACETAMINOPHEN 500 MG"),
    ("44 104", "white", "round", "ACETAMINOPHEN 325 MG"),
    ("Advil", "brown", "round", "IBUPROFEN 200 MG"),
    ("I-2", "brown", "round", "IBUPROFEN 200 MG"),
    ("44 291", "brown", "round", "IBUPROFEN 200 MG"),
    ("ALEVE", "blue", None, "NAPROXEN SODIUM 220 MG"),
    ("L368", "blue", "oval", "NAPROXEN SODIUM 220 MG"),
    ("BAYER", "white", "round", "ASPIRIN 325 MG"),
    ("44 157", "white", "round", "ASPIRIN 325 MG"),
    ("L612", "white", "oval", "LORATADINE 10 MG"),
    ("CLARITIN 10", "white", None, "LORATADINE 10 MG"),
    ("ZYRTEC", "white", None, "CETIRIZINE HYDROCHLORIDE 10 MG"),
    ("44 329", "pink", None, "DIPHENHYDRAMINE HYDROCHLORIDE 25 MG"),
    ("L194", None, None, "FAMOTIDINE 20 MG"),
    ("E", "white", "round", "ACETAMINOPHEN 250 MG / ASPIRIN 250 MG / CAFFEINE 65 MG"),
    ("44 159", "white", None, "ACETAMINOPHEN 250 MG / ASPIRIN 250 MG / CAFFEINE 65 MG"),
    ("TUMS", None, "round", "CALCIUM CARBONATE"),
    ("PEPCID AC", None, None, "FAMOTIDINE 10 MG"),
    ("44 375", "green", "oval", "LOPERAMIDE HYDROCHLORIDE 2 MG"),                  # from the index
    ("L 2", "green", None, "LOPERAMIDE HYDROCHLORIDE 2 MG"),
    ("5", "orange", "round", "BISACODYL 5 MG"),                                   # from the index
    ("44 235", "blue", "oval", "ACETAMINOPHEN 500 MG / DIPHENHYDRAMINE"),         # from the index
    ("SU", "red", "round", "PSEUDOEPHEDRINE HYDROCHLORIDE 30 MG"),                # from the index
    ("MUCINEX 600", None, None, "GUAIFENESIN 600 MG"),
]
CONFUSE = {"0": "O", "O": "0", "1": "I", "I": "1", "L": "1", "5": "S", "S": "5", "8": "B", "B": "8", "2": "Z", "Z": "2"}


def rank_of(res, grp):
    for i, g in enumerate(res["candidates"]):
        if g["group"] == grp:
            return i + 1
    return None


def ambiguity(ix, rows, label):
    by_imp, by_all, by_size = (collections.defaultdict(set) for _ in range(3))
    for r in rows:
        by_imp[r["joined"]].add(r["grp"])
        by_all[(r["joined"], r["colors"], r["shape"])].add(r["grp"])
        by_size[(r["joined"], r["colors"], r["shape"], round(r["size_mm"] or 0))].add(r["grp"])
    print(f"\n{label}: {len(rows)} products with an imprint, {len({r['grp'] for r in rows})} ingredient-and-strength groups")
    for name, d in (("imprint alone", by_imp), ("imprint + colour + shape", by_all),
                    ("imprint + colour + shape + size", by_size)):
        one = sum(1 for v in d.values() if len(v) == 1)
        print(f"  {name:34s} {len(d):6d} distinct, {100.0 * one / len(d):5.1f}% point to exactly one group")


def robustness(ix, rows, n, rng):
    sample = rng.sample(rows, min(n, len(rows)))

    def damage(kind, r):
        j = r["joined"]
        if kind == "exact":
            return j
        if kind == "one character missing":
            if len(j) < 3:
                return None
            i = rng.randrange(len(j))
            return j[:i] + j[i + 1:]
        if kind == "one character misread":
            idx = [i for i, c in enumerate(j) if c in CONFUSE]
            if not idx:
                return None
            i = rng.choice(idx)
            return j[:i] + CONFUSE[j[i]] + j[i + 1:]
        if kind == "one side only":
            if len(r["parts"]) < 2:
                return None
            return max(r["parts"], key=len)

    print(f"\nRobustness on {len(sample)} over-the-counter products (right group in the shortlist):")
    print(f"  {'imprint entered':24s} {'extra fields':22s} {'n':>5s} {'top 1':>7s} {'top 5':>7s} {'declined':>9s}")
    for kind in ("exact", "one character missing", "one character misread", "one side only"):
        for extra in ("none", "colour + shape", "colour + shape + size"):
            n1 = n5 = dec = tot = 0
            for r in sample:
                q = damage(kind, r)
                if not q:
                    continue
                tot += 1
                color = (r["colors"].split(",")[0] or None) if extra != "none" else None
                shape = (r["shape"] or None) if extra != "none" else None
                size = r["size_mm"] if extra.endswith("size") else None
                res = ix.search(q, color, shape, limit=5, size=size)
                if not res["confident"]:
                    dec += 1
                    continue
                k = rank_of(res, r["grp"])
                n1 += k == 1
                n5 += k is not None
            if tot:
                print(f"  {kind:24s} {extra:22s} {tot:5d} {100.0 * n1 / tot:6.1f}% {100.0 * n5 / tot:6.1f}% {100.0 * dec / tot:8.1f}%")


def household(ix):
    print("\nHousehold list (not from physical pills; see the note on HOUSEHOLD):")
    hit1 = hit5 = 0
    for imprint, color, shape, want in HOUSEHOLD:
        res = ix.search(imprint, color, shape, limit=5)
        ranks = [i + 1 for i, g in enumerate(res["candidates"]) if g["group"].startswith(want)]
        k = ranks[0] if ranks and res["confident"] else None
        hit1 += k == 1
        hit5 += k is not None
        top = res["candidates"][0]["group"][:60] if res["candidates"] else "-"
        mark = "top 1" if k == 1 else f"rank {k}" if k else "MISS "
        print(f"  {mark:6s} {imprint:12s} {(color or '-'):6s} {(shape or '-'):6s} want {want[:40]:40s} got {top}")
    print(f"  top 1: {hit1}/{len(HOUSEHOLD)}   top 5: {hit5}/{len(HOUSEHOLD)}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("db"); ap.add_argument("--sample", type=int, default=2000); ap.add_argument("--seed", type=int, default=1)
    a = ap.parse_args()
    ix = Index(a.db)
    print("index:", ix.meta.get("source"), "|", len(ix.rows), "products with an imprint")
    otc = [r for r in ix.rows if r["label_type"] == "otc"]
    ambiguity(ix, otc, "Over-the-counter")
    ambiguity(ix, ix.rows, "All products")
    robustness(ix, otc, a.sample, random.Random(a.seed))
    household(ix)
