#!/usr/bin/env python3
"""Reviews the foods people sent and publishes the food list. See NIGHTLY.md.

  nightly.py list [--held]        writes the waiting foods to review/foods.json, each with the closest ones already in the list
  nightly.py check decisions.json tries the decisions without changing anything
  nightly.py apply decisions.json saves them, and publishes a new list if foods were added
  nightly.py added                the foods added so far
  nightly.py remove <id>...       takes added foods out again and publishes
  nightly.py publish <list.tsv>   replaces everything but the added foods, for publish.sh
"""
import base64, datetime, gzip, hashlib, json, os, re, shutil, subprocess, sys, tempfile, time, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build import words

EMULATOR = os.environ.get("FIRESTORE_EMULATOR_HOST")
PROJECT = "demo-ai-jobs" if EMULATOR else "calorie-tracker-364e3"
API = (f"http://{EMULATOR}" if EMULATOR else "https://firestore.googleapis.com") + "/v1/"
ROOT = f"projects/{PROJECT}/databases/(default)/documents"
LIST_URL = f"https://us-central1-{PROJECT}.cloudfunctions.net/foodList"
NUTRIENTS = ("g_protein g_carbs g_fat g_saturated_fat g_trans_fat g_fiber g_sugar g_added_sugar mg_sodium mg_cholesterol "
             "mg_potassium mg_calcium mg_iron mg_vitamin_c mcg_vitamin_a mcg_vitamin_d").split()
KINDS = {"everyday": "e", "packaged": "p", "restaurant": "r"}
MOST_ADDED = 100
PART = 700_000


class Mistake(Exception): pass


# Firestore

def token():
    if EMULATOR: return "owner"
    # On Windows it's gcloud.cmd, which has to be found by its whole path.
    gcloud = shutil.which("gcloud")
    if not gcloud: raise SystemExit("The Google Cloud CLI isn't installed, or this was started before it was. See https://cloud.google.com/sdk/docs/install")
    found = subprocess.run([gcloud, "auth", "print-access-token"], capture_output=True, text=True)
    if found.returncode: raise SystemExit("Google sign-in has run out. Micah needs to run: gcloud auth login")
    return found.stdout.strip()


