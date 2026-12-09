"""Tabulate the NLM C3PI pill image metadata and its overlap with the current RxNorm index."""
import collections, glob, re, sqlite3, sys
import xml.etree.ElementTree as ET
xml_dir, db_path = sys.argv[1], sys.argv[2]
C = collections.Counter
kind = C(); size_by = C(); imptype = C(); ndc9 = collections.defaultdict(C); years = C(); fmt = C(); rating = C()
n = 0
for path in sorted(glob.glob(xml_dir + "/*.xml")):
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as e:
        print("parse error", path, e); continue
    for im in root.iter("Image"):
        n += 1
        k = im.findtext("Class") or im.findtext("Layout") or "unlabelled"
        kind[k] += 1
        f = im.find("File")
        size_by[k] += int(f.findtext("Size") or 0)
        fmt[(k, f.findtext("Type"))] += 1
        imptype[(k, im.findtext("ImprintType"))] += 1
        ndc9[im.findtext("NDC9")][k] += 1
        m = re.search(r"(\d{4})$", im.findtext("AcquisitionDate") or "")
        years[m.group(1) if m else "?"] += 1
        if k == "C3PI_Test":
            rating[im.findtext("RatingImprint")] += 1
print("images:", n, "| distinct NDC9:", len(ndc9))
for k, v in kind.most_common():
    print("  %-28s %7d images %8.1f GB  formats %s" % (k, v, size_by[k] / 1e9, dict((t, c) for (kk, t), c in fmt.items() if kk == k)))
print("years:", sorted(years.items()))
print("consumer-grade imprint legibility rating:", rating.most_common())
print("imprint type (consumer grade):", [(t, c) for (k, t), c in imptype.most_common() if k == "C3PI_Test"])
per = [sum(v.values()) for v in ndc9.values()]
cons = [v["C3PI_Test"] for v in ndc9.values() if v["C3PI_Test"]]
print("products with consumer-grade images: %d, median %d images each" % (len(cons), sorted(cons)[len(cons) // 2] if cons else 0))

db = sqlite3.connect(db_path)
rows = db.execute("select ndc, grp, label_type, imprint_parts, colors, shape from products where imprint_parts != ''").fetchall()
def to9(code):
    p = code.split("-")
    return p[0].zfill(5) + p[1].zfill(4) if len(p) >= 2 else None
have = set(ndc9)
hit_prod = sum(1 for r in rows if to9(r[0]) in have)
groups = collections.defaultdict(bool); apps = collections.defaultdict(bool); otc_groups = collections.defaultdict(bool)
for ndc, grp, lt, imp, col, shp in rows:
    h = to9(ndc) in have
    groups[grp] |= h; apps[(grp, imp, col, shp)] |= h
    if lt == "otc": otc_groups[grp] |= h
print("\noverlap with the current RxNorm index (by NDC labeler-product):")
print("  products:                %6d of %6d  %5.1f%%" % (hit_prod, len(rows), 100.0 * hit_prod / len(rows)))
for name, d in (("distinct appearances", apps), ("ingredient-strength groups", groups), ("OTC groups", otc_groups)):
    print("  %-24s %6d of %6d  %5.1f%%" % (name + ":", sum(d.values()), len(d), 100.0 * sum(d.values()) / len(d)))
print("  C3PI NDC9s still in the index: %d of %d  %.1f%%" % (len(have & {to9(r[0]) for r in rows}), len(have), 100.0 * len(have & {to9(r[0]) for r in rows}) / len(have)))
