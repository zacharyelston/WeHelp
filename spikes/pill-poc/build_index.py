#!/usr/bin/env python3
"""Build a pill appearance index (SQLite) from RxNorm Current Prescribable Content.

Usage: build_index.py RxNorm_full_prescribe_MMDDYYYY.zip pills.sqlite

Reads the zip in place. Keeps products that have an imprint, a shape or a
size (solid forms). Proof of concept: standard library only.
"""
import collections, io, re, sqlite3, sys, zipfile

# FDA SPL colour and shape codes (NCI Thesaurus). Checked against the
# COLORTEXT / SHAPETEXT values in the 2026-12-07 release.
COLORS = {"C48323": "black", "C48324": "gray", "C48325": "white", "C48326": "red",
          "C48327": "purple", "C48328": "pink", "C48329": "green", "C48330": "yellow",
          "C48331": "orange", "C48332": "brown", "C48333": "blue", "C48334": "turquoise"}
SHAPES = {"C48335": "bullet", "C48336": "capsule", "C48337": "clover", "C48338": "diamond",
          "C48339": "double circle", "C48340": "freeform", "C48341": "gear",
          "C48342": "heptagon", "C48343": "hexagon", "C48344": "octagon", "C48345": "oval",
          "C48346": "pentagon", "C48347": "rectangle", "C48348": "round",
          "C48349": "semi-circle", "C48350": "square", "C48351": "tear",
          "C48352": "trapezoid", "C48353": "triangle"}
WANT = {"IMPRINT_CODE", "COLOR", "SHAPE", "SIZE", "SCORE", "LABEL_TYPE", "LABELER",
        "DCSA", "MARKETING_STATUS", "SPL_SET_ID"}


def group_key(name):
    """'ASPIRIN 250 mg / CAFFEINE 65 mg ORAL TABLET [X]' -> 'ASPIRIN 250 MG / CAFFEINE 65 MG'.
    Ingredient order differs between labels, so the parts are sorted."""
    base = re.sub(r"\s*\[.*$", "", name)
    base = re.sub(r"_#\d+$", "", base)
    base = re.split(r"\s+(?:ORAL|SUBLINGUAL|BUCCAL|VAGINAL|RECTAL|TOPICAL)\b", base, maxsplit=1)[0]
    return " / ".join(sorted(p.strip().upper() for p in base.split(" / ")))


def norm_imprint(raw):
    """Upper-case letters and digits only; sides and lines are joined by ';' in the source."""
    parts = [re.sub(r"[^A-Z0-9]", "", p.upper()) for p in raw.split(";")]
    return [p for p in parts if p]


def main(src, dst):
    z = zipfile.ZipFile(src)
    attrs = collections.defaultdict(dict)
    with z.open("rrf/RXNSAT.RRF") as f:
        for line in io.TextIOWrapper(f, encoding="utf-8"):
            p = line.split("|")
            if p[9] == "MTHSPL" and p[8] in WANT:
                attrs[p[3]].setdefault(p[8], p[10])     # first value wins
    names = {}
    with z.open("rrf/RXNCONSO.RRF") as f:
        for line in io.TextIOWrapper(f, encoding="utf-8"):
            p = line.split("|")
            if p[11] == "MTHSPL" and p[12] in ("DP", "MTH_RXN_DP") and p[7] in attrs:
                names[p[7]] = (p[0], p[13], p[14])       # rxcui, product NDC, name

    db = sqlite3.connect(dst)
    db.executescript("""
        drop table if exists products; drop table if exists meta;
        create table products (id integer primary key, rxcui text, ndc text, name text,
            grp text, imprint text, imprint_parts text, colors text, shape text,
            size_mm real, score integer, label_type text, labeler text, dea text,
            status text, set_id text);
        create table meta (k text primary key, v text);""")
    n = 0
    for aui, a in attrs.items():
        if aui not in names or not ({"IMPRINT_CODE", "SHAPE", "SIZE"} & a.keys()):
            continue
        rxcui, ndc, name = names[aui]
        parts = norm_imprint(a.get("IMPRINT_CODE", ""))
        colors = [COLORS.get(c, c) for c in a.get("COLOR", "").split(";") if c]
        m = re.match(r"\s*([\d.]+)\s*mm", a.get("SIZE", ""))
        lt = a.get("LABEL_TYPE", "")
        kind = "otc" if "OTC" in lt else "rx" if "PRESCRIPTION DRUG" in lt and "ANIMAL" not in lt else "other"
        db.execute("insert into products values (null,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            rxcui, ndc, name, group_key(name), a.get("IMPRINT_CODE", ""), ";".join(parts),
            ",".join(dict.fromkeys(colors)), SHAPES.get(a.get("SHAPE", ""), a.get("SHAPE", "")),
            float(m.group(1)) if m else None, int(a["SCORE"]) if a.get("SCORE", "").isdigit() else None,
            kind, a.get("LABELER", ""), a.get("DCSA", ""), a.get("MARKETING_STATUS", ""),
            a.get("SPL_SET_ID", "")))
        n += 1
    db.execute("insert into meta values ('source', ?)", (src.split("/")[-1],))
    db.execute("insert into meta values ('attribution', 'Source: National Library of Medicine (RxNorm, DailyMed)')")
    db.commit()
    print(f"{n} products -> {dst}")
    for row in db.execute("select label_type, count(*), sum(imprint_parts != '') from products group by 1"):
        print("  %-6s %6d products, %6d with an imprint" % row)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
