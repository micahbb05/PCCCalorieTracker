// Runs against the Firestore emulator: `npm test`.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import http from "node:http";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import admin from "firebase-admin";
import express from "express";

if (!admin.apps.length) admin.initializeApp({ projectId: "demo-ai-jobs" });
const { cleanFood, createSubmitFoods } = await import("../lib/foodQueue.js");
const { publishedFoodList } = await import("../lib/foodList.js");
const db = admin.firestore();
const bar = { name: "Test Peanut Crunch Bar", brand: "Testco", amount: 1, unit: "bar", calories: 210,
  nutrients: { g_protein: 10, g_carbs: 24, g_fat: 8, junk: 4 }, proof: "barcode", barcode: "012345678905" };
const nightly = join(import.meta.dirname, "../../scripts/common_foods/nightly.py");
const run = (...args) => execFileSync("python3", [nightly, ...args], { encoding: "utf8" });
const listed = () => {
  run("list");
  return JSON.parse(readFileSync(join(nightly, "../review/foods.json"), "utf8"));
};
const decide = (decisions) => {
  const path = join(mkdtempSync(join(tmpdir(), "foods-")), "decisions.json");
  writeFileSync(path, JSON.stringify({ decisions }));
  return path;
};
let server, url;

const send = async (foods, who = "person-0123456789", check = "valid") => {
  const answer = await fetch(url, { method: "POST", body: JSON.stringify({ foods }),
    headers: { "Content-Type": "application/json", "X-Firebase-AppCheck": check, "X-Client-Instance-Id": who } });
  return { status: answer.status, ...(await answer.json()) };
};

before(async () => {
  for (const name of ["foodQueue", "foodAdditions", "foodReviews", "foodList", "foodListParts"]) await db.recursiveDelete(db.collection(name));
  const app = express();
  app.use(express.json());
  app.all("/", createSubmitFoods({ verifyIdentity: async (req) => req.get("X-Firebase-AppCheck") === "valid"
    ? { ok: true, identity: { identityHash: req.get("X-Client-Instance-Id"), clientInstanceId: req.get("X-Client-Instance-Id") } }
    : { ok: false, status: 401, error: "Missing App Check token." } }));
  server = http.createServer(app);
  await new Promise((done) => server.listen(0, done));
  url = `http://127.0.0.1:${server.address().port}/`;
});
after(async () => { server.close(); await db.terminate(); });

test("only foods others could look for are kept", () => {
  assert.deepEqual(cleanFood(bar).nutrients, { g_protein: 10, g_carbs: 24, g_fat: 8 });
  assert.equal(cleanFood({ ...bar, proof: "typed" }).barcode, null);
  assert.equal(cleanFood({ ...bar, name: "Bar\n\t<b>`$(x)`" }).name, "Bar b (x)");
  for (const bad of [null, { ...bar, name: "Manual Entry" }, { ...bar, name: "me@example.com bar" }, { ...bar, name: "Call 5551234567" },
    { ...bar, name: "x".repeat(200) }, { ...bar, calories: 0 }, { ...bar, calories: 40 }, { ...bar, nutrients: {} }, { ...bar, proof: "ai" }]) {
    assert.equal(cleanFood(bad), null, JSON.stringify(bad));
  }
});

test("a sent food waits once, and tells only how many people agree", async () => {
  assert.equal((await send([bar], undefined, "wrong")).status, 401);
  assert.equal((await send([])).status, 400);
  assert.deepEqual(await send([bar, { name: "x" }]), { status: 200, accepted: 1 });
  await send([bar]);
  await send([bar], "person-9876543210");
  const all = await db.collection("foodQueue").get();
  assert.equal(all.size, 1);
  assert.equal(all.docs[0].get("senders").length, 2);
  assert.ok(!JSON.stringify(all.docs[0].data()).includes("person-"));
});

test("a day's foods are limited", async () => {
  const many = Array.from({ length: 40 }, () => ({ name: "x" }));
  for (let n = 0; n < 5; n++) assert.equal((await send(many, "person-too-many-foods")).status, 200);
  assert.equal((await send(many, "person-too-many-foods")).status, 429);
});

