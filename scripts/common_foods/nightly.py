#!/usr/bin/env python3
"""Reviews the foods people sent, checks the ones already listed and publishes the food list. See NIGHTLY.md.

  nightly.py list [--held]        writes the waiting foods to review/foods.json, each with the closest ones already in the list
  nightly.py unverified [count]   writes the next listed foods to check to review/unverified.json
  nightly.py find <words>         shows what the list already has
  nightly.py check decisions.json tries the decisions without changing anything
  nightly.py apply decisions.json saves them, and publishes a new list if foods were added, corrected or verified
  nightly.py added                the foods added so far
  nightly.py remove <id>...       takes added foods out again and publishes
  nightly.py restore <id>...      undoes the last correction or verification and publishes
  nightly.py requeue-corrections [version]  preview legacy corrections or requeue them for this list version
  nightly.py publish <list.tsv>   keeps additions, corrections and verifications, for publish.sh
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
MOST_VERIFIED = 300
# Taken straight from the restaurant, USDA or a label when the list was built.
SOURCED = {"checked", "usda", "label"}
WEIGHTS = {"g": (1, "g"), "oz": (28.3495, "g"), "lb": (453.592, "g"), "ml": (1, "ml"), "fl oz": (29.5735, "ml")}
PART = 700_000
# Lists kept after they are replaced. An app with one of these downloads only what changed since.
KEPT = 14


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


def is_verified(p): return p[17:] == ["verified"] or p[16] in SOURCED


def with_reviewed(text, lines):
    """The list with these lines in place of the ones with the same ids."""
    new = {l.split("\t", 1)[0]: l for l in lines}
    return "\n".join(new.get(l.split("\t", 1)[0], l) if is_food(l) else l for l in text.split("\n"))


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
    writes += [{"delete": f"{ROOT}/foodListParts/{o['version']}-{n}"} for o in older[:-KEPT] for n in range(o["parts"])]
    writes.append(put("foodList/current", {"version": version, "sha256": hashlib.sha256(raw).hexdigest(), "parts": len(parts), "older": older[-KEPT:]}))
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
    name, brand, size = plain(food.get("name"), "name", 160), plain(food.get("brand"), "brand", 60), plain(food.get("size"), "size", 60)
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
    if grams is None and ml is None and unit in WEIGHTS:
        one, kind_of = WEIGHTS[unit]
        grams, ml = (eaten * one, None) if kind_of == "g" else (None, eaten * one)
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


def serving_values(p):
    """Compare published numbers, ignoring decimal formatting and conversion order."""
    units = dict(u.rsplit("=", 1) for u in p[15].split("|") if u)
    return (float(p[6]), p[7], float(p[8]), p[9], float(p[10]),
            [None if n == "-" else float(n) for n in p[11].split()],
            p[14], {u: float(v) for u, v in units.items()}, p[16] == "bad weight")


def corrected_line(p):
    # A source flag can imply verification even without the optional 18th column.
    return "\t".join([*p[:16], "" if p[16] in SOURCED else p[16]])


def reviewed_line(old, food):
    """A listed food with its source's numbers. Its name, id and place in search stay."""
    p = old.split("\t")
    if not {"amount", "unit", "calories", "nutrients"} <= set(food): raise Mistake("give the source's amount, unit, calories and nutrients")
    known = p[16] != "bad weight"
    units = dict((u.rsplit("=", 1)[0], float(u.rsplit("=", 1)[1])) for u in p[15].split("|") if u) if known else {}
    full = {**food, "name": p[1], "brand": p[2], "size": p[3], "kind": "restaurant" if p[4] == "r" else "everyday", "aliases": []}
    eaten, unit = amount(food["amount"], "amount"), plain(food["unit"], "unit", 30).lower()
    share = eaten / float(p[6]) if unit == p[7] else None
    if food.get("grams") is None and food.get("ml") is None and unit not in WEIGHTS and known:
        # The source may not weigh it. What one weighs is still known then.
        one = float(p[8]) / float(p[6]) if share else units.get(unit)
        if one: full["grams" if p[9] == "g" else "ml"] = eaten * one
    # What was known in grams is no use in ml.
    same_base = (full.get("ml") is None and WEIGHTS.get(unit, (0, "g"))[1] == "g") == (p[9] == "g")
    if not same_base: units = {}
    # The serving itself may weigh something else now.
    units.pop(unit, None)
    full["units"] = {**units, **(food.get("units") or {})}
    count = food.get("count") or p[14]
    full["count"] = count if count in full["units"] else ""
    new = make_line(full).split("\t")
    before, after = p[11].split(" "), new[11].split(" ")
    if share:
        near = lambda a, b: abs(a - b) <= max(1, 0.05 * b)
        close = near(float(p[10]) * share, float(new[10])) and all(
            a != "-" and near(float(a) * share, float(b)) for a, b in zip(before[:3], after[:3]))
        # The same food, so what this source leaves out still holds.
        if close: after = [f"{float(a) * share:g}" if b == "-" and a != "-" else b for a, b in zip(before, after)]
    candidate = [*p[:6], *new[6:11], " ".join(after), p[12], p[13], new[14], new[15],
                 new[16] if new[16] == "bad weight" else p[16] if known else ""]
    if serving_values(candidate) != serving_values(p):
        return corrected_line(candidate)
    return "\t".join([*p[:17], "verified"])


