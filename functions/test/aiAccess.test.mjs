import assert from "node:assert/strict";
import { after, test } from "node:test";
import admin from "firebase-admin";
import { randomUUID } from "node:crypto";
import { access, accountRef, withAccess, answered } from "../lib/aiAccess.js";
import { products, subscription, identify, accountFor } from "../lib/appleSubscriptions.js";

if (!process.env.FIRESTORE_EMULATOR_HOST) throw new Error("Use the Firestore emulator.");
admin.initializeApp({ projectId: "demo-ai-jobs" });
after(() => admin.app().delete());
process.env.AI_SUBSCRIPTIONS_ENABLED = "true";
process.env.APPLE_APP_ID = "123456";
process.env.APPLE_STORE_ENVIRONMENT = "sandbox";

const t = { productId: products.yearly, appTransactionId: "customer", originalTransactionId: "original",
  expiresDate: 100, offerDiscountType: "FREE_TRIAL" };
const renewal = { originalTransactionId: "original", autoRenewStatus: 1 };
const sub = (status, changes = {}, r = {}) =>
  subscription("customer", status, { ...t, ...changes }, { ...renewal, ...r });
const check = (s, time = 50) => access({ subscription: s }, time);
const success = async () => ({ status: 200, body: { items: ["toast"] } });

test("product identifiers match App Store Connect exactly", () => {
  assert.deepEqual(products, { monthly: "Micah.CalorieTracker.pro.monthly", yearly: "Micah.CalorieTracker.pro.yearly" });
});

test("trial, cancellation, conversion, grace, refund, expiry and included access", () => {
  assert.deepEqual(check(sub(1)), { plan: "subscribed", period: "yearly", expiresAt: 100, trial: true, renews: true });
  assert.equal(check(sub(1, {}, { autoRenewStatus: 0 })).renews, false);
  assert.equal(check(sub(1, { productId: products.monthly, offerDiscountType: undefined })).trial, false);
  assert.equal(check(sub(4, {}, { gracePeriodExpiresDate: 200 }), 150).plan, "subscribed");
  for (const s of [sub(2), sub(3), sub(5), sub(1, { revocationDate: 40 }), sub(1, { isUpgraded: true })]) {
    assert.deepEqual(check(s), { plan: "free", left: 0, ended: true });
  }
  assert.equal(check(sub(1), 100).left, 0);
  assert.equal(access({ included: true, subscription: sub(5) }).plan, "included");
});

test("reject unrelated purchases, forged JWS and missing identity", async () => {
  assert.equal(sub(1, { productId: "something.else" }), undefined);
  assert.equal(sub(1, { appTransactionId: "other" }), undefined);
  assert.equal(sub(1, {}, { originalTransactionId: "other" }), undefined);
  await assert.rejects(identify({ get: () => "fake.fake.fake" }));
  assert.equal((await withAccess(undefined, false, success)).status, 401);
  const sandbox = accountFor("customer");
  process.env.APPLE_STORE_ENVIRONMENT = "production";
  assert.notEqual(accountFor("customer"), sandbox);
  process.env.APPLE_STORE_ENVIRONMENT = "sandbox";
});

test("sandbox-only rollout enforces sandbox users but leaves production access open", async () => {
  const { Environment } = await import("@apple/app-store-server-library");
  const { enforceAccount } = await import("../lib/aiAccess.js");
  const { createAccessEndpoint } = await import("../lib/appleSubscriptions.js");
  const id = randomUUID();
  const sandbox = accountFor(id, Environment.SANDBOX);
  const production = accountFor(id, Environment.PRODUCTION);
  const response = { set() {}, sendStatus(n) { this.code = n; }, status(n) { this.code = n; return this; }, json(body) { this.body = body; } };
  process.env.AI_SUBSCRIPTIONS_ENABLED = "false";
  process.env.AI_SUBSCRIPTIONS_SANDBOX_ENABLED = "true";
  try {
    assert.notEqual(sandbox, production);
    assert.equal(enforceAccount(undefined), false);
    assert.equal(enforceAccount(production), false);
    assert.equal(enforceAccount(sandbox), true);
    const legacy = createAccessEndpoint(async () => ({ ok: true }));
    await legacy({ method: "POST", body: {} }, response);
    assert.equal(response.body.plan, "open");
    const tester = createAccessEndpoint(async () => ({ ok: true, appleId: id, appleEnvironment: Environment.SANDBOX }));
    await tester({ method: "POST", body: {} }, response);
    assert.equal(response.body.left, 5);
    for (let i = 0; i < 5; i++) assert.equal((await withAccess(sandbox, false, success)).status, 200);
    assert.equal((await withAccess(sandbox, false, success)).status, 402);
    assert.equal((await withAccess(production, false, success)).status, 200);
    assert.equal((await withAccess(undefined, false, success)).status, 200);
    assert.equal((await accountRef(production).get()).exists, false);
  } finally {
    process.env.AI_SUBSCRIPTIONS_ENABLED = "true";
    delete process.env.AI_SUBSCRIPTIONS_SANDBOX_ENABLED;
  }
});

