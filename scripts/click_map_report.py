#!/usr/bin/env python3
"""Sums up a click map (scripts/click_map.sh): counts, then each defect. Exit 1 on a dead or half-dead element
that qa/click-map-known.txt does not name (one « key » per line, # for the reason)."""
import collections
import glob
import json
import os
import sys

folder = sys.argv[1]
lines = []
for path in sorted(glob.glob(os.path.join(folder, "map-*"))):
    for text in open(path, encoding="utf-8", errors="replace"):
        try:
            lines.append(json.loads(text))
        except ValueError:
            pass
kinds = collections.defaultdict(list)
for one in lines:
    kinds[one["kind"]].append(one)
known_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "qa", "click-map-known.txt")
known = set()
if os.path.exists(known_path):
    known = {text.split(" # ")[0].strip() for text in open(known_path, encoding="utf-8") if text.strip() and not text.startswith("#")}

for one in kinds["calibration"][:4]:
    print("calibration:", {k: one[k] for k in ("way", "button", "tap", "drag")})
for one in kinds["real"][:1]:
    print("real mouse:", ", ".join(("" if good else "NOT ") + name for name, good in sorted(one["found"].items())))
for one in kinds["gesture"]:
    print(f"gesture {one['verdict']}: {one['name']} ({one['screen']}) {one['why'][:600]}")
screens = {one["screen"]: one for one in kinds["screen"]}
print(f"screens: {len(screens)}, elements seen: {sum(one['elements'] for one in screens.values())}, off: {sum(one['off'] for one in screens.values())}")
missed = sorted({name for one in kinds["end"] for name in one["missed"]})
print(f"screens not visited: {len(missed)}", " ".join(missed[:80]))

# One element may be tried on three screens: its best verdict counts, the others are listed.
best = {}
order = ["bon", "muet", "geste", "à voir", "sans preuve", "couvert", "perdu au redessin", "en partie mort", "mort", "arrêt"]
for one in kinds["element"]:
    if one["key"] not in best or order.index(one["verdict"]) < order.index(best[one["key"]]["verdict"]):
        best[one["key"]] = one
print(f"different elements tried: {len(best)}", dict(collections.Counter(one["verdict"] for one in best.values())))
failed = 0
for verdict in ["mort", "en partie mort", "perdu au redessin", "couvert", "geste", "à voir", "arrêt", "sans preuve"]:
    rows = [one for one in best.values() if one["verdict"] == verdict]
    print(f"\n== {verdict}: {len(rows)}")
    for one in sorted(rows, key=lambda row: (row["screen"], row["key"]))[:150]:
        mark = " [known]" if one["key"] in known else ""
        if not mark and verdict in ("mort", "en partie mort", "perdu au redessin"):
            failed += 1
        print(f"- {one['screen']}: {one['label'][:90]} {one['w']}x{one['h']} bad={','.join(one['bad'])} held={''.join('1' if one['held'].get(p) else '0' if p in one['held'] else '.' for p in ('centre', 'gauche', 'droite', 'haut', 'bas'))} {one['why'][:200]}{mark}")
small = [one for one in best.values() if one["small"]]
second = [one for one in best.values() if one["why"].startswith("second essai")]
print(f"\n== lost once, right the second time: {len(second)}")
for one in second:
    print(f"- {one['screen']}: {one['label'][:90]}")
print(f"\n== under 24 points: {len(small)}")
for one in sorted(small, key=lambda row: (row["screen"], row["key"]))[:120]:
    print(f"- {one['screen']}: {one['label'][:90]} {one['w']}x{one['h']}")
boxes = [one for one in best.values() if "cadre" in one["why"]]
print(f"\n== fields whose box does not take the cursor: {len(boxes)}")
for one in boxes:
    print(f"- {one['screen']}: {one['label'][:90]} {one['w']}x{one['h']} {one['why']}")
tab = collections.defaultdict(list)
for one in screens.values():
    for name in one["noTab"]:
        tab[name].append(one["screen"])
print(f"\n== never reached with Tab: {len(tab)}")
for name, where in sorted(tab.items())[:120]:
    print(f"- {name[:100]}: {len(where)} ({where[0]})")
lost = [one for one in kinds["edges"] if one["lost"]]
print(f"\n== out of reach at 900 x 650: {len(lost)} of {len(kinds['edges'])} screens")
for one in lost[:60]:
    print(f"- {one['screen']} (height {one['height']}): {len(one['lost'])}, {' / '.join(one['lost'][:4])[:200]}")
for name in ("space", "return"):
    rows = [one for one in kinds["key"] if one["key"] == name]
    print(f"\n== {name}:", dict(collections.Counter(one["verdict"].split(" :")[0] for one in rows)))
    for one in [row for row in rows if row["verdict"] != "bon"][:60]:
        print(f"- {one['screen']}: {one['label'][:90]} {one['verdict'][:160]}")
spent = sorted(kinds["time"], key=lambda one: -one["s"][-1])
print("\n== seconds (open, tab, hold, all), slowest:", [(one["screen"], one["s"]) for one in spent[:8]], "mean", round(sum(one["s"][-1] for one in spent) / max(1, len(spent)), 1))
print("\n== stops and errors")
for one in kinds["stop"] + kinds["error"]:
    print("-", one.get("screen", ""), one["what"][:200].replace("\t", " | "))
print(f"\nnot known, dead or half dead: {failed}")
sys.exit(1 if failed else 0)