def described(p):
    n = {k: float(v) for k, v in zip(NUTRIENTS, p[11].split(" ")) if v != "-"}
    return {"id": p[0], "name": p[1], "brand": p[2], "size": p[3], "amount": float(p[6]), "unit": p[7],
            "grams" if p[9] == "g" else "ml": None if p[16] == "bad weight" else float(p[8]), "calories": float(p[10]), "nutrients": n}


def write(name, data):
    path = os.path.join(HERE, "review", name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f: json.dump(data, f, indent=1, ensure_ascii=False)
    return path


def corrected_today(day):
    return {r["id"] for r in query("foodReviews", day=day) if r["result"] == "corrected"}


def unverified(count):
    """The foods people see most come first, and half are one restaurant's, which share a source."""
    text, _ = live_list()
    today = datetime.date.today()
    tried = {r["id"] for r in query("foodReviews", result="unsure") if (today - datetime.date.fromisoformat(r["day"])).days < 90}
    new = {a["id"] for a in query("foodAdditions") if a["day"] == today.isoformat()}
    foods = [l.split("\t") for l in text.split("\n") if is_food(l)]
    picks = {i for l in text.split("\n") if l[:1] == "@" for i in l.split("\t")[1].split(" ")}
    left = [p for p in foods if not is_verified(p)]
    skip = tried | new | corrected_today(today.isoformat())
    ready = [p for p in left if p[0] not in skip]
    first = lambda p: (p[0] not in picks, p[16] == "agrees", {"e": 0, "u": 0, "p": 1}.get(p[4], 2), -int(p[5] or 0), p[1])
    # Foods added on other nights get their second look soon, whatever they are.
    second = [p for p in ready if p[0].startswith("user-")][:count // 4]
    ready = [p for p in ready if not p[0].startswith("user-")]
    plain_foods = sorted((p for p in ready if p[4] != "r"), key=first)
    by_brand = {}
    for p in ready:
        if p[4] == "r": by_brand.setdefault(p[2], []).append(p)
    # One already started is finished first, then the biggest menus.
    done = {p[2] for p in foods if p[4] == "r" and p[17:] == ["verified"]}
    brands = sorted(by_brand, key=lambda b: (b not in done, -len(by_brand[b]), b))
    menu = sorted(by_brand[brands[0]], key=lambda p: p[1])[:count // 2] if brands else []
    batch = second + plain_foods[:count - len(menu) - len(second)] + menu
    path = write("unverified.json", {"foods": [described(p) for p in batch]})
    print(f"{len(foods) - len(left)} of {len(foods)} foods are verified. The next {len(batch)} are in {path}")


def find(text):
    own = set(words(text))
    found = [p for p in (l.split("\t") for l in live_list()[0].split("\n") if is_food(l)) if own and own <= set(words(f"{p[2]} {p[1]} {p[3]}")) | set(" ".join(p[13].split("|")).split())]
    for p in found[:40]: print(p[0], f"{p[2]} {p[1]} {p[3]}".strip(), f"{p[6]} {p[7]}, {p[10]} cal", "verified" if is_verified(p) else "not verified", sep="  ")
    print(len(found), "found")


def similar(food, foods):
    own = set(words(f"{food['brand']} {food['name']}"))
    found = []
    for f, theirs in foods:
        shared = len(own & theirs)
        if shared and shared / len(own | theirs) >= 0.4: found.append((shared / len(own | theirs), f))
    found.sort(key=lambda x: -x[0])
    return [f"{f[0]}: {f[2]} {f[1]} {f[3]}, {f[6]} {f[7]} ({f[8]} {f[9]}), {f[10]} cal".replace("  ", " ").strip() for _, f in found[:5]]


def looks_like(line, foods):
    """Listed foods that may be the same one under another name, closest first, and whether the first surely is."""
    p = line.split("\t")
    name, whole, size = set(words(f"{p[2]} {p[1]}")), set(words(f"{p[2]} {p[1]} {p[3]}")), set(words(p[3]))
    numbers = lambda f: [float(f[10]), *(float(n) for n in f[11].split(" ")[:3] if n != "-")]
    mine, found = numbers(p), []
    for f, their_name, their_whole, their_size, aliases in foods:
        if whole == their_whole: return [f], True
        # Another size of the same thing isn't a copy.
        if size and their_size and size != their_size and name == their_name: continue
        share = len(name & their_name) / len(name | their_name)
        if frozenset(whole) in aliases or frozenset(name) in aliases: share = 1
        theirs = numbers(f) if share >= 0.4 else []
        same_numbers = len(theirs) == len(mine) and all(abs(a - b) <= max(1, 0.03 * b) for a, b in zip(mine, theirs))
        if share >= 0.6 or (share >= 0.4 and same_numbers): found.append((share + same_numbers, f))
    found.sort(key=lambda x: -x[0])
    return [f for _, f in found[:5]], False


def comparable(line):
    f = line.split("\t")
    return f, set(words(f"{f[2]} {f[1]}")), set(words(f"{f[2]} {f[1]} {f[3]}")), set(words(f[3])), {frozenset(words(f"{f[2]} {a}")) for a in f[13].split("|") if a}


def show(held=False):
    text, _ = live_list()
    foods = [l.split("\t") for l in text.split("\n") if is_food(l)]
    foods = [(f, set(words(f"{f[2]} {f[1]} {f[3]}"))) for f in foods]
    waiting = sorted(query("foodQueue", status="held" if held else "waiting"), key=lambda f: (-len(f["senders"]), f["firstDay"], f["id"]))
    out = [{**{k: f[k] for k in ("id", "name", "brand", "amount", "unit", "calories", "nutrients", "proof", "barcode", "firstDay")},
            "people": len(f["senders"]), "reason": f.get("reason"), "similar": similar(f, foods)} for f in waiting]
    path = write("foods.json", {"waiting": len(out), "foods": out[:150]})
    print(f"{len(out)} waiting. The first {min(len(out), 150)} are in {path}" if out else "0 waiting")


def apply(path, save):
    # Some Windows programs start a file with a mark that JSON doesn't allow.
    with open(path, encoding="utf-8-sig") as f: decisions = json.load(f)["decisions"]
    status = {"add": "added", "reject": "rejected", "hold": "held"}
    text, current = live_list()
    before = query("foodAdditions")
    added = {a["id"]: a for a in before}
    listed = {l.split("\t", 1)[0]: l for l in text.split("\n") if is_food(l)}
    known = [comparable(l) for l in listed.values()] if any(d.get("decision") == "add" for d in decisions if isinstance(d, dict)) else []
    queue = {f["id"] for s in ("waiting", "held") for f in query("foodQueue", status=s)}
    problems, new, updates, seen, reviewed, corrected = [], [], [], set(), {}, []
    today = datetime.date.today().isoformat()
    pending = corrected_today(today)
    for n, d in enumerate(decisions):
        try:
            ids, choice, reason = d.get("ids") or [], d.get("decision"), str(d.get("reason") or "").strip()[:300]
            if not reason: raise Mistake("a reason is needed")
            if choice in ("verify", "unsure"):
                food_id = d.get("id")
                if food_id not in listed or food_id in seen: raise Mistake("its id isn't in the list, or was decided twice")
                if food_id in added and added[food_id]["day"] == today: raise Mistake("added today, so it can only be verified another night")
                if food_id in pending: raise Mistake("corrected today, so it can only be verified another night")
                seen.add(food_id)
                review = {"result": "verified" if choice == "verify" else "unsure", "reason": reason, "day": today}
                if choice == "verify":
                    source = str(d.get("source") or "").strip()[:300]
                    if not source: raise Mistake("a source is needed to verify a food")
                    old = listed[food_id]
                    line = reviewed[food_id] = reviewed_line(old, d.get("food") or {})
                    if not is_verified(line.split("\t")):
                        review["result"] = "corrected"
                        corrected.append(food_id)
                    review.update(source=source, line=line, before=old)
                    if food_id in added: updates.append(put(f"foodAdditions/{food_id}", {"line": line}, ["line"]))
                else:
                    # Preserve a prior correction across a later inconclusive review.
                    previous = get(f"foodReviews/{food_id}")
                    if previous and previous.get("line") == listed[food_id]:
                        review["line"] = listed[food_id]
                updates.append(put(f"foodReviews/{food_id}", review))
                continue
            # A food nobody sent has no ids.
            if choice not in status or not (ids or choice == "add"): raise Mistake("ids and a decision (add, reject, hold, verify or unsure) are needed")
            if set(ids) - queue or set(ids) & seen: raise Mistake("an id isn't waiting, or was decided twice")
            seen |= set(ids)
            result = {"status": status[choice], "reason": reason, "decided": today}
            if choice == "add":
                source = str(d.get("source") or "").strip()[:300]
                if not source: raise Mistake("a source is needed to add a food")
                line = make_line(d.get("food") or {})
                p = line.split("\t")
                close, is_same = looks_like(line, known)
                if is_same: raise Mistake(f"already in the list as {close[0][0]}")
                told = d.get("different_from") or {}
                left = [f for f in close if not str(told.get(f[0]) or "").strip()]
                if left: raise Mistake("may already be in the list. Reject it, or say in different_from how it differs from: " + "; ".join(
                    f"{f[0]} ({' '.join(f'{f[2]} {f[1]} {f[3]}'.split())}, {f[6]} {f[7]}, {f[10]} cal)" for f in left))
                known.append(comparable(line))
                new.append({"id": p[0], "line": line, "source": source, "day": today, "from": ids})
                result["food"] = p[0]
            updates += [put(f"foodQueue/{i}", result, list(result)) for i in ids]
        except (Mistake, AttributeError, TypeError) as problem:
            name = ((d.get("food") or {}).get("name") or d.get("id")) if isinstance(d, dict) else None
            problems.append(f"Decision {n + 1}{f' ({name})' if name else ''}: {problem}")
    if len(new) > MOST_ADDED: problems.append(f"{len(new)} foods added at once, and {MOST_ADDED} is the most.")
    if len(reviewed) > MOST_VERIFIED: problems.append(f"{len(reviewed)} foods verified at once, and {MOST_VERIFIED} is the most.")
    if problems: raise SystemExit("Nothing changed. Fix these first:\n" + "\n".join(problems))
    writes, version = updates, None
    if new or reviewed:
        for i in set(reviewed) & set(added): added[i]["line"] = reviewed[i]
        added.update({a["id"]: a for a in new})
        text = with_reviewed(text, reviewed.values())
        publish, version, _ = publishing(with_added(text, list(added.values())), current)
        writes = writes + publish + [put(f"foodAdditions/{a['id']}", {**{k: a[k] for k in ("line", "source", "day", "from")}, "version": version}) for a in new]
    counts = f"{len(new)} added, {sum(d['decision'] == 'reject' for d in decisions)} rejected, {sum(d['decision'] == 'hold' for d in decisions)} held, " \
             f"{len(reviewed) - len(corrected)} verified, {len(corrected)} corrected (unverified), {sum(d['decision'] == 'unsure' for d in decisions)} unsure"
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
    commit(publish + [{"delete": f"{ROOT}/{c}/{i}"} for i in ids for c in ("foodAdditions", "foodReviews")] + [put(f"foodQueue/{q}", result, list(result)) for a in gone for q in a["from"]])
    wait_until_live(version)


def restore(ids):
    text, current = live_list()
    reviews = {i: get(f"foodReviews/{i}") for i in ids}
    missing = [i for i, r in reviews.items() if not r or r["result"] not in ("verified", "corrected")]
    if not ids or missing: raise SystemExit("No correction or verification to undo: " + ", ".join(missing))
    added = {a["id"]: a for a in query("foodAdditions")}
    before = {i: r["before"] for i, r in reviews.items()}
    writes = [put(f"foodReviews/{i}", {"result": "unsure", "line": before[i], "reason": "Put back as it was", "day": datetime.date.today().isoformat()}) for i in ids]
    for i in set(before) & set(added):
        added[i]["line"] = before[i]
        writes.append(put(f"foodAdditions/{i}", {"line": before[i]}, ["line"]))
    publish, version, _ = publishing(with_added(with_reviewed(text, before.values()), list(added.values())), current)
    commit(publish + writes)
    wait_until_live(version)


def requeue_corrections(version=None):
    """Remove only legacy marks that were awarded while changing the published values."""
    snapshot = call(f"{ROOT}/foodList/current")
    text, current = live_list()
    if not snapshot or fields(snapshot)["version"] != current["version"] or (version and version != current["version"]):
        raise SystemExit("List version changed. Check the current version first.")
    live = {l.split("\t", 1)[0]: l for l in text.splitlines() if is_food(l)}
    additions = {a["id"]: a["line"] for a in query("foodAdditions")}
    updates, lines = [], []
    for review in query("foodReviews", result="verified"):
        key, old = review["id"], review["line"]
        if live.get(key) != old or additions.get(key, old) != old: continue
        p = old.split("\t")
        if p[17:] != ["verified"] or serving_values(p) == serving_values(review["before"].split("\t")): continue
        line = corrected_line(p)
        if line.split("\t") != p[:17]:
            raise SystemExit(f"Cannot remove just the verification flag for {key}")
        lines.append(line)
        updates.append(put(f"foodReviews/{key}", {"result": "corrected", "line": line}, ["result", "line"]))
        if key in additions:
            updates.append(put(f"foodAdditions/{key}", {"line": line}, ["line"]))
    print(f"{len(lines)} corrections to requeue on version {current['version']}.")
    if not lines or version is None: return
    # publishing supplies the new version header. Keep all other rows in place.
    body = text.removeprefix(f"#v {current['version']}\n")
    publish, new_version, _ = publishing(with_reviewed(body, lines), current)
    for write in publish:
        if write.get("update", {}).get("name") == f"{ROOT}/foodList/current":
            write["currentDocument"] = {"updateTime": snapshot["updateTime"]}
    commit(updates + publish)
    wait_until_live(new_version)


def publish_file(path):
    with open(path, encoding="utf-8") as f: text = f.read()
    text = with_reviewed(text, [r["line"] for r in query("foodReviews") if "line" in r])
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
    elif command == "unverified": unverified(min(int(rest[0]) if rest else 60, MOST_VERIFIED))
    elif command == "find" and rest: find(" ".join(rest))
    elif command == "remove": remove(rest)
    elif command == "restore": restore(rest)
    elif command == "requeue-corrections" and len(rest) <= 1: requeue_corrections(int(rest[0]) if rest else None)
    elif command == "publish" and len(rest) == 1: publish_file(rest[0])
    else: raise SystemExit(__doc__)


if __name__ == "__main__": main()
