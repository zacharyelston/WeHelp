"""How small can the on-device index be? Collapse labelers into one row per distinct appearance."""
import gzip, os, sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
if os.path.exists(dst):
    os.remove(dst)
s = sqlite3.connect(src)
d = sqlite3.connect(dst)
d.executescript("""
create table grp (id integer primary key, name text, kind text, dea text);
create table pill (grp integer, imprint text, colors text, shape text, size_mm real, score integer,
                   labelers integer, set_id text) ;
""")
gid = {}
rows = s.execute("""select grp, label_type, max(dea), imprint_parts, colors, shape, round(size_mm), max(score),
                           count(distinct labeler), min(set_id)
                    from products where imprint_parts != '' group by grp, imprint_parts, colors, shape, round(size_mm)""").fetchall()
for g, kind, dea, imp, col, shp, size, score, nlab, sid in rows:
    if g not in gid:
        gid[g] = len(gid) + 1
        d.execute("insert into grp values (?,?,?,?)", (gid[g], g, kind, dea))
    d.execute("insert into pill values (?,?,?,?,?,?,?,?)", (gid[g], imp, col, shp, size, score, nlab, sid))
d.commit(); d.execute("vacuum"); d.close()
full = os.path.getsize(dst)
# without the label link (set_id is a 36-character UUID per row)
d2 = dst + ".nolink"
if os.path.exists(d2):
    os.remove(d2)
c = sqlite3.connect(d2)
c.execute("attach ? as a", (dst,))
c.executescript("create table grp as select * from a.grp; create table pill as select grp, imprint, colors, shape, size_mm, score, labelers from a.pill;")
c.commit(); c.execute("detach a"); c.execute("vacuum"); c.close()
print("source index: %d rows, %.1f MB" % (s.execute("select count(*) from products").fetchone()[0], os.path.getsize(src) / 1e6))
print("compact: %d appearance rows, %d ingredient groups" % (len(rows), len(gid)))
for label, p in (("with label link", dst), ("without label link", d2)):
    raw = open(p, "rb").read()
    print("  %-20s %.2f MB on disk, %.2f MB gzipped" % (label, len(raw) / 1e6, len(gzip.compress(raw, 9)) / 1e6))
print("sqlite library:", sqlite3.sqlite_version)
