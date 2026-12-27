"""Merges USDA's downloads into the OpenNutrition foods.

    python3 build.py <folder> <output.tsv> [<report.txt>]

The folder has on/opennutrition_foods.tsv and USDA's unzipped CSVs in sr/, fndds/ and found/. See README.md.
"""
import collections, csv, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_path = os.path.join(HERE, "..", "build.py")
base = {"__file__": os.path.abspath(_path), "__name__": "common_foods_build"}
exec(compile(open(_path, encoding="utf-8").read().replace("\nmain(*sys.argv[1:])", ""), _path, "exec"), base)
words, number, singular, KEYS, MACROS, MICROS = (base[k] for k in ("words", "number", "singular", "KEYS", "MACROS", "MICROS"))
OZ = 28.3495
NUTRIENTS = {"1003": "g_protein", "1005": "g_carbs", "1004": "g_fat", "1258": "g_saturated_fat", "1257": "g_trans_fat", "1079": "g_fiber",
             "2000": "g_sugar", "1235": "g_added_sugar", "1093": "mg_sodium", "1253": "mg_cholesterol", "1092": "mg_potassium", "1087": "mg_calcium",
             "1089": "mg_iron", "1162": "mg_vitamin_c", "1106": "mcg_vitamin_a", "1114": "mcg_vitamin_d"}


def rows(name):
    with open(os.path.join(HERE, name), encoding="utf-8") as f:
        return [l.rstrip("\n").split("\t") for l in f if l.strip() and not l.startswith("#")]


# MARK: USDA

def load_usda(folder):
    foods = {}
    for part, kind in (("sr", "sr_legacy_food"), ("fndds", "survey_fndds_food"), ("found", "foundation_food")):
        def read(name):
            with open(f"{folder}/{part}/{name}.csv", encoding="utf-8") as f: yield from csv.DictReader(f)
        found = {r["fdc_id"]: {"id": r["fdc_id"], "name": r["description"], "n": {}, "energy": {}, "portions": []} for r in read("food") if r["data_type"] == kind}
        units = {r["id"]: r["name"] for r in read("measure_unit")}
        # The survey foods list nutrients by their older numbers.
        ids = {r["nutrient_nbr"]: r["id"] for r in read("nutrient")} if part == "fndds" else {}
        for r in read("food_nutrient"):
            food = found.get(r["fdc_id"])
            if not food or r["amount"] == "": continue
            key = ids.get(r["nutrient_id"], r["nutrient_id"])
            if key in NUTRIENTS: food["n"][NUTRIENTS[key]] = float(r["amount"])
            elif key in ("1008", "2047", "2048"): food["energy"][key] = float(r["amount"])
        for r in read("food_portion"):
            food = found.get(r["fdc_id"])
            if not food or not r["gram_weight"] or float(r["gram_weight"]) <= 0: continue
            unit = units.get(r["measure_unit_id"], "")
            text = r["portion_description"] if part == "fndds" else " ".join(x for x in ("" if unit == "undetermined" else unit, r["modifier"]) if x)
            food["portions"].append((float(r["amount"] or 1), text, float(r["gram_weight"])))
        for food in found.values(): food["kcal"] = next((food["energy"][k] for k in ("1008", "2048", "2047") if k in food["energy"]), None)
        foods.update({i: f for i, f in found.items() if f["kcal"] is not None})
    return foods


MEASURES = {"tablespoon": "tbsp", "tbsp": "tbsp", "teaspoon": "tsp", "tsp": "tsp", "cup": "cup", "fl oz": "fl oz"}
# These count any food. The rest only count a food named that, so a grape tomato isn't a grape.
ANY = {"slice", "piece", "fruit", "fillet", "filet", "breast", "thigh", "drumstick", "wing", "leg", "strip", "link", "patty", "bar", "can", "bottle", "packet", "container",
       "scoop", "stick", "ear", "stalk", "spear", "clove", "leaf", "head", "sprig", "floret", "wedge", "chop", "steak", "rib", "ball", "skewer", "item"}
