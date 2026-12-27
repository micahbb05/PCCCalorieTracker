"""Builds the foods bundled with the app.

    python3 build.py <opennutrition_foods.tsv> <usda.json> <output.tsv>

Everyday, prepared and restaurant foods come from OpenNutrition (https://www.opennutrition.app, ODbL).
Groceries are left out. usda.tsv fills in cooked foods and corrects a few, using USDA FoodData Central values
saved in usda.json. picks.txt puts the right foods first for common words, and drop.txt lists what to leave out.
"""
import collections, csv, json, os, re, sys, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
STOP = {"a", "an", "the", "of", "with", "and", "some", "my", "in", "on", "for", "or", "plain", "fresh", "n"}
# In the order the app reads them. Vitamins and minerals are only estimates for foods without a source.
MACROS = [("g_protein", "protein"), ("g_carbs", "carbohydrates"), ("g_fat", "total_fat"), ("g_saturated_fat", "saturated_fats"),
          ("g_trans_fat", "trans_fats"), ("g_fiber", "dietary_fiber"), ("g_sugar", "total_sugars"), ("g_added_sugar", "added_sugars"),
          ("mg_sodium", "sodium"), ("mg_cholesterol", "cholesterol")]
MICROS = [("mg_potassium", "potassium"), ("mg_calcium", "calcium"), ("mg_iron", "iron"), ("mg_vitamin_c", "vitamin_c"),
          ("mcg_vitamin_a", "vitamin_a"), ("mcg_vitamin_d", "vitamin_d")]
# Words the descriptions capitalize that aren't names.
PLAIN = {"shake", "club", "garden", "mix", "bowl", "combo", "platter", "salad", "sandwich", "kid's", "mac", "cheeseburger"}
KEYS = [k for k, _ in MACROS + MICROS]
BRANDS = {"Chipotle Mexican Grill": "Chipotle", "Domino's Pizza": "Domino's", "Popeyes Louisiana Kitchen": "Popeyes", "Panera Bread": "Panera",
          "Jersey Mike's Subs": "Jersey Mike's", "Chili's Grill & Bar": "Chili's", "In-N-Out Burger": "In-N-Out", "Sonic Drive-In": "Sonic",
          "The Cheesecake Factory": "Cheesecake Factory", "Tropical Smoothie Cafe": "Tropical Smoothie Cafe"}
ALIASES = {"McDonald's": ["mcdonalds", "mcd", "mc donalds"], "Chick-fil-A": ["chick fil a", "chickfila", "chickfil a", "chick fila"],
           "Dunkin'": ["dunkin", "dunkin donuts"], "Dairy Queen": ["dairy queen", "dq"], "Burger King": ["burger king", "bk"],
           "KFC": ["kfc", "kentucky fried chicken"], "TGI Fridays": ["tgi fridays", "tgif"], "Outback Steakhouse": ["outback steakhouse", "outback"],
           "Panera": ["panera bread", "panera"], "Jamba": ["jamba juice", "jamba"], "Blue Bottle Coffee": ["blue bottle coffee", "blue bottle"],
           "Chipotle": ["chipotle"], "Cheesecake Factory": ["cheesecake factory"], "In-N-Out": ["in n out burger", "in n out", "innout"]}
SIZE = re.compile(r"^(.+), ((?:iced )?(?:extra large|small|medium|large|regular|tall|grande|venti|trenta|short|giant|mini|tub|half|whole|cup|bowl|bread bowl|footlong|6 inch|wrap|salad|"
                  r"unwich|single|double|triple|jr\.|little john|kids?|half sandwich|full sandwich|individual|lunch|dinner|\d+ (?:fl )?oz|\d+[- ](?:piece|pieces|count|pc))(?: \([^()]*\))?)$", re.I)


