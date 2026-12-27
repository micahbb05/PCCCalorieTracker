import { onRequest, type Request } from "firebase-functions/v2/https";
import { logger } from "firebase-functions";
import admin from "firebase-admin";
import { createHash } from "node:crypto";

/** Foods people typed or scanned, waiting for `scripts/common_foods/nightly.py`. Nothing here says who sent one or when they ate it. */
export const FOOD_QUEUE = "foodQueue";
const MOST_AT_ONCE = 40;
const DAILY_LIMIT = 200;
const PROOFS = ["typed", "label", "barcode"] as const;
/** In the order of the food list's columns. */
export const FOOD_NUTRIENTS = [
  "g_protein", "g_carbs", "g_fat", "g_saturated_fat", "g_trans_fat", "g_fiber", "g_sugar", "g_added_sugar", "mg_sodium", "mg_cholesterol",
  "mg_potassium", "mg_calcium", "mg_iron", "mg_vitamin_c", "mcg_vitamin_a", "mcg_vitamin_d"
];

export type QueuedFood = {
  name: string; brand: string; amount: number; unit: string; calories: number;
  nutrients: Record<string, number>; proof: (typeof PROOFS)[number]; barcode: string | null;
};

function text(value: unknown, longest: number): string {
  if (typeof value !== "string") return "";
  const plain = value.normalize("NFKC").replace(/[^\p{L}\p{N}\p{M} .,'’&%()/+\-!®™]/gu, " ").replace(/\s+/g, " ").trim();
  return plain.length > longest ? "" : plain;
}

function number(value: unknown, most: number): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 && value <= most ? Math.round(value * 100) / 100 : null;
}

/** Null for anything that can't be a food others would look for. */
export function cleanFood(raw: unknown): QueuedFood | null {
  if (!raw || typeof raw !== "object") return null;
  const food = raw as Record<string, unknown>;
  // Contact details have no place in a food's name.
  if ([food.name, food.brand].some((v) => typeof v === "string" && /@|https?:|www\.|\d{6,}/i.test(v))) return null;
  const name = text(food.name, 90), unit = text(food.unit, 30).toLowerCase() || "serving";
  const amount = number(food.amount, 10_000), calories = number(food.calories, 10_000);
  const proof = PROOFS.find((p) => p === food.proof);
  if (!/\p{L}{3}/u.test(name) || /^(manual entry|quick add|food|meal|breakfast|lunch|dinner|snack)$/i.test(name)) return null;
  if (!amount || !calories || !proof) return null;
  const nutrients: Record<string, number> = {};
  const sent = (food.nutrients && typeof food.nutrients === "object" ? food.nutrients : {}) as Record<string, unknown>;
  for (const key of FOOD_NUTRIENTS) {
    const value = Object.hasOwn(sent, key) ? number(sent[key], 100_000) : null;
    if (value !== null) nutrients[key] = value;
  }
  const { g_protein: protein = 0, g_carbs: carbs = 0, g_fat: fat = 0, g_fiber: fiber = 0 } = nutrients;
  if (protein + carbs + fat <= 0) return null;
  // Some may not have been typed, so only too much of them is a mistake.
  if (protein * 4 + Math.max(carbs - fiber, 0) * 4 + fat * 9 > calories * 1.25 + 30) return null;
  const barcode = proof === "barcode" && typeof food.barcode === "string" && /^\d{8,14}$/.test(food.barcode) ? food.barcode : null;
  return { name, brand: text(food.brand, 60), amount, unit, calories, nutrients, proof, barcode };
}

const hash = (value: string) => createHash("sha256").update(value).digest("hex");

/** The same food with the same numbers is one entry, however many people send it. */
export function queueID(food: QueuedFood): string {
  const { g_protein: protein, g_carbs: carbs, g_fat: fat } = food.nutrients;
  return hash(JSON.stringify([food.name.toLowerCase(), food.brand.toLowerCase(), food.amount, food.unit, food.calories, protein, carbs, fat])).slice(0, 24);
}

type Identity = { identityHash: string; clientInstanceId: string };
type Dependencies = {
  verifyIdentity: (req: Request) => Promise<{ ok: boolean; status?: number; error?: string; identity?: Identity }>;
};

export function createSubmitFoods({ verifyIdentity }: Dependencies) {
  return onRequest({ region: "us-central1", maxInstances: 5 }, async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ error: "Method not allowed." });
      return;
    }
    try {
      const { ok, identity, status, error } = await verifyIdentity(req);
      if (!ok || !identity) {
        res.status(status ?? 401).json({ error: error ?? "Unauthorized request." });
        return;
      }
      const sent = (req.body as { foods?: unknown } | undefined)?.foods;
      if (!Array.isArray(sent) || sent.length === 0 || sent.length > MOST_AT_ONCE) {
        res.status(400).json({ error: `Send 1 to ${MOST_AT_ONCE} foods.` });
        return;
      }
      const foods = new Map(sent.map(cleanFood).filter((food) => food !== null).map((food) => [queueID(food), food]));
      const db = admin.firestore(), today = new Date().toISOString().slice(0, 10);
      const limit = db.collection("securityRateLimits").doc(`foods_daily_${today}_${identity.identityHash}`);
      const accepted = await db.runTransaction(async (tx) => {
        const refs = [...foods.keys()].map((id) => db.collection(FOOD_QUEUE).doc(id));
        const [used, ...present] = await tx.getAll(limit, ...refs);
        const count = Number(used.get("count") ?? 0) + sent.length;
        if (count > DAILY_LIMIT) return null;
        tx.set(limit, { type: "foods_daily", count });
        present.forEach((doc) => {
          const food = foods.get(doc.id)!;
          // Different for every food, so one person's foods can't be put together. It only tells how many people agree.
          const sender = hash(`${doc.id}:${identity.clientInstanceId}`).slice(0, 16);
          if (!doc.exists) {
            tx.create(doc.ref, { ...food, status: "waiting", senders: [sender], firstDay: today, lastDay: today });
            return;
          }
          const senders = (doc.get("senders") as string[] | undefined) ?? [];
          if (senders.includes(sender) || senders.length >= 50) return;
          // Another person with the same numbers is a reason to look at a held food again.
          const again = doc.get("status") === "held" ? { status: "waiting" } : {};
          tx.update(doc.ref, { senders: [...senders, sender], lastDay: today, ...again });
        });
        return foods.size;
      });
      if (accepted === null) res.status(429).json({ error: "Too many foods today." });
      else res.status(200).json({ accepted });
    } catch (error) {
      logger.error("Food submission failed", error);
      res.status(500).json({ error: "The foods couldn't be saved." });
    }
  });
}
