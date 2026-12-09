#!/usr/bin/env python3
"""Download a labelled sample of consumer-grade pill photos from NLM's C3PI set.

Usage: c3pi_sample.py OUT_DIR [--n 240] [--seed 1] [--max-mb 6]

Writes OUT_DIR/images/*.jpg and OUT_DIR/manifest.tsv (file, the true imprint,
whether it is printed or debossed, NLM's own legibility rating, colour, shape,
size). The sample is balanced across imprint type and rating, so results can
be read per cell. Metadata (125 MB of XML) is cached in OUT_DIR/xml.

The photos are for evaluation only. Source: National Library of Medicine,
Computational Photography Project for Pill Identification (C3PI).
"""
import argparse, collections, os, random, urllib.parse, urllib.request
import xml.etree.ElementTree as ET

BASE = "https://data.lhncbc.nlm.nih.gov/public/Pills"
DISCS = 110
RATINGS = ["Clear", "Partial", "Can not Identify"]
TYPES = ["PRINTED", "DEBOSSED"]


def fetch(url, path):
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return
    tmp = path + ".part"
    with urllib.request.urlopen(url, timeout=120) as r, open(tmp, "wb") as f:
        while chunk := r.read(1 << 16):
            f.write(chunk)
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("out"); ap.add_argument("--n", type=int, default=240)
    ap.add_argument("--seed", type=int, default=1); ap.add_argument("--max-mb", type=float, default=6)
    a = ap.parse_args()
    xml_dir, img_dir = os.path.join(a.out, "xml"), os.path.join(a.out, "images")
    os.makedirs(xml_dir, exist_ok=True); os.makedirs(img_dir, exist_ok=True)

    cells = collections.defaultdict(list)
    for d in range(1, DISCS + 1):
        path = os.path.join(xml_dir, f"d{d}.xml")
        fetch(f"{BASE}/ALLXML/PillProjectDisc{d}.xml", path)
        for im in ET.parse(path).getroot().iter("Image"):
            f = im.find("File")
            if (im.findtext("Class") != "C3PI_Test" or f.findtext("Type") != "JPG" or im.findtext("Parts") != "1"
                    or int(f.findtext("Size") or 0) > a.max_mb * 1e6):
                continue
            key = (im.findtext("ImprintType"), im.findtext("RatingImprint"))
            if key[0] in TYPES and key[1] in RATINGS and (im.findtext("Imprint") or "").strip():
                cells[key].append({
                    "disc": d, "name": f.findtext("Name"), "ndc9": im.findtext("NDC9") or "",
                    "imprint": im.findtext("Imprint"), "type": key[0], "rating": key[1],
                    "colors": ",".join(c.text.lower() for c in im.findall("Color")),
                    "shape": (im.findtext("Shape") or "").lower(), "size": im.findtext("Size") or "",
                    "generic": im.findtext("GenericName") or ""})
    rng = random.Random(a.seed)
    per = max(1, a.n // (len(TYPES) * len(RATINGS)))
    picked = []
    for t in TYPES:
        for r in RATINGS:
            pool = sorted(cells[(t, r)], key=lambda x: (x["disc"], x["name"]))
            picked += rng.sample(pool, min(per, len(pool)))
            print(f"  {t:9s} {r:17s} {len(pool):6d} available, {min(per, len(pool))} taken")

    cols = ["file", "imprint", "type", "rating", "colors", "shape", "size", "ndc9", "generic"]
    with open(os.path.join(a.out, "manifest.tsv"), "w", encoding="utf-8", newline="\n") as m:
        m.write("\t".join(cols) + "\n")
        for i, p in enumerate(picked):
            local = f"d{p['disc']:03d}_{i:04d}.jpg"
            url = f"{BASE}/PillProjectDisc{p['disc']}/images/{urllib.parse.quote(p['name'])}"
            try:
                fetch(url, os.path.join(img_dir, local))
            except OSError as e:
                print("  skipped", url, e)
                continue
            m.write("\t".join([local] + [str(p[c]).replace("\t", " ") for c in cols[1:]]) + "\n")
    print(f"{len(picked)} photos -> {a.out}  (manifest.tsv)")


if __name__ == "__main__":
    main()
