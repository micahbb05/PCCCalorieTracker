import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import admin from "firebase-admin";
import { randomUUID } from "node:crypto";
import { EventEmitter } from "node:events";

// The settings the live server uses, through the real functions the app calls. Only Google, Apple's
// signature check and App Check are stood in for.
if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("Use the Firestore emulator.");
process.env.GCLOUD_PROJECT = "demo-ai-jobs";
Object.assign(process.env, {
  AI_SUBSCRIPTIONS_ENABLED: "true", AI_SUBSCRIPTIONS_SANDBOX_ENABLED: "true", AI_SUBSCRIPTIONS_OLD_APPS_FREE: "true",
  APPLE_STORE_ENVIRONMENT: "production", APPLE_APP_ID: "123456", APPLE_KEY_ID: "test", APPLE_ISSUER_ID: "test",
  APPLE_IAP_PRIVATE_KEY: "test", GEMINI_API_KEY: "test"
});
const app = await import("../lib/index.js");
const { SignedDataVerifier, Environment } = await import("@apple/app-store-server-library");
const { accountRef } = await import("../lib/aiAccess.js");
const { accountFor } = await import("../lib/appleSubscriptions.js");

let geminiCalls = 0;
const realFetch = globalThis.fetch;
before(() => {
  Object.getPrototypeOf(admin.appCheck()).verifyToken = async () => ({ appId: "app" });
  // A proof reads "production:<customer>" or "sandbox:<customer>"; anything else is forged.
  SignedDataVerifier.prototype.verifyAndDecodeAppTransaction = async function (signed) {
    const [env, id] = signed.split(":");
    if (env !== String(this.environment).toLowerCase()) throw new Error("wrong environment");
    return { appTransactionId: id };
  };
  // A signed purchase reads "production:<customer>:<product>".
  SignedDataVerifier.prototype.verifyAndDecodeTransaction = async function (signed) {
    const [env, id, productId] = signed.split(":");
    if (env !== String(this.environment).toLowerCase()) throw new Error("wrong environment");
    return { appTransactionId: id, productId };
  };
  globalThis.fetch = async (url, options) => {
    if (!String(url).includes("generativelanguage")) return realFetch(url, options);
    geminiCalls++;
    const text = JSON.stringify({ items: [{ name: "Toast", calories: 100, protein: 3, carbs: 20, fat: 1,
      servingAmount: 1, servingUnit: "slice", estimatedServings: 1, confidence: "high" }], insight: "Good week.", responseText: "Toast" });
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text }] }, finishReason: "STOP" }] }), { status: 200 });
  };
});
after(async () => { globalThis.fetch = realFetch; await admin.app().delete(); });

function send(name, body, proof, headers = {}) {
  const all = { "x-firebase-appcheck": "ok", "x-client-instance-id": randomUUID().replaceAll("-", ""),
    "content-type": "application/json", ...(proof === undefined ? {} : { "x-apple-app-transaction": proof }), ...headers };
  return new Promise((resolve, reject) => {
    const req = Object.assign(new EventEmitter(), { method: "POST", url: "/", path: "/", query: {}, body, headers: all,
      ip: randomUUID(), socket: {}, rawBody: Buffer.from(JSON.stringify(body)), get: n => all[n.toLowerCase()], header: n => all[n.toLowerCase()] });
    const res = Object.assign(new EventEmitter(), { statusCode: 200, headers: {}, headersSent: false,
      set(k, v) { this.headers[k] = v; return this; }, setHeader(k, v) { this.headers[k] = v; }, getHeader(k) { return this.headers[k]; },
      vary() { return this; }, status(n) { this.statusCode = n; return this; },
      sendStatus(n) { this.statusCode = n; this.end(); }, json(b) { this.body = b; this.end(); }, send(b) { this.body = b; this.end(); },
      end() { this.headersSent = true; resolve({ status: this.statusCode, body: this.body }); this.emit("finish"); } });
    Promise.resolve(app[name](req, res)).catch(reject);
  });
}
const meal = { mealText: "a slice of toast" };
const image = { imageBase64: "aGk=", mimeType: "image/jpeg" };
const v12 = {
  analyzeFoodText: meal,
  analyzeFoodPhoto: image,
  estimatePlatePortions: { ...image, foodNames: ["Toast"] },
  analyzeFoodChat: { messages: [{ role: "user", text: "toast" }] },
  generateWeeklyInsight: { days: [{ date: "2026-12-27" }] }
};
const used = async (id, env = Environment.PRODUCTION) => (await accountRef(accountFor(id, env)).get()).get("used");

test("every AI route version 1.2 uses still reaches the AI without a proof, with no limit", async () => {
  for (const [route, body] of Object.entries(v12)) {
    const before = geminiCalls;
    const result = await send(route, body);
    assert.ok(![401, 402, 403].includes(result.status), `${route} answered ${result.status}`);
    assert.ok(geminiCalls > before, `${route} never reached the AI`);
  }
  for (let i = 0; i < 7; i++) assert.equal((await send("analyzeFoodText", meal)).status, 200);
  assert.equal((await accountRef("old_app").get()).exists, false);
});