test("automatic work, errors, exceptions and empty results do not spend free tries", async () => {
  const id = randomUUID();
  assert.equal((await withAccess(id, true, success)).status, 402);
  await withAccess(id, false, async () => ({ status: 500, body: { error: "offline" } }));
  await withAccess(id, false, async () => ({ status: 200, body: { items: [] } }));
  await assert.rejects(withAccess(id, false, async () => { throw Error("offline"); }));
  assert.equal(access((await accountRef(id).get()).data()).left, 5);
  assert.equal(answered({ status: 200, body: { recipe: { name: "Toast", ingredients: ["bread"] }, items: [] } }), true);
  assert.equal(answered({ status: 200, body: { recipe: {}, items: [] } }), false);
  assert.equal(answered({ status: 200, body: {} }), false);
  assert.equal(answered({ status: 200, body: { items: [], responseText: "   " } }), false);
  assert.equal(answered({ status: 200, body: { items: [], responseText: "I need a little more context before I can draft foods." } }), false);
  assert.equal(answered({ status: 200, body: { ozByFoodName: { toast: 0 } } }), false);
  assert.equal(answered({ status: 200, body: { responseText: "answer", items: [] } }), true);
});

test("five successful uses, concurrent final slot, and server-only included override", async () => {
  const id = randomUUID();
  for (let i = 0; i < 4; i++) assert.equal((await withAccess(id, false, success)).status, 200);
  let release, started;
  const running = new Promise(resolve => { started = resolve; });
  const wait = new Promise(resolve => { release = resolve; });
  const pending = withAccess(id, false, async () => { started(); await wait; return success(); });
  await running;
  assert.equal((await withAccess(id, false, success)).status, 429);
  release();
  await pending;
  assert.equal((await withAccess(id, false, success)).status, 402);
  await accountRef(id).update({ included: true });
  assert.equal((await withAccess(id, true, success)).status, 200);
  assert.equal((await accountRef(id).get()).get("used"), 5);
});

test("V2 notifications reconcile with Apple and a delayed event cannot replay a trial", async context => {
  const { SignedDataVerifier, AppStoreServerAPIClient, Environment } = await import("@apple/app-store-server-library");
  const { appStoreNotifications, createAccessEndpoint } = await import("../lib/appleSubscriptions.js");
  const id = randomUUID();
  const proof = { ...t, appTransactionId: id, expiresDate: Date.now() + 60000 };
  const ref = accountRef(accountFor(id));
  await ref.set({ used: 2 });
  const res = {
    set() {}, sendStatus(status) { this.statusCode = status; },
    status(status) { this.statusCode = status; return this; },
    json(body) { this.body = body; }
  };
  const req = { method: "POST", body: { signedPayload: "invalid" } };
  await appStoreNotifications(req, res);
  assert.equal(res.statusCode, 400);
  process.env.APPLE_IAP_PRIVATE_KEY = "test";
  process.env.APPLE_KEY_ID = "test";
  process.env.APPLE_ISSUER_ID = "test";
  let status = 1;
  const mock = context.mock;
  mock.method(SignedDataVerifier.prototype, "verifyAndDecodeNotification", async () =>
    ({ data: { signedTransactionInfo: "notice" } }));
  mock.method(SignedDataVerifier.prototype, "verifyAndDecodeTransaction", async () => proof);
  mock.method(SignedDataVerifier.prototype, "verifyAndDecodeRenewalInfo", async () => renewal);
  mock.method(AppStoreServerAPIClient.prototype, "getAllSubscriptionStatuses", async customer => {
    assert.equal(customer, id);
    return { bundleId: "Micah.Calorie-Tracker", environment: Environment.SANDBOX,
      data: [{ lastTransactions: [{ status, signedTransactionInfo: "current", signedRenewalInfo: "renewal" }] }] };
  });
  const endpoint = createAccessEndpoint(async () => ({ ok: true, appleId: id }));
  await endpoint({ method: "POST", body: { refresh: true } }, res);
  assert.equal(res.body.trial, true);
  status = 5;
  await appStoreNotifications(req, res);
  assert.equal(res.statusCode, 200);
  await appStoreNotifications(req, res);
  assert.equal(res.statusCode, 200);
  const data = (await ref.get()).data();
  assert.equal(data.used, 2);
  assert.equal(access(data).ended, true);
});

test("Describe previews only count once on log, even for multiple items or concurrent retries", async () => {
  const { describe, logDescription } = await import("../lib/aiAccess.js");
  const id = randomUUID();
  const ref = accountRef(id);
  await ref.set({ used: 4 });
  await describe(id, success); // abandoned
  const { body } = await describe(id, async () => ({ status: 200, body: { items: ["toast", "eggs"] } }));
  assert.ok(body.previewId);
  await logDescription(randomUUID(), body.previewId);
  assert.equal((await ref.get()).get("used"), 4);
  await Promise.all([1,2].map(() => logDescription(id, body.previewId)));
  assert.equal((await ref.get()).get("used"), 5);
  assert.equal((await describe(id, success)).status, 402);
  await ref.update({ included: true });
  assert.equal((await describe(id, success)).body.previewId, undefined);
});
