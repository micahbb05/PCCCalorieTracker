import { onRequest } from "firebase-functions/v2/https";
import { logger } from "firebase-functions";
import admin from "firebase-admin";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { gunzipSync } from "node:zlib";

/** The columns the list has. An app that can't read them keeps the list it has. */
export const FOOD_LIST_FORMAT = 2;

export type FoodList = { version: number; zipped: Buffer; text: Buffer; sha256: string };

/** Reads the list deployed next to the code, which is used only until one is published. */
export function readFoodList(path: string): FoodList {
  return unzipFoodList(readFileSync(path));
}

export function unzipFoodList(zipped: Buffer): FoodList {
  const text = gunzipSync(zipped);
  const version = Number(/^#v (\d+)\n/.exec(text.subarray(0, 40).toString("utf8"))?.[1]);
  if (!Number.isSafeInteger(version)) throw new Error("The food list has no version.");
  return { version, zipped, text, sha256: createHash("sha256").update(text).digest("hex") };
}

export type FoodListAnswer =
  | { status: 200; headers: Record<string, string>; body: Buffer }
  | { status: 204 | 400; headers: Record<string, string> };

/** The whole list, or 204 when the app's is as new. */
export function answerFoodList(list: FoodList, query: { version?: unknown; format?: unknown }, acceptsGzip: boolean): FoodListAnswer {
  const has = Number(query.version ?? 0);
  const format = Number(query.format);
  if (!Number.isFinite(has) || !Number.isInteger(format)) return { status: 400, headers: {} };
  const headers: Record<string, string> = { "X-Food-List-Version": String(list.version), "Cache-Control": "no-store" };
  if (format !== FOOD_LIST_FORMAT || has >= list.version) return { status: 204, headers };
  return {
    status: 200,
    headers: {
      ...headers,
      "Content-Type": "text/tab-separated-values; charset=utf-8",
      "X-Food-List-SHA256": list.sha256,
      ...(acceptsGzip ? { "Content-Encoding": "gzip" } : {}),
    },
    body: acceptsGzip ? list.zipped : list.text,
  };
}

/** Where `scripts/common_foods/nightly.py` publishes: `foodList/current` names the version, and `foodListParts` hold it. */
export async function publishedFoodList(have?: FoodList): Promise<FoodList | undefined> {
  const db = admin.firestore();
  const current = await db.doc("foodList/current").get();
  if (!current.exists) return undefined;
  const version = current.get("version") as number;
  if (have?.version === version) return have;
  const count = current.get("parts") as number;
  const parts = await db.getAll(...Array.from({ length: count }, (_, n) => db.doc(`foodListParts/${version}-${n}`)));
  const list = unzipFoodList(Buffer.concat(parts.map((part) => part.get("data") as Buffer)));
  if (list.version !== version || list.sha256 !== current.get("sha256")) throw new Error("The published food list is damaged.");
  return list;
}

const FRESH_FOR_MS = 60_000;
let loaded: FoodList | undefined;
let checkedAt = 0;

async function newestFoodList(): Promise<FoodList | undefined> {
  if (loaded && Date.now() - checkedAt < FRESH_FOR_MS) return loaded;
  try {
    loaded = (await publishedFoodList(loaded)) ?? loaded;
    checkedAt = Date.now();
  } catch (error) {
    // The list from before still works.
    logger.error("Couldn't read the published food list", error);
  }
  const path = join(__dirname, "..", "food-list", "foods.tsv.gz");
  if (!loaded && existsSync(path)) loaded = readFoodList(path);
  return loaded;
}

export const foodList = onRequest({ region: "us-central1", maxInstances: 5 }, async (req, res) => {
  if (req.method !== "GET") {
    res.status(405).json({ error: "Method not allowed." });
    return;
  }
  try {
    const list = await newestFoodList();
    if (!list) {
      logger.error("No food list has been published.");
      res.status(503).json({ error: "The food list isn't available." });
      return;
    }
    const answer = answerFoodList(list, req.query, /\bgzip\b/.test(req.get("accept-encoding") ?? ""));
    res.status(answer.status).set(answer.headers);
    if (answer.status === 200) res.end(answer.body);
    else res.end();
  } catch (error) {
    logger.error("Food list failed", error);
    res.status(500).json({ error: "The food list isn't available." });
  }
});
