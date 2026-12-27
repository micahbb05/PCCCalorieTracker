import { onDocumentWritten } from "firebase-functions/v2/firestore";
import { onRequest } from "firebase-functions/v2/https";
import { logger } from "firebase-functions";
import admin from "firebase-admin";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { gunzipSync, gzipSync } from "node:zlib";

/** The columns the list has. An app that can't read them keeps the list it has. */
export const FOOD_LIST_FORMAT = 2;

type Published = { version: number; parts: number };
/** `older` names the lists still kept, which changes can be worked out from. */
export type FoodList = { version: number; zipped: Buffer; text: Buffer; sha256: string; older?: Published[] };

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

/**
 * How to turn one list into another, for `FoodListChanges` in the app. Each line is either `=120 45`, which keeps
 * 45 lines of the old list from line 120 on, or `+` and a new line. Order and repeated lines come out exactly.
 */
export function foodListChanges(from: string, to: string): string {
  const old = from.split("\n");
  const places = new Map<string, number>();
  old.forEach((line, n) => { if (!places.has(line)) places.set(line, n); });
  const changes: string[] = [];
  let start = 0, count = 0;
  const keep = () => {
    if (count > 0) changes.push(`=${start} ${count}`);
    count = 0;
  };
  for (const line of to.split("\n")) {
    if (count > 0 && old[start + count] === line) { count += 1; continue; }
    keep();
    const place = places.get(line);
    if (place === undefined) changes.push(`+${line}`);
    else { start = place; count = 1; }
  }
  keep();
  return changes.join("\n");
}

/** The whole list, only what changed when `changes` is given, or 204 when the app's is as new. */
export function answerFoodList(
  list: FoodList, query: { version?: unknown; format?: unknown }, acceptsGzip: boolean, changes?: Buffer
): FoodListAnswer {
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
      ...(changes ? { "X-Food-List-Changes-From": String(has) } : {}),
      ...(acceptsGzip ? { "Content-Encoding": "gzip" } : {}),
    },
    body: changes ? (acceptsGzip ? changes : gunzipSync(changes)) : acceptsGzip ? list.zipped : list.text,
  };
}

/** Where `scripts/common_foods/nightly.py` publishes: `foodList/current` names the version, and `foodListParts` hold it. */
export async function publishedFoodList(have?: FoodList): Promise<FoodList | undefined> {
  const db = admin.firestore();
  const current = await db.doc("foodList/current").get();
  if (!current.exists) return undefined;
  const version = current.get("version") as number;
  if (have?.version === version) return have;
  const list = await readParts({ version, parts: current.get("parts") as number });
  if (list.sha256 !== current.get("sha256")) throw new Error("The published food list is damaged.");
  return { ...list, older: (current.get("older") as Published[] | undefined) ?? [] };
}

async function readParts({ version, parts: count }: Published): Promise<FoodList> {
  const db = admin.firestore();
  const parts = await db.getAll(...Array.from({ length: count }, (_, n) => db.doc(`foodListParts/${version}-${n}`)));
  if (parts.some((part) => !part.exists)) throw new Error("Part of a food list is missing.");
  const list = unzipFoodList(Buffer.concat(parts.map((part) => part.get("data") as Buffer)));
  if (list.version !== version) throw new Error("The published food list is damaged.");
  return list;
}

let changesTo = 0;
const changesFrom = new Map<number, Promise<Buffer | undefined>>();

/** What changed since the app's list, zipped. Undefined when that list is gone or the whole one is about as small. */
export async function changesSince(version: number, list: FoodList): Promise<Buffer | undefined> {
  const old = list.older?.find((other) => other.version === version);
  if (!old) return undefined;
  if (changesTo !== list.version) {
    changesTo = list.version;
    changesFrom.clear();
  }
  let changes = changesFrom.get(version);
  if (!changes) {
    changes = readParts(old).then((from) => {
      const zipped = gzipSync(foodListChanges(from.text.toString("utf8"), list.text.toString("utf8")));
      return zipped.length < list.zipped.length / 2 ? zipped : undefined;
    });
    changesFrom.set(version, changes);
  }
  try {
    return await changes;
  } catch (error) {
    // The whole list still works.
    changesFrom.delete(version);
    logger.error("Couldn't work out what changed in the food list", error);
    return undefined;
  }
}

const FRESH_FOR_MS = 60_000;
let loaded: FoodList | undefined;
let checkedAt = 0;

/** `expected` is the version a push named, which may be newer than the list read a moment ago. */
async function newestFoodList(expected: number): Promise<FoodList | undefined> {
  if (loaded && Date.now() - checkedAt < FRESH_FOR_MS && !(expected > loaded.version)) return loaded;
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

export const foodList = onRequest({ region: "us-central1", maxInstances: 5, memory: "512MiB" }, async (req, res) => {
  if (req.method !== "GET") {
    res.status(405).json({ error: "Method not allowed." });
    return;
  }
  try {
    const list = await newestFoodList(Number(req.query.expected ?? 0));
    if (!list) {
      logger.error("No food list has been published.");
      res.status(503).json({ error: "The food list isn't available." });
      return;
    }
    // Versions of the app from before this don't ask for changes, and get the whole list.
    const changes = req.query.changes === "1" ? await changesSince(Number(req.query.version), list) : undefined;
    const answer = answerFoodList(list, req.query, /\bgzip\b/.test(req.get("accept-encoding") ?? ""), changes);
    res.status(answer.status).set(answer.headers);
    if (answer.status === 200) res.end(answer.body);
    else res.end();
  } catch (error) {
    logger.error("Food list failed", error);
    res.status(500).json({ error: "The food list isn't available." });
  }
});

/** Every app that can read this format listens here. The app has the same name in `FoodListPush`. */
export const FOOD_LIST_TOPIC = `food-list-${FOOD_LIST_FORMAT}`;

/** Wakes the app without showing anything. It then asks `foodList` for what changed. */
export function foodListMessage(version: number, now = Date.now()) {
  return {
    topic: FOOD_LIST_TOPIC,
    data: { foodList: String(version) },
    apns: {
      headers: {
        "apns-push-type": "background",
        // Apple requires 5 for a push that shows nothing.
        "apns-priority": "5",
        // A phone that was off gets only the newest, and none after a day: it checks by itself by then.
        "apns-collapse-id": "food-list",
        "apns-expiration": String(Math.floor(now / 1000) + 24 * 60 * 60),
      },
      payload: { aps: { contentAvailable: true } },
    },
  };
}

/** Runs whenever `nightly.py` publishes, whoever started it. A push that fails is made up for by the daily check. */
export const foodListPush = onDocumentWritten({ region: "us-central1", document: "foodList/current" }, async (event) => {
  const before = Number(event.data?.before.get("version") ?? 0);
  const version = Number(event.data?.after.get("version") ?? 0);
  if (!(version > before)) return;
  const id = await admin.messaging().send(foodListMessage(version));
  logger.info("Told apps about a new food list", { version, id });
});