PARTS = {"skin", "flesh", "meat", "raw", "oil", "seed", "bone", "fat", "juice", "water", "salt", "whole", "white", "sweet", "red", "green", "black", "yellow", "brown", "food", "cooked"}
SIZES = {"small", "medium", "large", "extra large", "jumbo", "mini"}
NOT_ONE = re.compile(r"yield|from 1|not specified|guideline|cubic|inch|nlea|dry|refuse|with bone|serving|fun size|individual|ns as|whole raw|thin|thick|package|mashed|pureed|miniature|king|snack", re.I)


def portions(food):
    """What one of each measure weighs: {"cup": 150, "medium": 118}."""
    own, found = set(words(food["name"])), {}
    for amount, text, grams in food["portions"]:
        plain = re.sub(r"\([^)]*\)?", " ", text.lower())
        if NOT_ONE.search(plain): continue
        match = re.match(r"\s*(?:(\d+(?:\.\d+)?)\s+)?(fl oz|extra large|[a-z'-]+)(.*)", plain)
        if not match or amount <= 0: continue
        count, unit, rest = amount * float(match[1] or 1), match[2], match[3].strip(" ,")
        unit = MEASURES.get(unit) or MEASURES.get(singular(unit)) or singular(unit)
        # "Medium banana" is a medium one, and "large slice" isn't.
        if unit in SIZES and rest and not set(words(rest)) <= own | {"whole", "fruit"}: continue
        if not (unit in MEASURES.values() or unit in SIZES or unit in ANY or unit in own - PARTS): continue
        if unit not in found: found[unit] = grams / count
    return found


# MARK: Matching

LOOSE = {"raw", "cooked", "whole", "boneless", "skinless", "large", "without", "skin", "roasted", "baked", "broiled", "grilled", "type", "style", "boiled", "drained",
         "steamed", "heat", "dry", "canned", "frozen", "nf", "added", "commercially", "prepared", "home", "recipe", "all", "commercial", "variety", "regular", "fish", "salt", "from", "restaurant"}
FORMS = {"canned", "frozen", "fried", "dried", "breaded", "stuffed", "sweetened", "unsweetened", "powder", "juice"}


def state(found):
    if "raw" in found or "uncooked" in found: return "raw"
    if found & {"dry", "dried"}: return "dry"
    return "cooked" if found & {"cooked", "roasted", "baked", "broiled", "grilled", "boiled", "steamed", "braised", "fried"} else ""


def is_near(a, b, share=0.12, least=10): return abs(a - b) <= max(least, share * b)


def matching(name, kcal, usda_index, linked):
    """USDA's entries for the same food in the same form with about the same calories, best first."""
    own = set(words(name))
    core = own - LOOSE
    found = []
    for food, theirs in usda_index.get(frozenset(core), []) if core else []:
        if own & FORMS != theirs & FORMS: continue
        if state(own) != state(theirs) and "" not in (state(own), state(theirs)): continue
        if is_near(food["kcal"], kcal): found.append(food)
    for food in linked:
        if food not in found and core and core <= set(words(food["name"])) and is_near(food["kcal"], kcal): found.append(food)
    return found


# MARK: Units

MEATS = set("chicken turkey beef pork lamb veal bison venison duck goose steak ham bacon sausage brisket sirloin ribeye tenderloin salmon tuna cod tilapia halibut trout "
            "haddock catfish snapper swordfish mackerel sardine herring anchovy pollock flounder sole bass perch pike carp eel mahi monkfish whiting grouper shrimp crab lobster "
            "scallop clam oyster mussel squid calamari octopus crayfish liver kidney tripe tongue heart gizzard rabbit elk moose goat quail pheasant pastrami salami bologna "
            "prosciutto pepperoni bratwurst chorizo kielbasa meatball meatloaf rib fish turbot walleye smelt roughy sablefish bluefish tilefish lingcod abalone wing "
            "drumstick thigh frankfurter liverwurst sweetbread chitterling mutton boar pancetta mortadella capicola carnita barramundi branzino sea veggie".split()) - {"sea", "veggie"}
