#!/usr/bin/env python3
"""Export the on-device index: one row per distinct appearance, as a tab-separated file.

Usage: export_index.py pills.sqlite pills.tsv

The Swift proof of concept loads this file into memory. Rows that differ only
by labeler are collapsed; `products` keeps how many there were.
"""
import sqlite3, sys

COLUMNS = ["group", "kind", "dea", "imprint", "parts", "colors", "shape", "size_mm",
           "score", "products", "labelers", "set_id", "labeler"]


def main(src, dst):
    db = sqlite3.connect(src)
    source = db.execute("select v from meta where k = 'source'").fetchone()[0]
    rows = db.execute("""
        select grp, label_type, max(dea), min(imprint), imprint_parts, colors, shape, size_mm,
               max(score), count(*), count(distinct labeler), min(set_id), min(labeler)
        from products where imprint_parts != ''
        group by grp, label_type, imprint_parts, colors, shape, size_mm
        order by grp, imprint_parts, colors, shape, size_mm, label_type""").fetchall()
    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"#source={source}\n")
        f.write("\t".join(COLUMNS) + "\n")
        for r in rows:
            f.write("\t".join("" if v is None else str(v).replace("\t", " ").replace("\n", " ") for v in r) + "\n")
    print(f"{len(rows)} appearance rows -> {dst}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
