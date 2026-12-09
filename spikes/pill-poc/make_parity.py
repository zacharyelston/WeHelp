#!/usr/bin/env python3
"""Write reference answers from the Python search, for checking the Swift port.

Usage: make_parity.py pills.sqlite parity.json [--n 400] [--seed 7]

Each case is a query and the Python search's top five groups and scores. The
Swift command `pillsearch parity pills.tsv parity.json` must reproduce them.
"""
import argparse, json, os, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pillsearch import Index

FIXED = [("L484", "white", "oval", 16.0, None), ("TYLENOL 500", None, None, None, None),
         ("I-2", "brown", "round", 10.0, None), ("M 30", "blue", "round", 6.0, None),
         ("m30", None, None, None, "rx"), ("44 329", "pink", None, None, "otc"),
         ("XQZ99", None, None, None, None), ("5", "orange", "round", None, None),
         ("E", "white", "round", None, None), ("", None, None, None, None), ("--", None, None, None, None)]

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("db"); ap.add_argument("out")
    ap.add_argument("--n", type=int, default=400); ap.add_argument("--seed", type=int, default=7)
    a = ap.parse_args()
    ix, rng = Index(a.db), random.Random(a.seed)
    queries = list(FIXED)
    for r in rng.sample(ix.rows, a.n):
        j, mode = r["joined"], rng.randrange(5)
        if mode == 1 and len(j) > 2:                      # drop a character
            i = rng.randrange(len(j)); q = j[:i] + j[i + 1:]
        elif mode == 2 and len(r["parts"]) > 1:           # one side only
            q = rng.choice(r["parts"])
        elif mode == 3:                                   # as printed, with separators
            q = r["imprint"].replace(";", " ")
        elif mode == 4 and len(j) > 1:                    # swap two characters
            i = rng.randrange(len(j) - 1); q = j[:i] + j[i + 1] + j[i] + j[i + 2:]
        else:
            q = j
        color = (r["colors"].split(",")[0] or None) if rng.random() < 0.6 else None
        shape = rng.choice([r["shape"] or None, "oval", "round", None])
        size = r["size_mm"] if rng.random() < 0.4 else None
        kind = rng.choice([None, None, None, "otc", "rx"])
        queries.append((q, color, shape, size, kind))
    cases = []
    for q, color, shape, size, kind in queries:
        res = ix.search(q, color, shape, kind, limit=5, size=size)
        cases.append({"imprint": q, "color": color, "shape": shape, "size": size, "kind": kind,
                      "confident": res["confident"],
                      "top": [{"group": g["group"], "score": g["score"], "products": g["products"]}
                              for g in res["candidates"]]})
    with open(a.out, "w", encoding="utf-8") as f:
        json.dump(cases, f)
    print(f"{len(cases)} cases -> {a.out}")