DISHES = set("soup stew sandwich burger hamburger cheeseburger taco burrito quesadilla enchilada tamale nacho fajita salad pie pizza pasta rice curry sauce gravy broth dumpling roll "
             "casserole noodle spaghetti lasagna lo chow kung general sesame orange sweet sour teriyaki parmesan parmigiana marsala piccata alfredo stir fry kebab gyro wrap sub "
             "biscuit bun jerky dip spread stock bouillon seasoning powder flavored egg omelet hash chili gumbo jambalaya paella biryani tikka masala korma vindaloo cake "
             "cracker chip bean potato vegetable cheese milk oil butter burgers stuffing fondue meal sundae dog tempura katsu cordon stroganoff bourguignon wellington meatless vegan "
             "vegetarian plant tofu imitation helper bowl plate platter empanada croquette toast sushi nigiri sashimi poke ceviche cocktail bisque chowder scampi pate goat "
             "skewer tostada taquito flauta pozole ramen pho tetrazzini dumplings mole melt blt club nugget popcorn tender stick finger fritter pig blanket pizza lettuce with".split())


def is_meat(name, unit):
    name = re.sub(r"\b(bone|skin)-(in|on)\b|\bsandwich(?= steak)|\bbreaded(?= chicken tender)", "", name, flags=re.I)
    found = words(name)
    if set(found) & {"goat", "sausage", "meatball"} and not set(found) & (DISHES - {"goat"}): return True
    return bool(set(found) & MEATS) and not set(found) & DISHES and not re.search(r"\b(and|with|in)\b(?! skin| bone| water| oil)", name.lower()) \
        and unit not in ("bowl", "cup", "plate", "tbsp", "tsp", "sandwich")


GENERIC = {"medium", "large", "small", "whole", "each", "item", "fruit", "unit", "count", "ea", "serving", "portion", "extra large"}
# What a dish is served as, not something to count, and measures.
NOT_COUNTED = {"oz", "g", "fl oz", "cup", "tbsp", "tsp", "ml", "lb", "plate", "serving", "order", "side", "pint", "quart", "liter", "dash", "pinch"}


def noun(name):
    """What one is called: "banana" for "Banana", "egg" for "Large eggs"."""
    first = re.sub(r"\([^)]*\)", "", name.split(",")[0]).split(" with ")[0].split(" in ")[0].split()
    return one_of(first[-1]) if first else "piece"


def one_of(unit):
    """`singular`, for "tomatoes" and "leaves" too."""
    unit = unit.lower().strip()
    for ending, single in (("toes", "to"), ("goes", "go"), ("loaves", "loaf"), ("halves", "half")):
        if unit.endswith(ending): return unit[:-len(ending)] + single
    return re.sub(r"^(?:small|medium|large|extra large|whole|regular) (?=[a-z])", "", singular(unit))


def units(food):
    """What `food` can be measured in, as [(name, grams or ml of one)], with what a plain number counts first."""
    found = collections.OrderedDict()
    def add(name, value):
        if value and value > 0 and name not in found: found[name] = value
    unit, one = food["unit"], food["metric"] / food["amount"] if food["amount"] else 0
    # USDA rounds, so its size is only used when the source has none.
    theirs = {}
    for match in food["matches"]:
        for name, grams in portions(match).items(): theirs.setdefault(name, grams)
    if food["basis"] == "ml":
        # What one gram takes up, where USDA weighed it, so sauces can be weighed too.
        each = next((theirs[k] / ml for k, ml in (("cup", 236.588), ("tbsp", 14.787), ("fl oz", 29.5735), ("tsp", 4.929)) if k in theirs), None)
        theirs = {}
        if each and 0.3 < each < 1.6: found["g"] = 1 / each
    if unit in GENERIC and unit not in ("serving", "portion", "small", "extra large"): add(noun(food["name"]), one)
    elif unit not in NOT_COUNTED: add(noun(food["name"]) if unit == "piece" and noun(food["name"]) in ANY else one_of(unit), one)
    elif food["basis"] == "ml":
        # "2 beers" are two of the usual pour.
        if unit == "fl oz" and food["kind"] != "r": add(noun(food["name"]), food["metric"])
    else:
        own = noun(food["name"])
        generic = next((theirs[k] for k in (own, "medium", "fruit", "item", "large", "small") if k in theirs), None)
        if generic: add(own, generic)
        elif "piece" in theirs and own in ANY: add(own, theirs["piece"])
    if unit in ("cup", "tbsp", "tsp"): add(unit, one)
    if len(food["name"].split()) and found and next(iter(found)) in theirs or any(s in theirs for s in SIZES):
        for size in ("small", "medium", "large", "extra large"):
            if size in theirs: add(size, theirs[size])
    for name, grams in theirs.items():
        if name not in SIZES and name not in ("fruit", "item") and len(found) < 7: add(name, grams)
    # Nobody means a whole turkey breast or a whole pie by one.
    for name in ("breast", "pie", "lasagna", "roast", "leg", "shank", "cake"):
        if found.get(name, 0) > 700: del found[name]
    # USDA's "piece" of these is a melon ball, and the packet is ramen's seasoning.
    if found.get("cantaloupe", 99) < 20: found["cantaloupe"] = 552
    if found.get("watermelon", 99) < 20: del found["watermelon"]
    if food["name"] == "Ramen, dry": found["packet"] = 85
    if food["name"] == "Potatoes": found.update(potato=213, small=170, medium=213, large=369)
    if "g" in found: found.move_to_end("g")
    return [(n, v) for n, v in found.items() if n not in ("oz", "ml", "fl oz")]