def call(path, body=None):
    global TOKEN
    if not TOKEN: TOKEN = token()
    request = urllib.request.Request(API + path, None if body is None else json.dumps(body).encode(),
                                     {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer: return json.load(answer)
    except urllib.error.HTTPError as error:
        if error.code == 404 and body is None: return None
        raise SystemExit(f"Firestore answered {error.code}: {error.read().decode()[:400]}")


TOKEN = None


def pack(v):
    if v is None: return {"nullValue": None}
    if isinstance(v, bool): return {"booleanValue": v}
    if isinstance(v, int): return {"integerValue": str(v)}
    if isinstance(v, float): return {"doubleValue": v}
    if isinstance(v, bytes): return {"bytesValue": base64.b64encode(v).decode()}
    if isinstance(v, list): return {"arrayValue": {"values": [pack(x) for x in v]}}
    if isinstance(v, dict): return {"mapValue": {"fields": {k: pack(x) for k, x in v.items()}}}
    return {"stringValue": str(v)}


def unpack(v):
    (kind, x), = v.items()
    if kind == "integerValue": return int(x)
    if kind == "bytesValue": return base64.b64decode(x)
    if kind == "arrayValue": return [unpack(y) for y in x.get("values", [])]
    if kind == "mapValue": return {k: unpack(y) for k, y in x.get("fields", {}).items()}
    return x


def fields(doc): return {"id": doc["name"].rsplit("/", 1)[1], **{k: unpack(v) for k, v in doc.get("fields", {}).items()}}


def get(path):
    doc = call(f"{ROOT}/{path}")
    return doc and fields(doc)


def query(collection, **equal):
    body = {"from": [{"collectionId": collection}]}
    if equal:
        (field, value), = equal.items()
        body["where"] = {"fieldFilter": {"field": {"fieldPath": field}, "op": "EQUAL", "value": pack(value)}}
    return [fields(r["document"]) for r in call(f"{ROOT}:runQuery", {"structuredQuery": body}) if "document" in r]


def put(path, data, only=None):
    write = {"update": {"name": f"{ROOT}/{path}", "fields": {k: pack(v) for k, v in data.items()}}}
    if only: write.update(updateMask={"fieldPaths": only}, currentDocument={"exists": True})
    return write


def commit(writes): call(f"{ROOT}:commit", {"writes": writes})


# The list

def live_list():
    """The published list, or the one in this checkout when none is."""
    current = get("foodList/current")
    if not current:
        with open(os.path.join(HERE, "../../Calorie Tracker/Canopy/CommonFoods.tsv"), encoding="utf-8") as f: return f.read(), None
    data = b"".join(get(f"foodListParts/{current['version']}-{n}")["data"] for n in range(current["parts"]))
    text = gzip.decompress(data)
    if hashlib.sha256(text).hexdigest() != current["sha256"]: raise SystemExit("The published list is damaged. Run publish.sh to replace it.")
    return text.decode(), current


def is_food(line): return line and line[0] not in "#!@"


def key(name, brand, size): return (brand.lower(), frozenset(words(f"{name} {size}")))


def with_added(text, added):
    """The list with exactly these added foods."""
    lines = [l for l in text.rstrip("\n").split("\n") if not l.startswith(("user-", "#v ")) and not l.endswith("\tuser")]
    known = {l[1:].split("\t")[0] for l in lines if l[0] == "!"}
    # `!` lines name the restaurants. One marked "user" goes when its foods do.
    new = sorted({a["line"].split("\t")[2] for a in added if a["line"].split("\t")[4] == "r"} - known)
    head = [f"!{brand}\t{' '.join(words(brand))}\tuser" for brand in new]
    return "\n".join([lines[0], *head, *lines[1:], *sorted(a["line"] for a in added)]) + "\n"


def publishing(text, current):
    """The writes that make `text` the live list, and its version."""
    version = max(int(datetime.date.today().strftime("%Y%m%d") + "01"), (current["version"] if current else 0) + 1)
    if not EMULATOR:
        try:
            with urllib.request.urlopen(f"{LIST_URL}?version=0&format=2", timeout=60) as answer:
                version = max(version, int(answer.headers["X-Food-List-Version"]) + 1)
        except urllib.error.URLError: pass
    text = f"#v {version}\n{text}"
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "foods.tsv")
        with open(path, "w", encoding="utf-8", newline="\n") as f: f.write(text)
        checked = subprocess.run([sys.executable, os.path.join(HERE, "check.py"), path], capture_output=True, text=True)
    if checked.returncode: raise SystemExit("The new list didn't pass its check, so nothing changed.\n" + checked.stderr[-800:])
    raw = text.encode()
    data = gzip.compress(raw, 9, mtime=0)
    parts = [data[n:n + PART] for n in range(0, len(data), PART)]
    older = current.get("older", []) + [{"version": current["version"], "parts": current["parts"]}] if current else []
    writes = [put(f"foodListParts/{version}-{n}", {"data": part}) for n, part in enumerate(parts)]
    writes += [{"delete": f"{ROOT}/foodListParts/{o['version']}-{n}"} for o in older[:-3] for n in range(o["parts"])]
    writes.append(put("foodList/current", {"version": version, "sha256": hashlib.sha256(raw).hexdigest(), "parts": len(parts), "older": older[-3:]}))
    return writes, version, text


def wait_until_live(version):
    if EMULATOR: return
    for _ in range(12):
        try:
            with urllib.request.urlopen(f"{LIST_URL}?version={version - 1}&format=2", timeout=60) as answer:
                if answer.headers["X-Food-List-Version"] == str(version): print(f"Version {version} is live."); return
        except urllib.error.URLError: pass
        time.sleep(10)
    raise SystemExit(f"Version {version} was saved, but the server isn't sending it yet.")


# Decisions

def plain(value, what, longest=90):
    value = str(value or "").strip()
    if len(value) > longest or re.search(r"[\t\n\r|=]", value): raise Mistake(f"{what} can't be used: {value[:100]!r}")
    return value


def amount(value, what, zero=False):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not (0 <= value < 100_000) or (value == 0 and not zero):
        raise Mistake(f"{what} must be a number above 0, not {value!r}")
    return float(value)


def make_line(food):
    """The food as a line of the list. Raises Mistake for numbers that can't be right."""
    name, brand, size = plain(food.get("name"), "name"), plain(food.get("brand"), "brand", 60), plain(food.get("size"), "size", 30)
    kind = KINDS.get(food.get("kind"))
    if not kind or not words(name): raise Mistake("name and kind (everyday, packaged or restaurant) are needed")
    if (kind == "r") != bool(brand): raise Mistake("only restaurant foods have a brand, and they need one. Put a package's brand in its name.")
    eaten, unit = amount(food.get("amount"), "amount"), plain(food.get("unit"), "unit", 30).lower()
    if not unit: raise Mistake("unit is needed")
    calories = amount(food.get("calories"), "calories", zero=True)
    sent = food.get("nutrients") or {}
    if set(sent) - set(NUTRIENTS): raise Mistake(f"unknown nutrients {sorted(set(sent) - set(NUTRIENTS))}")
    n = {k: amount(v, k, zero=True) for k, v in sent.items() if v is not None}
    if not {"g_protein", "g_carbs", "g_fat"} <= set(n): raise Mistake("protein, carbs and fat are all needed")
    full = 4 * n["g_protein"] + 4 * n["g_carbs"] + 9 * n["g_fat"]
    # Fiber and sugar alcohols count for less.
    least = full if food.get("has_sugar_alcohol_or_alcohol") else 0
    low = full - 4 * n.get("g_fiber", 0)
    if not least and not (low * 0.8 - 25 <= calories <= full * 1.2 + 25):
        raise Mistake(f"{calories:g} calories don't fit its protein, carbs and fat, which make {full:g}")
    grams, ml = food.get("grams"), food.get("ml")
    if grams is not None and ml is not None: raise Mistake("give grams or ml, not both")
    if grams is None and ml is None and unit in ("g", "ml"): grams, ml = (eaten, None) if unit == "g" else (None, eaten)
    count, units, state = "", {}, "bad weight"
    if grams is None and ml is None:
        # Unknown, so it can only be counted.
        metric, base = max(100.0, calories / 4), "g"
    else:
        metric, base, state = amount(grams if ml is None else ml, "grams or ml"), "g" if ml is None else "ml", "user"
        if unit == "oz" and base == "g" and abs(metric / eaten / 28.35 - 1) > 0.05: raise Mistake("the grams don't match the ounces")
        if calories > metric * 9.2: raise Mistake("no food has that many calories for its weight")
        if base == "g" and n["g_protein"] + n["g_carbs"] + n["g_fat"] > metric * 1.05 + 1: raise Mistake("it can't weigh less than its protein, carbs and fat")
        units = {plain(u, "unit", 30).lower(): amount(v, u) for u, v in (food.get("units") or {}).items()}
        if unit not in ("g", "oz", "lb", "ml", "fl oz", "cup", "tbsp", "tsp", "serving"): units.setdefault(unit, metric / eaten); count = unit
        elif unit in ("cup", "tbsp", "tsp"): units.setdefault(unit, metric / eaten)
        count = plain(food.get("count"), "count", 30).lower() or count
        if count and count not in units: raise Mistake(f"units needs what one {count} weighs")
    nutrients = " ".join(f"{n[k]:g}" if k in n else "-" for k in NUTRIENTS)
    aliases = "|".join(sorted({" ".join(words(plain(a, "alias"))) for a in food.get("aliases") or []} - {""}))
    identity = "user-" + hashlib.sha1(f"{brand}|{name}|{size}".lower().encode()).hexdigest()[:12]
    number = lambda v: f"{round(v, 2):.10g}"
    return "\t".join([identity, name, brand, size, kind, "1", number(eaten), unit, number(metric), base, number(calories), nutrients,
                      " ".join(words(name)), aliases, count, "|".join(f"{u}={number(v)}" for u, v in units.items()), state])


def similar(food, foods):
    own = set(words(f"{food['brand']} {food['name']}"))
    found = []
    for f, theirs in foods:
        shared = len(own & theirs)
        if shared and shared / len(own | theirs) >= 0.4: found.append((shared / len(own | theirs), f))
    found.sort(key=lambda x: -x[0])
    return [f"{f[2]} {f[1]} {f[3]}: {f[6]} {f[7]} ({f[8]} {f[9]}), {f[10]} cal".replace("  ", " ").strip() for _, f in found[:5]]


def show(held=False):
    text, _ = live_list()
    foods = [l.split("\t") for l in text.split("\n") if is_food(l)]
    foods = [(f, set(words(f"{f[2]} {f[1]} {f[3]}"))) for f in foods]
    waiting = sorted(query("foodQueue", status="held" if held else "waiting"), key=lambda f: (-len(f["senders"]), f["firstDay"], f["id"]))
    out = [{**{k: f[k] for k in ("id", "name", "brand", "amount", "unit", "calories", "nutrients", "proof", "barcode", "firstDay")},
            "people": len(f["senders"]), "reason": f.get("reason"), "similar": similar(f, foods)} for f in waiting]
    path = os.path.join(HERE, "review", "foods.json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f: json.dump({"waiting": len(out), "foods": out[:150]}, f, indent=1, ensure_ascii=False)
    print(f"{len(out)} waiting. The first {min(len(out), 150)} are in {path}" if out else "0 waiting")


def apply(path, save):
    # Some Windows programs start a file with a mark that JSON doesn't allow.
    with open(path, encoding="utf-8-sig") as f: decisions = json.load(f)["decisions"]
    status = {"add": "added", "reject": "rejected", "hold": "held"}
    text, current = live_list()
    before = query("foodAdditions")
    added = {a["id"]: a for a in before}
    known = {key(p[1], p[2], p[3]): p[0] for p in (l.split("\t") for l in text.split("\n") if is_food(l))}
    queue = {f["id"] for s in ("waiting", "held") for f in query("foodQueue", status=s)}
    problems, new, updates, seen = [], [], [], set()
    today = datetime.date.today().isoformat()
    for n, d in enumerate(decisions):
        try:
            ids, choice, reason = d.get("ids") or [], d.get("decision"), str(d.get("reason") or "").strip()[:300]
            if choice not in status or not ids or not reason: raise Mistake("ids, a decision (add, reject or hold) and a reason are needed")
            if set(ids) - queue or set(ids) & seen: raise Mistake("an id isn't waiting, or was decided twice")
            seen |= set(ids)
            result = {"status": status[choice], "reason": reason, "decided": today}
            if choice == "add":
                source = str(d.get("source") or "").strip()[:300]
                if not source: raise Mistake("a source is needed to add a food")
                line = make_line(d.get("food") or {})
                p = line.split("\t")
                same = known.get(key(p[1], p[2], p[3]))
                if same: raise Mistake(f"already in the list as {same}")
                known[key(p[1], p[2], p[3])] = p[0]
                new.append({"id": p[0], "line": line, "source": source, "day": today, "from": ids})
                result["food"] = p[0]
            updates += [put(f"foodQueue/{i}", result, list(result)) for i in ids]
        except (Mistake, AttributeError, TypeError) as problem:
            name = (d.get("food") or {}).get("name") if isinstance(d, dict) else None
            problems.append(f"Decision {n + 1}{f' ({name})' if name else ''}: {problem}")
    if len(new) > MOST_ADDED: problems.append(f"{len(new)} foods added at once, and {MOST_ADDED} is the most.")
    if problems: raise SystemExit("Nothing changed. Fix these first:\n" + "\n".join(problems))
    writes, version = updates, None
    if new:
        added.update({a["id"]: a for a in new})
        publish, version, _ = publishing(with_added(text, list(added.values())), current)
        writes = writes + publish + [put(f"foodAdditions/{a['id']}", {**{k: a[k] for k in ("line", "source", "day", "from")}, "version": version}) for a in new]
    counts = f"{len(new)} added, {sum(d['decision'] == 'reject' for d in decisions)} rejected, {sum(d['decision'] == 'hold' for d in decisions)} held"
    if not save: print("These can be applied:", counts); return
    # Saved all together, or not at all.
    if writes: commit(writes)
    print(counts)
    if version: wait_until_live(version)


def remove(ids):
    text, current = live_list()
    added = {a["id"]: a for a in query("foodAdditions")}
    if not ids or set(ids) - set(added): raise SystemExit("Not among the added foods: " + ", ".join(sorted(set(ids) - set(added))))
    gone = [added.pop(i) for i in ids]
    publish, version, _ = publishing(with_added(text, list(added.values())), current)
    result = {"status": "rejected", "reason": "Taken out again", "decided": datetime.date.today().isoformat()}
    commit(publish + [{"delete": f"{ROOT}/foodAdditions/{i}"} for i in ids] + [put(f"foodQueue/{q}", result, list(result)) for a in gone for q in a["from"]])
    wait_until_live(version)


def publish_file(path):
    with open(path, encoding="utf-8") as f: text = f.read()
    publish, version, text = publishing(with_added(text, query("foodAdditions")), get("foodList/current"))
    commit(publish)
    with open(path, "w", encoding="utf-8", newline="\n") as f: f.write(text)
    with open(os.path.join(HERE, "version.txt"), "w") as f: f.write(f"{version}\n")
    wait_until_live(version)


def main():
    # A Windows console can't show every letter otherwise.
    for stream in (sys.stdout, sys.stderr): stream.reconfigure(encoding="utf-8")
    command, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if command == "list": show("--held" in rest)
    elif command in ("check", "apply") and len(rest) == 1: apply(rest[0], command == "apply")
    elif command == "added":
        for a in sorted(query("foodAdditions"), key=lambda a: a["day"]): print(a["day"], a["id"], " ".join(a["line"].split("\t")[1:4]), a["source"], sep="  ")
    elif command == "remove": remove(rest)
    elif command == "publish" and len(rest) == 1: publish_file(rest[0])
    else: raise SystemExit(__doc__)


if __name__ == "__main__": main()
