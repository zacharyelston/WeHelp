"""First-look probe of pill appearance data in public sources. Reads zips in memory; extracts nothing."""
import collections, csv, io, re, sys, zipfile
D = sys.argv[1]
C = collections.Counter

print("== 1. RxNorm prescribable subset: RXNSAT attributes")
z = zipfile.ZipFile(f"{D}/rxnorm.zip")
atn_sab = C()
aui_attrs = collections.defaultdict(set)
imprints = set()
want = {"IMPRINT_CODE", "COLOR", "COLORTEXT", "SHAPE", "SHAPETEXT", "SIZE", "SCORE", "NDC", "DCSA", "SPL_SET_ID"}
with z.open("rrf/RXNSAT.RRF") as f:
    for line in io.TextIOWrapper(f, encoding="utf-8"):
        p = line.rstrip("\n").split("|")
        rxaui, atn, sab, atv = p[3], p[8], p[9], p[10]
        atn_sab[(sab, atn)] += 1
        if sab == "MTHSPL" and atn in want:
            aui_attrs[rxaui].add(atn)
            if atn == "IMPRINT_CODE":
                imprints.add(atv)
print("  sources:", dict(C(s for (s, _), n in atn_sab.items() for _ in range(n))))
for k in sorted(want):
    print("  MTHSPL %-13s rows %8d   products(atoms) %7d" % (k, atn_sab[("MTHSPL", k)], sum(1 for a in aui_attrs.values() if k in a)))
tot = len(aui_attrs)
solid = [a for a in aui_attrs.values() if a & {"IMPRINT_CODE", "SHAPE", "SIZE"}]
print("  MTHSPL product atoms with any wanted attribute:", tot)
print("  ... with shape or size or imprint (solid-form proxy):", len(solid))
for k in ["IMPRINT_CODE", "COLOR", "SHAPE", "SIZE", "SCORE", "NDC", "DCSA"]:
    n = sum(1 for a in solid if k in a)
    print("      of those with %-13s %6d  %5.1f%%" % (k, n, 100.0 * n / max(len(solid), 1)))
print("  distinct imprint strings:", len(imprints), "| examples:", sorted(imprints)[1000:1006])
print("  other MTHSPL attribute names:", sorted({a for (s, a) in atn_sab if s == "MTHSPL"} - want)[:30])

print("\n== 2. FDA NSDE file")
z = zipfile.ZipFile(f"{D}/nsde.zip")
with z.open(z.namelist()[0]) as f:
    r = csv.reader(io.TextIOWrapper(f, encoding="utf-8", errors="replace"))
    head = next(r)
    n = 0; dea = C(); forms = C()
    ix = {h: i for i, h in enumerate(head)}
    for row in r:
        n += 1
        for h in head:
            if "DEA" in h.upper():
                dea[row[ix[h]]] += 1
            if "DOSAGE" in h.upper():
                forms[row[ix[h]]] += 1
print("  columns:", head)
print("  rows:", n)
print("  DEA values:", dea.most_common(8))
print("  top dosage forms:", forms.most_common(6))

print("\n== 3. DailyMed mapping and metadata files")
z = zipfile.ZipFile(f"{D}/dm_rxmap.zip")
with z.open(z.namelist()[0]) as f:
    t = io.TextIOWrapper(f, encoding="utf-8", errors="replace")
    head = t.readline().strip(); rows = sum(1 for _ in t)
print("  rxnorm_mappings header:", head, "| rows:", rows)
z = zipfile.ZipFile(f"{D}/dm_meta.zip")
with z.open("dm_spl_zip_files_meta_data.txt") as f:
    t = io.TextIOWrapper(f, encoding="utf-8", errors="replace")
    head = t.readline().strip(); first = t.readline().strip(); rows = 1 + sum(1 for _ in t)
print("  zip metadata header:", head, "| rows:", rows)
print("  first row:", first[:200])

print("\n== 4. DailyMed daily update (2026-12-07): appearance fields in label XML")
outer = zipfile.ZipFile(f"{D}/daily.zip")
SOLID = re.compile(r"TABLET|CAPSULE", re.I)
tot = C(); lab = C(); xml_bytes = 0; img_bytes = 0; all_bytes = 0
char_re = re.compile(r'<characteristic[^>]*>\s*<code[^>]*code="(SPL[A-Z]+)"', re.S)
form_re = re.compile(r'<formCode[^>]*displayName="([^"]*)"')
for name in outer.namelist():
    if not name.endswith(".zip"):
        continue
    kind = name.split("/")[0]
    tot[kind] += 1
    inner = zipfile.ZipFile(io.BytesIO(outer.read(name)))
    xml = None; jpgs = 0
    for i in inner.infolist():
        all_bytes += i.file_size
        if i.filename.lower().endswith(".xml"):
            xml = inner.read(i).decode("utf-8", "replace"); xml_bytes += i.file_size
        elif i.filename.lower().endswith((".jpg", ".jpeg", ".png")):
            jpgs += 1; img_bytes += i.file_size
    if xml is None or kind not in ("prescription", "otc"):
        continue
    forms = form_re.findall(xml)
    if not any(SOLID.search(x) for x in forms):
        continue
    lab["solid oral labels"] += 1
    chars = C(char_re.findall(xml))
    for k in ["SPLIMPRINT", "SPLCOLOR", "SPLSHAPE", "SPLSIZE", "SPLSCORE", "SPLIMAGE"]:
        if chars[k]:
            lab[k] += 1
    if chars["SPLIMPRINT"] > 1:
        lab["more than one imprint entry"] += 1
    if jpgs:
        lab["has image files (any kind)"] += 1
print("  labels by folder:", dict(tot))
print("  uncompressed: total %.0f MB, XML %.0f MB (%.0f%%), images %.0f MB" % (
    all_bytes / 1e6, xml_bytes / 1e6, 100.0 * xml_bytes / max(all_bytes, 1), img_bytes / 1e6))
n = lab["solid oral labels"]
print("  human Rx+OTC labels with a tablet or capsule form:", n)
for k, v in lab.items():
    if k != "solid oral labels":
        print("      %-30s %4d  %5.1f%%" % (k, v, 100.0 * v / max(n, 1)))