def usual(food, measures):
    """The amount shown for a search without a number: oz for meat, fl oz for drinks, one of a restaurant's items, and grams for the rest."""
    # A restaurant's bagel in ounces is weighed like any other.
    if food["kind"] == "r" and not (food["unit"] == "oz" and food["basis"] == "g"): return food["amount"], food["unit"], food["metric"]
    if food["basis"] == "ml":
        weight = dict(measures).get("g")
        if food["unit"] in ("tbsp", "tsp"):
            if not weight: return food["amount"], food["unit"], food["metric"]
            grams = max(1, round(food["metric"] / weight))
            return grams, "g", grams * weight
        if food["unit"] == "fl oz": return food["amount"], food["unit"], food["metric"]
        return round(food["metric"] / 29.5735 * 2) / 2 or 0.5, "fl oz", food["metric"]
    grams = food["metric"]
    if is_meat(food["name"], food["unit"]):
        ounces = max(1, round(grams / OZ))
        return ounces, "oz", ounces * OZ
    grams = max(1, round(grams))
    return grams, "g", grams


# MARK: Building

def main(folder, output, report=None):
    csv.field_size_limit(10 ** 9)
    usda = load_usda(folder)
    index = collections.defaultdict(list)
    for food in usda.values():
        found = set(words(food["name"].replace("NFS", "")))
        index[frozenset(found - LOOSE)].append((food, found))
    fixes = {r[0]: r for r in rows("fixes.txt")}
    renames, brands = dict(r[:2] for r in rows("rename.txt")), {r[0]: r[1:] for r in rows("brands.txt")}
    with open(os.path.join(HERE, "..", "verified.tsv"), encoding="utf-8") as f: verified = {l.split("\t")[0] for l in f if l[0] != "#"}
    with open(os.path.join(HERE, "..", "restaurant_additions.tsv"), encoding="utf-8") as f: verified |= {l.split("\t")[0] for l in f if l[0] != "#"}
    log = collections.defaultdict(list)

    source, groceries = {}, {}
    with open(f"{folder}/on/opennutrition_foods.tsv", encoding="utf-8") as f:
        for r in csv.DictReader(f, delimiter="\t"):
            if r["type"] != "grocery": source[r["id"]] = r
            elif r["id"] in brands: groceries[r["id"]] = r

    # `../build.py` makes this one, with the names, order and picks people see, so it is what gets merged into.
    head, foods = [], []
    with open(os.path.join(HERE, "..", "base.tsv"), encoding="utf-8") as f:
        for line in f:
            if line[0] in "#!@": head.append(line.rstrip("\n")); continue
            p = line.rstrip("\n").split("\t")
            scale = 100 / float(p[8])
            foods.append({"id": p[0], "name": p[1], "brand": p[2], "size": p[3], "kind": p[4], "sources": int(p[5]), "amount": float(p[6]), "unit": p[7],
                          "metric": float(p[8]), "basis": p[9], "kcal": float(p[10]) * scale,
                          "n": {k: float(v) * scale for k, v in zip(KEYS, p[11].split(" ")) if v != "-"}, "aliases": [a for a in p[13].split("|") if a], "matches": [], "check": ""})

    for food in foods:
        raw = source.get(food["id"])
        # Checked by hand against the restaurant or USDA already, so those numbers stay.
        if food["id"] in verified:
            food["check"], food["sources"] = "checked", 5
            if food["kind"] == "r": continue
            raw = None
        if raw:
            # The serving before it was rounded to ounces, which says what one is.
            serving = json.loads(raw["serving"] or "{}")
            common, metric = serving.get("common") or {}, serving.get("metric") or {}
            if metric.get("quantity") and common.get("quantity") and singular(common["unit"]) not in ("inch",) and food["kind"] != "r":
                food["amount"], food["unit"] = common["quantity"], singular(common["unit"])
                if food["unit"] != "fl oz" and not (food["unit"] == "oz" and metric["unit"] == "ml"): food["metric"], food["basis"] = metric["quantity"], metric["unit"]
                elif food["unit"] == "oz": food["unit"] = "fl oz"
            # Before scaling, so nothing is lost to rounding.
            n = json.loads(raw["nutrition_100g"])
            food["kcal"] = n["calories"]
            food["n"] = {**food["n"], **{k: n[v] for k, v in MACROS if n.get(v) is not None}}
        if food["id"] in renames: food["name"] = renames[food["id"]]
        if food["kind"] == "r": continue
        if food["id"].startswith("usda-"):
            food["matches"], food["check"] = [usda[food["id"][5:]]] if food["id"][5:] in usda else [], "usda"
            continue
        if food["id"] in fixes and food["id"] not in verified:
            theirs = usda[fixes[food["id"]][1]]
            assert set(words(food["name"])) & set(words(fixes[food["id"]][2])), (food["name"], fixes[food["id"]])
            log["fixed"].append(f'{food["name"]}: {food["kcal"]:.0f} to {theirs["kcal"]:.0f} per 100 g (USDA {theirs["id"]}, {theirs["name"]})')
            food.update(kcal=theirs["kcal"], n=dict(theirs["n"]), matches=[theirs], check="usda", sources=5)
            continue
        linked = [usda[str(s["id"])] for s in json.loads(raw["source"] or "[]") if str(s.get("id")) in usda and "USDA" in s.get("database", "")] if raw else []
        food["matches"] = matching(food["name"], food["kcal"], index, linked)
        if food["matches"]:
            food["check"] = food["check"] or "agrees"
            food["sources"] = min(5, food["sources"] + 1)

    ids = {f["id"]: f for f in foods}
    known = {frozenset(words(f["name"])): f for f in foods if f["kind"] != "r"}
    names = {a for f in foods if f["kind"] != "r" for a in f["aliases"]}
    for fdc, name, others in rows("adds.txt"):
        theirs, key = usda[fdc], frozenset(words(name))
        aliases = sorted({" ".join(words(o)) for o in others.split("|") if o})
        same = known.get(key) or known.get(key - {"raw"}) or known.get(key | {"raw"})
        # "Milk chocolate" isn't chocolate milk.
        if same and not is_near(theirs["kcal"], same["kcal"], 0.5) and words(name) != words(same["name"]): same = None
        if "usda-" + fdc in ids: same = ids["usda-" + fdc]; aliases = sorted({*aliases, " ".join(words(name))})
        if same:
            # Already there. USDA still says what its portions weigh when the two agree.
            if theirs not in same["matches"] and is_near(theirs["kcal"], same["kcal"], 0.25): same["matches"].append(theirs)
            if is_near(theirs["kcal"], same["kcal"]): same["check"] = same["check"] or "agrees"
            same["aliases"] = sorted(set(same["aliases"]) | set(aliases))
            log["already listed"].append(f'{name} ({same["name"]})')
            continue
        measures = portions(theirs)
        drink = bool(re.match(r"\d* ?fl oz", " ".join(t for _, t, _ in theirs["portions"]))) or "fl oz" in measures
        if drink and "cup" in measures or "fl oz" in measures and not is_meat(name, ""):
            each = measures.get("fl oz") or measures["cup"] / 8
            amount, unit, metric = 8 if theirs["kcal"] < 100 else 4 if theirs["kcal"] < 200 else 1.5, "fl oz", None
            food = {"amount": amount, "unit": unit, "metric": round(amount * 29.5735, 2), "basis": "ml", "scale": each / 29.5735}
        else:
            unit = next((u for u in list(measures) if u not in ("tsp", "small", "large", "extra large", "mini")), None)
            unspecified = next((g for _, t, g in theirs["portions"] if t == "Quantity not specified" and g > 0), None)
            grams = unspecified or measures.get(unit) or 100
            food = {"amount": 1, "unit": "serving", "metric": grams, "basis": "g", "scale": 1}
            if unit and not unspecified: food["unit"] = unit
        scale = food.pop("scale")
        food.update({"id": "usda-" + fdc, "name": name, "brand": "", "size": "", "kind": "u", "sources": 5, "kcal": theirs["kcal"] * scale,
                     "n": {k: v * scale for k, v in theirs["n"].items()}, "aliases": aliases, "matches": [theirs], "check": "usda"})
        foods.append(food); known[key] = food
        log["added from USDA"].append(f'{name} ({theirs["name"]})')

    for key, (name, *one) in brands.items():
        food = {"id": key, "name": name, "brand": "", "size": "", "kind": "e", "sources": 1, "aliases": [], "matches": [], "check": "label"}
        count = float(one[1]) if one else None
        if key.startswith("usda-"):
            theirs = usda[key[5:]]
            food.update(kcal=theirs["kcal"], n=dict(theirs["n"]), kind="u", basis="g", metric=float(one[2]), check="usda", sources=5)
        else:
            raw = groceries[key]
            n, metric = json.loads(raw["nutrition_100g"]), json.loads(raw["serving"])["metric"]
            food.update(kcal=n["calories"], n={k: n[v] for k, v in MACROS if n.get(v) is not None}, basis=metric["unit"], metric=metric["quantity"])
        food.update(amount=count or food["metric"], unit=one[0] if one else food["basis"])
        if "atorade" in name: food.update(basis="ml", metric=600)
        foods.append(food)
        log["added brands"].append(name)

    lines = []
    for food in foods:
        measures = units(food)
        amount, unit, metric = usual(food, measures)
        scale = metric / 100
        # Food can't weigh less than its own protein, carbs and fat, so that weight is wrong and can't be used to weigh it.
        if food["kind"] == "r" and food["basis"] == "g" and sum(food["n"].get(k, 0) for k in KEYS[:3]) > 110:
            food["check"], measures = "bad weight", []
        counted = food["unit"] if food["check"] == "bad weight" else measures[0][0] if measures and measures[0][0] not in ("g", "cup", "tbsp", "tsp", "small", "medium", "large", "extra large") else ""
        n = food["n"]
        sheet = [food["id"], food["name"], food["brand"], food["size"], food["kind"], str(food["sources"]), number(amount), unit, number(metric), food["basis"],
                 number(food["kcal"] * scale), " ".join(number(n[k] * scale) if k in n else "-" for k in KEYS), " ".join(words(food["name"])), "|".join(food["aliases"]),
                 counted, "|".join(f"{u}={number(g)}" for u, g in measures), food["check"]]
        assert not any("\t" in x or "\n" in x for x in sheet), sheet
        lines.append("\t".join(sheet))
    # The app and the server compare this to know which list is newer. `publish.sh` raises it.
    with open(os.path.join(HERE, "..", "version.txt"), encoding="utf-8") as f: head.insert(0, "#v " + f.read().strip())
    with open(output, "w", encoding="utf-8") as f: f.write("\n".join(head + lines) + "\n")
    print(len(lines), "foods,", {k: len(v) for k, v in log.items()}, dict(collections.Counter(f["check"] or "unchecked" for f in foods)), f"{os.path.getsize(output) / 1e6:.1f} MB")
    if report:
        with open(report, "w", encoding="utf-8") as f:
            for k, v in log.items(): f.write(f"## {k} ({len(v)})\n" + "\n".join(v) + "\n\n")


if __name__ == "__main__": main(*sys.argv[1:])