test("the nightly review adds a food to the published list, and can take it out", async () => {
  await send([{ ...bar, name: "Moms Secret Bake", proof: "typed" }]);
  const { foods } = listed();
  assert.equal(foods.length, 2);
  assert.equal(foods[0].people, 2);
  const [good, other] = foods;
  const food = { name: "Testco Peanut Crunch Bar", kind: "packaged", amount: 1, unit: "bar", grams: 50, calories: 210,
    nutrients: { g_protein: 10, g_carbs: 24, g_fat: 8 } };
  const add = { ids: [good.id], decision: "add", reason: "On the maker's site", source: "https://example.com", food };

  const wrong = spawnSync("python3", [nightly, "apply", decide([{ ...add, food: { ...food, calories: 900 } },
    { ...add, ids: [other.id], food: { ...food, name: "Broccoli", grams: 5 } }])], { encoding: "utf8" });
  assert.equal(wrong.status, 1);
  assert.match(wrong.stderr, /900 calories don't fit[\s\S]*many calories for its weight/);
  assert.equal((await db.collection("foodAdditions").get()).size, 0);

  const decisions = decide([add, { ids: [other.id], decision: "hold", reason: "Only one person" }]);
  assert.match(run("check", decisions), /can be applied: 1 added, 0 rejected, 1 held/);
  assert.equal(await publishedFoodList(), undefined);
  run("apply", decisions);
  const list = await publishedFoodList();
  assert.match(list.text.toString(), /\nuser-\w+\tTestco Peanut Crunch Bar\t\t\tp\t1\t1\tbar\t50\tg\t210\t10 24 8 [- ]+\ttestco peanut crunch bar\t\tbar\tbar=50\tuser\n/);
  assert.equal(listed().waiting, 0);

  // Sent by someone else, a held food is looked at again.
  await send([{ ...bar, name: "Moms Secret Bake", proof: "typed" }], "person-9876543210");
  const again = listed().foods;
  assert.deepEqual([again.length, again[0].id], [1, other.id]);
  const place = { ids: [other.id], decision: "add", reason: "On its menu", source: "https://example.com/menu",
    food: { name: "Secret Bake", brand: "Testy's Diner", kind: "restaurant", amount: 1, unit: "bake", calories: 210, nutrients: food.nutrients } };
  run("apply", decide([place]));
  const second = (await publishedFoodList(list)).text.toString();
  assert.match(second, /\n!Testy's Diner\ttesty diner\tuser\n/);
  assert.match(second, /Testco Peanut Crunch Bar[\s\S]*|Secret Bake\tTesty's Diner.*bad weight/);

  const ids = [...second.matchAll(/\n(user-\w+)\t/g)].map((m) => m[1]);
  assert.equal(ids.length, 2);
  run("remove", ...ids);
  const last = await publishedFoodList();
  assert.ok(last.version > list.version);
  assert.doesNotMatch(last.text.toString(), /\nuser-|\tuser\n/);
  assert.equal(last.text.toString().split("\n").length, list.text.toString().split("\n").length - 1);
});

test("listed foods are checked against a source, and foods it adds itself start unverified", async () => {
  const line = async (id) => (await publishedFoodList()).text.toString().split("\n").find((l) => l.startsWith(`${id}\t`));
  const batch = () => {
    run("unverified", "40");
    return JSON.parse(readFileSync(join(nightly, "../review/unverified.json"), "utf8")).foods;
  };
  const foods = batch();
  assert.equal(foods.length, 40);
  assert.equal(new Set(foods.filter((f) => f.brand).map((f) => f.brand)).size, 1);

  // The same numbers only mark it. What the source leaves out is kept.
  const [same, wrong, unknown] = foods.filter((f) => f.grams && f.nutrients.g_fat !== undefined && f.unit === "g");
  const { g_protein, g_carbs, g_fat } = same.nutrients;
  const old = await line(same.id), food = { amount: same.amount, unit: same.unit, calories: same.calories, nutrients: { g_protein, g_carbs, g_fat } };
  const verify = { id: same.id, decision: "verify", reason: "USDA agrees", source: "https://fdc.nal.usda.gov", food };
  const fixed = { ...verify, id: wrong.id, food: { amount: 50, unit: "g", calories: 210, nutrients: { g_protein: 10, g_carbs: 24, g_fat: 8 } } };
  const own = { decision: "add", reason: "Sold everywhere, and missing", source: "https://example.com",
    food: { ...fixed.food, name: "Testco Lone Wafer", kind: "packaged", amount: 1, unit: "wafer", grams: 50 } };
  const said = run("apply", decide([verify, fixed, own, { id: unknown.id, decision: "unsure", reason: "No source" }]));
  assert.match(said, /1 added, 0 rejected, 0 held, 1 verified, 1 corrected \(unverified\), 1 unsure/);
  assert.equal(await line(same.id), `${old}\tverified`);
  const changed = (await line(wrong.id)).split("\t");
  assert.deepEqual([changed[1], ...changed.slice(6, 11), changed[17]], [wrong.name, "50", "g", "50", "g", "210", undefined]);
  const correction = db.doc(`foodReviews/${wrong.id}`);
  assert.equal((await correction.get()).data().result, "corrected");
  assert.match(changed[11], /^10 24 8 [- ]+$/);

  const added = (await publishedFoodList()).text.toString().match(/\n(user-\w+)\tTestco Lone Wafer.*/);
  assert.doesNotMatch(added[0], /verified/);
  assert.match(run("find", "testco wafer"), /Testco Lone Wafer.*not verified/);
  const early = spawnSync("python3", [nightly, "apply", decide([{ ...verify, id: added[1], food: own.food }])], { encoding: "utf8" });
  assert.match(early.stderr, /only be verified another night/);
  const next = batch().map((f) => f.id);
  for (const id of [same.id, wrong.id, unknown.id, added[1]]) assert.ok(!next.includes(id));

  // Copies are refused, and close ones need a reason.
  const refused = (...foods) => spawnSync("python3", [nightly, "check", decide(foods)], { encoding: "utf8" }).stderr;
  assert.match(refused(fixed), /corrected today/);
  const named = (name, more = {}) => ({ ...own, ...more, food: { ...own.food, name } });
  assert.match(refused(named("Lone Wafers, Testco")), /already in the list as user-/);
  assert.match(refused(named("Testco Lone Wafer Original")), new RegExp(`different_from.*${added[1]}`));
  assert.equal(refused(named("Testco Lone Wafer Original", { different_from: { [added[1]]: "Another recipe, by its label" } })), "");
  assert.match(refused(named("Zyx Mint Puffs"), named("Zyx Mint Puffs Snack")), /Decision 2 .*may already be in the list/);

  await db.doc(`foodAdditions/${added[1]}`).update({ day: "2026-01-01" });
  assert.ok(batch().some((f) => f.id === added[1]));
  run("apply", decide([{ ...verify, id: added[1], food: own.food }]));
  assert.match(await line(added[1]), /\tverified$/);

  run("restore", same.id);
  assert.equal(await line(same.id), old);
  // Publishing the whole list again keeps what was reviewed.
  const file = join(mkdtempSync(join(tmpdir(), "foods-")), "list.tsv");
  writeFileSync(file, readFileSync(join(nightly, "../../../Calorie Tracker/Canopy/CommonFoods.tsv")));
  const version = readFileSync(join(nightly, "../version.txt"));
  try { run("publish", file); } finally { writeFileSync(join(nightly, "../version.txt"), version); }
  assert.equal(await line(wrong.id), changed.join("\t"));
  await correction.update({ day: "2026-01-01" });
  assert.match(run("apply", decide([fixed])), /1 verified, 0 corrected/);
  assert.match(await line(wrong.id), /\tverified$/);
  assert.match(await line(added[1]), /\tverified$/);
  assert.equal(await line(same.id), old);
});
