import {
  AppStoreServerAPIClient, Environment, SignedDataVerifier, Status, VerificationException, VerificationStatus,
  type JWSTransactionDecodedPayload, type JWSRenewalInfoDecodedPayload
} from "@apple/app-store-server-library";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { createHash } from "node:crypto";
import admin from "firebase-admin";
import { defineSecret } from "firebase-functions/params";
import { onRequest, type Request } from "firebase-functions/v2/https";
import { access, accountRef, enabled, type Subscription } from "./aiAccess.js";

const bundle = "Micah.Calorie-Tracker";
export const products = {
  monthly: bundle + ".pro.monthly",
  yearly: bundle + ".pro.yearly"
};
const key = defineSecret("APPLE_IAP_PRIVATE_KEY");
const options = { region: "us-central1", secrets: [key] };

function required(name: string) {
  const value = process.env[name]?.trim();
  if (!value) throw new Error("Missing " + name);
  return value;
}

function environment() {
  const env = required("APPLE_STORE_ENVIRONMENT");
  if (env === "sandbox") return Environment.SANDBOX;
  if (env === "production") return Environment.PRODUCTION;
  throw new Error("Invalid Apple environment");
}

let verifier: SignedDataVerifier | undefined;
function apple() {
  const appId = Number(required("APPLE_APP_ID"));
  if (!Number.isSafeInteger(appId) || appId <= 0) throw new Error("Invalid Apple app ID");
  return verifier ??= new SignedDataVerifier(
    [readFileSync(join(__dirname, "../certs/AppleRootCA-G3.cer"))], true, environment(), bundle, appId
  );
}

export function accountFor(id: string) {
  return createHash("sha256").update(environment() + ":" + bundle + ":" + id).digest("hex");
}

export async function identify(req: Request) {
  if (!enabled()) return undefined;
  const signed = req.get("X-Apple-App-Transaction");
  if (!signed || signed.length > 24000) return undefined;
  const app = await apple().verifyAndDecodeAppTransaction(signed);
  return app.appTransactionId;
}

export function subscription(id: string, status: number, t: JWSTransactionDecodedPayload,
  renewal: JWSRenewalInfoDecodedPayload): Subscription | undefined {
  const plan = t.productId === products.monthly ? "monthly" : t.productId === products.yearly ? "yearly" : null;
  if (!plan || t.appTransactionId !== id || !t.originalTransactionId ||
      t.originalTransactionId !== renewal.originalTransactionId || !t.expiresDate) return;
  const grace = status === Status.BILLING_GRACE_PERIOD;
  return {
    plan,
    active: !t.revocationDate && !t.isUpgraded && (status === Status.ACTIVE || grace),
    expiresAt: grace ? renewal.gracePeriodExpiresDate ?? 0 : t.expiresDate,
    renews: renewal.autoRenewStatus === 1,
    trial: !grace && t.offerDiscountType === "FREE_TRIAL"
  };
}

// Always read current status from Apple. A delayed notification cannot itself reinstate an old purchase.
async function refresh(id: string) {
  const ref = accountRef(accountFor(id));
  const started = Date.now();
  const client = new AppStoreServerAPIClient(key.value(), required("APPLE_KEY_ID"),
    required("APPLE_ISSUER_ID"), bundle, environment());
  const result = await client.getAllSubscriptionStatuses(id);
  if (result.bundleId !== bundle || result.environment !== environment()) throw new Error("Wrong Apple app");
  const plans: Subscription[] = [];
  for (const group of result.data ?? []) {
    for (const item of group.lastTransactions ?? []) {
      if (!item.signedTransactionInfo || !item.signedRenewalInfo || !item.status) continue;
      const t = await apple().verifyAndDecodeTransaction(item.signedTransactionInfo);
      const renewal = await apple().verifyAndDecodeRenewalInfo(item.signedRenewalInfo);
      const plan = subscription(id, item.status, t, renewal);
      if (plan) plans.push(plan);
    }
  }
  const active = (p: Subscription) => Number(p.active && p.expiresAt > started);
  const best = plans.sort((a,b) => active(b) - active(a) || b.expiresAt - a.expiresAt)[0];
  if (!best) {
    if ((await ref.get()).get("subscription")) throw new Error("Missing subscription status");
    return;
  }
  await admin.firestore().runTransaction(async tx => {
    const snap = await tx.get(ref);
    if (snap.get("checkedAt") > started) return;
    tx.set(ref, { checkedAt: started, subscription: best }, { merge: true });
  });
}

export function createAccessEndpoint(verify: (req: Request) => Promise<{ok: boolean; status?: number; appleId?: string}>) {
  return onRequest(options, async (req, res) => {
    res.set("Cache-Control", "no-store");
    if (req.method !== "POST") { res.sendStatus(405); return; }
    const auth = await verify(req);
    if (!auth.ok) { res.sendStatus(auth.status ?? 401); return; }
    if (!enabled()) { res.json({ plan: "open" }); return; }
    if (!auth.appleId) { res.sendStatus(401); return; }
    const account = accountFor(auth.appleId);
    try {
      const ref = accountRef(account);
      let data = (await ref.get()).data() ?? {};
      const due = data.subscription && (Date.now() - data.checkedAt > 3600000 ||
        (data.subscription.active && data.subscription.expiresAt <= Date.now() && data.checkedAt < data.subscription.expiresAt));
      if (req.body?.refresh === true || due) {
        await refresh(auth.appleId);
        data = (await ref.get()).data() ?? {};
      }
      res.json({ account, ...access(data) });
    } catch {
      res.status(503).json({ error: "Could not refresh your subscription. Try again." });
    }
  });
}

export const appStoreNotifications = onRequest(options, async (req, res) => {
  if (req.method !== "POST") { res.sendStatus(405); return; }
  const signed = req.body?.signedPayload;
  if (typeof signed !== "string" || signed.length > 100000) { res.sendStatus(400); return; }
  try {
    const event = await apple().verifyAndDecodeNotification(signed);
    const info = event.data?.signedTransactionInfo;
    if (info) {
      const t = await apple().verifyAndDecodeTransaction(info);
      if (t.productId && Object.values(products).includes(t.productId)) {
        if (!t.appTransactionId) { res.sendStatus(422); return; }
        await refresh(t.appTransactionId);
      }
    }
    res.sendStatus(200);
  } catch (error) {
    const invalid = error instanceof VerificationException &&
      error.status !== VerificationStatus.RETRYABLE_VERIFICATION_FAILURE;
    res.sendStatus(invalid ? 400 : 503);
  }
});