def words(text):
    """The same words as `CommonFoods.words` in the app."""
    text = unicodedata.normalize("NFKD", re.sub("['’‘`®™]", "", text.lower())).encode("ascii", "ignore").decode()
    text = re.sub(r"\bin[ -]n[ -]out\b", "innout", text)
    text = re.sub(r"low[ -]fat", "lowfat", text)
    text = re.sub(r"non[ -]?fat|fat[ -]free", "nonfat", text)
    found = []
    for w in re.findall(r"[a-z0-9]+", text):
        if w in STOP: continue
        # "80/20" is 80% lean.
        if w.isdigit() and found and found[-1].isdigit() and int(w) + int(found[-1]) == 100: continue
        # Chili's is a restaurant, and chili a food.
        if w == "chilis": pass
        elif len(w) > 4 and w.endswith("ies"): w = w[:-3] + "y"
        elif len(w) > 4 and w.endswith("oes"): w = w[:-2]
        elif len(w) > 3 and w.endswith("s") and not w.endswith(("ss", "us")): w = w[:-1]
        found.append(w)
    return found


def lines(name):
    with open(os.path.join(HERE, name), encoding="utf-8") as f:
        return [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]


def is_consistent(n):
    """Whether the calories agree with the protein, fat and carbs."""
    calories = n.get("calories")
    if calories is None or calories > 930: return False
    made = 4 * n.get("protein", 0) + 9 * n.get("total_fat", 0) + 4 * n.get("carbohydrates", 0) + 7 * n.get("ethyl_alcohol", 0)
    low = made - 2.5 * n.get("dietary_fiber", 0) - 3 * n.get("sugar_alcohols", 0)
    return low * 0.85 - 12 <= calories <= made * 1.15 + 12


def number(x):
    return f"{round(x, 2):g}"


def singular(unit):
    unit = unit.lower().strip()
    if unit in ("fl oz", "oz", "hummus", "asparagus", "swiss", "molasses"): return unit
    if unit == "leaves": return "leaf"
    *head, last = unit.split(" ")
    if len(last) > 3 and last.endswith("s") and not last.endswith("ss"):
        last = last[:-2] if last.endswith(("ches", "shes", "xes", "sses")) else last[:-3] + "y" if last.endswith("ies") and last not in ("cookies", "brownies") else last[:-1]
    return " ".join(head + [last])


def sentence_caser(texts):
    """Lowers the words of a name that its descriptions write in lowercase, so "Greek Salad" becomes "Greek salad"."""
    lower, upper = collections.Counter(), collections.Counter()
    for text in texts:
        for m in re.finditer(r"(?<=[a-z,] )([^\W\d_][\w'’-]*)", text):
            (upper if m[1][0].isupper() else lower)[m[1].lower()] += 1

    def convert(name):
        out = []
        for i, w in enumerate(name.split(" ")):
            bare = w.strip("(),").lower()
            keep = bare not in PLAIN and (w[1:] != w[1:].lower() and "-" not in w or upper[bare] > lower[bare] * 1.5)
            out.append(w if keep else w[:1] + w[1:].lower() if i == 0 else w.lower())
        return " ".join(out)
    return convert


def apply_verified_servings(foods):
    """Keep OpenNutrition search IDs and aliases while replacing the entire serving profile."""
    by_id = {food[0]: food for food in foods}
    for line in lines("verified.tsv"):
        key, name, brand, size, amount, unit, metric, kcal, nutrients, source = line.split("\t")
        food = by_id.pop(key, None)
        if not food or food[1:4] != [name, brand, size] or food[6:8] != [amount, unit]:
            raise ValueError(f"Missing, changed or duplicate serving for {key} ({name})")
        values = nutrients.split()
        if (not source or len(values) != len(KEYS) or float(metric) <= 0 or float(kcal) < 0
                or any(float(x) < 0 for x in values if x != "-")):
            raise ValueError(f"Invalid serving for {key} ({name})")
        food[8], food[10], food[11] = metric, kcal, nutrients


