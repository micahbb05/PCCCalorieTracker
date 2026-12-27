"""Stops a damaged list before it is published. Usage: check.py <CommonFoods.tsv>"""
import re, sys

text = open(sys.argv[1], encoding="utf-8").read()
assert re.match(r"#v \d{10}\n# Contains information from OpenNutrition", text), "The version or the credit is missing."
ids, lines = set(), text.rstrip("\n").split("\n")
for line in lines:
    if line[0] in "#!@": continue
    p = line.split("\t")
    # The 18th says a reviewer compared it with a source.
    assert len(p) == 17 or p[17:] == ["verified"], ("columns", line)
    assert p[0] not in ids, ("listed twice", p[0]); ids.add(p[0])
    assert p[4] in "epru" and p[9] in ("g", "ml") and float(p[6]) > 0 and float(p[8]) > 0, line
    # Fat has 9 calories a gram, so nothing has more.
    assert 0 <= float(p[10]) and (p[4] == "r" or float(p[10]) <= float(p[8]) * 9.3), ("calories", line)
    units = dict(u.rsplit("=", 1) for u in p[15].split("|") if u)
    assert all(float(v) > 0 for v in units.values()) and (not p[14] or p[14] in units or p[16] == "bad weight"), ("units", line)
assert len(ids) >= 10_000, "Foods are missing."
for line in lines:
    if line[0] == "@": assert all(i in ids for i in line.split("\t")[1].split(" ")), ("unknown food in", line)
print(len(ids), "foods checked")
