"""Turns an app export into the daily inputs LearnedBurnEngine sees."""
import json, datetime as dt
import numpy as np
from zoneinfo import ZoneInfo


def digestion(cal, p, c, f):
    kp, kc, kf = p * 4, c * 4, f * 9
    if kp + kc + kf < cal / 2:
        return cal * 0.1
    return min(max(kp * .25 + kc * .075 + kf * .025, cal * .05), cal * .15)


def local_hour(stamp):
    t = dt.datetime.fromisoformat(stamp.replace("Z", "+00:00")).astimezone(ZoneInfo("America/Chicago"))
    return t.hour + t.minute / 60


def load(path):
    d = json.load(open(path))
    days = {x["dayIdentifier"]: x for x in d["days"] if x.get("caloriesConsumed", 0) > 0}
    first, last = min(days), max(days)
    end = dt.date.fromisoformat(d["exportedAt"][:10])
    macros, workouts, overlap, runs = {}, {}, {}, {}
    for m in d["meals"]:
        a = macros.setdefault(m["dayIdentifier"], [0, 0, 0, 0, 0])
        n = m["nutrientValues"]
        for i, k in enumerate(("g_protein", "g_carbs", "g_fat", "mg_sodium")):
            a[i] += n.get(k, 0)
        a[4] += m["calories"]
    for w in d["healthWorkouts"]:
        if w["countsTowardBurned"]:
            k = w["dayIdentifier"]
            workouts[k] = workouts.get(k, 0) + w["calories"]
            overlap[k] = overlap.get(k, 0) + w["overlappingStepCalories"]
    for e in d["exercises"]:
        if e["exerciseType"] == "running":
            k = e["dayIdentifier"]
            runs[k] = runs.get(k, 0) + (e.get("distanceMiles") or 0)
    weigh = {w["dayIdentifier"]: w for w in d["weighIns"]}
    out, day = [], dt.date.fromisoformat(first)
    while day <= dt.date.fromisoformat(last):
        k = day.isoformat()
        x, w = days.get(k), weigh.get(k)
        row = dict(day=k, rest=np.nan, act=np.nan, intake=np.nan, dig=0., carbs=np.nan, sodium=np.nan,
                   lb=np.nan, morning=True, hour=np.nan, weekly=np.nan, saved=np.nan, resid=np.nan)
        if x:
            p, c, f, na, mc = macros.get(k, [0] * 5)
            walk_lb = x.get("weighInPounds") or 142
            over = overlap.get(k, 0) + runs.get(k, 0) * 1.609 * walk_lb * .4536 * .5
            row.update(rest=x["restingCalories"],
                       act=max(x["stepCalories"] - over, 0) + x["healthWorkoutCalories"] + x.get("exerciseCalories", 0),
                       intake=x["caloriesConsumed"], dig=digestion(x["caloriesConsumed"], p, c, f),
                       carbs=c if (4 * p + 4 * c + 9 * f) > .75 * x["caloriesConsumed"] else np.nan,
                       sodium=na, saved=x["caloriesBurned"], weekly=x.get("smartAdjustmentCalories", np.nan))
            # What the saved total implies the formulas gave, to check the rebuilt activity.
            row["resid"] = row["saved"] - row["weekly"] - row["rest"] - row["act"]
            # The saved count wins: the rebuilt one can include a run twice when it was logged by hand and by watch.
            if row["resid"] < 0 and x.get("exerciseCalories", 0) > 0:
                row["act"] = max(row["act"] + row["resid"], 0)
        if w:
            row.update(lb=w["representativePounds"], morning=w["selectionMethod"] == "morningEarliest",
                       hour=local_hour(w["selectedSampleDate"]))
        out.append(row)
        day += dt.timedelta(1)
    D = {k: np.array([r[k] for r in out]) for k in out[0]}
    D["late"] = D["hour"] - 8  # hours after 8am, local
    return D


if __name__ == "__main__":
    import sys
    D = load(sys.argv[1])
    r = D["resid"]; r = r[~np.isnan(r)]
    print("days", len(D["day"]), "food", int((~np.isnan(D["intake"])).sum()), "weigh-ins", int((~np.isnan(D["lb"])).sum()))
    print("rebuilt minus saved formula: median %.0f, p5 %.0f, p95 %.0f" % (np.median(r), *np.percentile(r, [5, 95])))
    print("carb coverage", np.isfinite(D["carbs"]).mean(), "hours UTC", np.nanpercentile(D["hour"], [0, 10, 50, 90, 100]), "non-morning", (~D["morning"]).sum())
    for i in np.where(np.abs(np.nan_to_num(D["resid"])) > 40)[0]:
        print(D["day"][i], round(D["resid"][i]), "act", round(D["act"][i]))