def additional_foods():
    """USDA values are per 100 g. The restaurant guides already report one menu serving."""
    for line in lines("usda_additions.tsv"):
        fdc, name, amount, unit, grams, energy, profile, description = line.split("\t")
        scale = float(grams) / 100
        nutrients = [number(float(x) * scale) if x != "-" else "-" for x in profile.split()]
        yield [f"usda-{fdc}", name, "", "", "u", "1", amount, unit, grams, "g",
               number(float(energy) * scale), " ".join(nutrients), " ".join(words(name)), ""]

    for line in lines("restaurant_additions.tsv"):
        key, brand, name, size, amount, unit, grams, kcal, protein, carbs, fat, sat, trans, fiber, sugar, sodium, cholesterol = line.split("\t")
        nutrients = [protein, carbs, fat, sat, trans, fiber, sugar, "-", sodium, cholesterol] + ["-"] * len(MICROS)
        yield [key, name, brand, size, "r", "1", amount, unit, grams, "g",
               kcal, " ".join(nutrients), " ".join(words(name)), ""]


def main(source, usda_path, output):
    csv.field_size_limit(10 ** 9)
    drop = set(lines("drop.txt"))
    usda = [l.split("\t") for l in lines("usda.tsv")]
    values = {str(f["fdcId"]): f for foods in json.load(open(usda_path)).values() for f in foods}
    replaced = {u[0].lower() for u in usda}
    rows, descriptions, dropped = [], [], collections.Counter()
    with open(source, encoding="utf-8") as f:
        for r in csv.DictReader(f, delimiter="\t"):
            if r["type"] == "grocery": continue
            r["n"], r["serving"] = json.loads(r["nutrition_100g"] or "{}"), json.loads(r["serving"] or "{}")
            descriptions.append(r["description"])
            if not is_consistent(r["n"]): dropped["numbers disagree"] += 1
            elif r["type"] != "restaurant" and (r["name"] in drop or r["name"].lower() in replaced): dropped["listed"] += 1
            else: rows.append(r)
    convert = sentence_caser(descriptions)

    out, by_name, seen, brands = [], {}, set(), {}
    for r in rows:
        name, brand, size = " ".join(re.sub("[®™]", "", r["name"]).split()), "", ""
        if r["type"] == "restaurant" and " by " in name:
            name, brand = name.rsplit(" by ", 1)
            brand = BRANDS.get(brand, brand)
            if sized := SIZE.match(name): name, size = sized[1], sized[2]
        common, metric = r["serving"].get("common") or {}, r["serving"].get("metric") or {}
        grams, metric_unit = metric.get("quantity") or 0, metric.get("unit") or "g"
        amount, unit = common.get("quantity") or grams, singular(common.get("unit") or metric_unit)
        if not grams or not amount: continue
        if unit == "oz" and metric_unit == "ml": unit = "fl oz"
        if unit == "fl oz" and metric_unit == "g": metric_unit = "ml"
        if unit == "inch": amount, unit = 1, "sub"
        # An odd weight such as 5.3 oz is easier to change from a whole one.
        if unit in ("oz", "g") and metric_unit == "g" and r["type"] != "restaurant" and "yogurt" not in name.lower():
            if unit == "g" or amount != round(amount * 2) / 2: amount, unit, grams = max(1, round(grams / 28.3495)), "oz", max(1, round(grams / 28.3495)) * 28.3495
        # It is white rice, and the word people look for.
        shown = "White Rice, Cooked" if name == "Rice, Cooked" else name
        if not brand:
            shown = convert(shown)
            labels, lower = json.loads(r["labels"] or "[]"), name.lower()
            w = set(words(shown))
            if "raw" in labels and "raw" not in w and not w & {"egg", "white", "yolk"}: shown += ", raw"
            elif "dry" in labels and not w & {"dry", "dried", "cooked"} and w & {"rice", "pasta", "spaghetti", "penne", "macaroni", "fusilli", "linguine", "rotini", "rigatoni",
                    "fettuccine", "farfalle", "lentil", "bean", "quinoa", "couscou", "couscous", "noodle", "ramen", "oat", "oatmeal", "orzo", "bulgur", "barley", "farro"} \
                    and not w & {"bar", "cookie", "bread", "cake", "flour", "cereal", "flavored", "cracker", "chip"}: shown += ", dry"
        scale = grams / 100
        sourced = len(json.loads(r["source"] or "[]"))
        n = r["n"]
        nutrients = [number(n[k] * scale) if n.get(k) is not None else "" for _, k in MACROS]
        nutrients += [number(n[k] * scale) if sourced and n.get(k) is not None else "" for _, k in MICROS]
        key = (shown.lower(), brand, size.lower())
        if key in seen: continue
        seen.add(key)
        aliases = [] if brand else sorted({" ".join(words(a)) for a in json.loads(r["alternate_names"] or "[]")} - {""})
        food = [r["id"], shown, brand, size[:1].upper() + size[1:], r["type"][0], str(min(sourced, 5)), number(amount), unit, number(grams), metric_unit,
                number(n["calories"] * scale), " ".join(x or "-" for x in nutrients), " ".join(words(shown)), "|".join(aliases)]
        out.append(food)
        if brand: brands[brand] = 1
        else: by_name[r["name"]] = r["id"]
    for name, fdc, amount, unit, grams in usda:
        v, scale = values[fdc], float(grams) / 100
        nutrients = [number(v["nutrientValues"][k] * scale) if k in v["nutrientValues"] else "-" for k in KEYS]
        out.append([f"usda-{fdc}", name, "", "", "u", "5", amount, unit, grams, "ml" if "milk" in name.lower() or name == "Cappuccino" else "g", number(v["calories"] * scale),
                    " ".join(nutrients), " ".join(words(name)), ""])
        by_name["~" + name] = f"usda-{fdc}"

    apply_verified_servings(out)
    ids = {f[0] for f in out}
    for food in additional_foods():
        key, name, brand, size = food[:4]
        signature = (name.lower(), brand, size.lower())
        if key in ids or signature in seen or (not brand and name.lower() in replaced):
            raise ValueError(f"Duplicate food: {key} ({name})")
        nutrients = food[11].split()
        if (len(nutrients) != len(KEYS) or "-" in nutrients[:3]
                or min(float(food[6]), float(food[8])) <= 0 or float(food[10]) < 0
                or any(float(x) < 0 for x in nutrients if x != "-")):
            raise ValueError(f"Invalid nutrient profile: {key} ({name})")
        ids.add(key)
        seen.add(signature)
        if brand: brands[brand] = 1
        else: by_name["~" + name] = key
        out.append(food)

    with open(output, "w", encoding="utf-8") as f:
        f.write("# Contains information from OpenNutrition (https://www.opennutrition.app), made available under the Open Database License (ODbL) 1.0, "
                "and from USDA FoodData Central. Built by scripts/common_foods/build.py.\n")
        for b in sorted(brands):
            f.write("!" + b + "\t" + "|".join(" ".join(words(a)) for a in ALIASES.get(b, [b])) + "\n")
        for l in lines("picks.txt"):
            keys, foods = l.split(":", 1)
            picked = list(dict.fromkeys(by_name[p] for p in foods.strip().split(" | ")))
            assert all(p in ids for p in picked), l
            for k in keys.split(","): f.write("@" + " ".join(words(k)) + "\t" + " ".join(picked) + "\n")
        for food in out:
            assert not any("\t" in x or "\n" in x for x in food), food
            f.write("\t".join(food) + "\n")
    print(len(out), "foods,", dict(dropped), f"{os.path.getsize(output) / 1e6:.1f} MB")


if __name__ == "__main__": main(*sys.argv[1:])