test("2.0 from the App Store gets five estimates, then needs a subscription or an unlock", async () => {
  const id = randomUUID(), proof = `production:${id}`;
  const status = await send("aiAccessStatus", {}, proof);
  assert.deepEqual([status.status, status.body.plan, status.body.left], [200, "free", 5]);
  assert.equal(status.body.account, accountFor(id, Environment.PRODUCTION));
  for (let i = 0; i < 5; i++) assert.equal((await send("analyzeFoodText", meal, proof)).status, 200);
  assert.equal(await used(id), 5);
  const before = geminiCalls;
  for (const [route, body] of Object.entries(v12)) assert.equal((await send(route, body, proof)).status, 402, route);
  assert.equal(geminiCalls, before);
  const account = accountRef(status.body.account);
  await account.set({ checkedAt: Date.now(), subscription: { plan: "monthly", expiresAt: Date.now() + 60000, active: true, renews: true, trial: false } }, { merge: true });
  assert.equal((await send("analyzeFoodText", meal, proof)).status, 200);
  await account.set({ subscription: { active: false } }, { merge: true });
  assert.equal((await send("analyzeFoodText", meal, proof)).status, 402);
  await account.set({ included: true }, { merge: true });
  assert.equal((await send("analyzeFoodText", meal, proof)).status, 200);
  assert.equal((await send("aiAccessStatus", {}, proof)).body.plan, "included");
});

test("TestFlight and App Review keep their own separate balance", async () => {
  const id = randomUUID();
  assert.equal((await send("analyzeFoodText", meal, `sandbox:${id}`)).status, 200);
  assert.equal(await used(id, Environment.SANDBOX), 1);
  assert.equal(await used(id), undefined);
});

test("a forged proof and the parts only 2.0 has never pass as version 1.2", async () => {
  const before = geminiCalls;
  for (const [route, body] of Object.entries(v12)) assert.equal((await send(route, body, "forged")).status, 401, route);
  assert.equal((await send("analyzeFoodText", { ...meal, describePreview: true })).status, 401);
  assert.equal((await send("aiAccessStatus", {}, "forged")).status, 401);
  assert.equal((await send("aiDescribeLogged", { previewId: randomUUID() })).status, 401);
  const pass = { deviceId: randomUUID(), secret: randomUUID() + randomUUID() };
  assert.equal((await send("aiJobRegisterDevice", pass)).status, 401);
  assert.equal((await send("aiJobRegisterDevice", pass, `production:${randomUUID()}`)).status, 200);
  assert.equal(geminiCalls, before);
});

test("a device that can't get a proof, like App Review's, still sees the plans and gains nothing", async () => {
  const status = await send("aiAccessStatus", { refresh: false });
  assert.deepEqual([status.status, status.body], [200, { plan: "free", left: 5, ended: false }]);
  // The app asks to refresh when it knows of a purchase, which must not be answered as "no subscription".
  assert.equal((await send("aiAccessStatus", { refresh: true })).status, 401);
  const pass = { deviceId: randomUUID(), secret: randomUUID() + randomUUID() };
  assert.equal((await send("aiJobRegisterDevice", pass)).status, 401);
});

test("a signed purchase stands in for a missing app receipt, and a wrong one is refused", async () => {
  const id = randomUUID(), monthly = "Micah.CalorieTracker.pro.monthly";
  const purchase = value => ({ "x-apple-transaction": value });
  const status = await send("aiAccessStatus", {}, undefined, purchase(`sandbox:${id}:${monthly}`));
  assert.equal(status.body.account, accountFor(id, Environment.SANDBOX));
  await accountRef(status.body.account).set({ checkedAt: Date.now(), subscription: { plan: "monthly", expiresAt: Date.now() + 60000, active: true, renews: true, trial: false } });
  assert.equal((await send("aiAccessStatus", {}, undefined, purchase(`sandbox:${id}:${monthly}`))).body.plan, "subscribed");
  const pass = { deviceId: randomUUID(), secret: randomUUID() + randomUUID() };
  assert.equal((await send("aiJobRegisterDevice", pass, undefined, purchase(`sandbox:${id}:${monthly}`))).status, 200);
  const before = geminiCalls;
  for (const wrong of ["forged", `production:${id}:something.else`]) {
    assert.equal((await send("aiAccessStatus", {}, undefined, purchase(wrong))).status, 401);
    // Nor does it pass as version 1.2, which sends nothing.
    assert.equal((await send("analyzeFoodText", meal, undefined, purchase(wrong))).status, 401);
  }
  assert.equal(geminiCalls, before);
});

test("sharing foods never needs a proof", async () => {
  assert.equal((await send("submitFoods", { foods: [] })).status, 400);
});

test("turning the switch off ends free AI on version 1.2", async () => {
  process.env.AI_SUBSCRIPTIONS_OLD_APPS_FREE = "false";
  try {
    for (const [route, body] of Object.entries(v12)) assert.equal((await send(route, body)).status, 401, route);
  } finally { process.env.AI_SUBSCRIPTIONS_OLD_APPS_FREE = "true"; }
});
