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
import { access, accountRef, enabled, sandboxEnabled, enforceAccount, type Subscription } from "./aiAccess.js";

const bundle = "Micah.Calorie-Tracker";
export const products = {
  monthly: "Micah.CalorieTracker.pro.monthly",
  yearly: "Micah.CalorieTracker.pro.yearly"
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

const verifiers = new Map<Environment, SignedDataVerifier>();
function apple(env = environment()) {
  const appId = Number(required("APPLE_APP_ID"));
  if (!Number.isSafeInteger(appId) || appId <= 0) throw new Error("Invalid Apple app ID");
  let verifier = verifiers.get(env);
  if (!verifier) {
    verifier = new SignedDataVerifier([readFileSync(join(__dirname, "../certs/AppleRootCA-G3.cer"))], true, env, bundle, appId);
    verifiers.set(env, verifier);
  }
  return verifier;
}

export function accountFor(id: string, env = environment()) {
  const hash = createHash("sha256").update(env + ":" + bundle + ":" + id).digest("hex");
  return env === Environment.SANDBOX ? "sandbox_" + hash : hash;
}

export type AppleIdentity = { id: string; environment: Environment };

const appHeader = "X-Apple-App-Transaction";
/** A signed purchase, sent by apps whose device can't get the app's own receipt. It names the same customer. */
const purchaseHeader = "X-Apple-Transaction";
export const sendsProof = (req: Request) => !!(req.get(appHeader) || req.get(purchaseHeader));

export async function identify(req: Request): Promise<AppleIdentity | undefined> {
  if (!enabled() && !sandboxEnabled()) return undefined;
  const app = req.get(appHeader);
  const signed = app || req.get(purchaseHeader);
  if (!signed || signed.length > 24000) return undefined;
  const environments = new Set<Environment>();
  if (enabled()) environments.add(environment());
  if (sandboxEnabled()) environments.add(Environment.SANDBOX);
  let lastError: unknown;
  for (const env of environments) {
    try {
      if (app) {
        const { appTransactionId } = await apple(env).verifyAndDecodeAppTransaction(signed);
        if (appTransactionId) return { id: appTransactionId, environment: env };
      } else {
        const { appTransactionId, productId } = await apple(env).verifyAndDecodeTransaction(signed);
        if (appTransactionId && productId && Object.values(products).includes(productId)) {
          return { id: appTransactionId, environment: env };
        }
      }
    } catch (error) { lastError = error; }
  }
  if (lastError) throw lastError;
  return undefined;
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
async function refresh(id: string, env = environment()) {
  const ref = accountRef(accountFor(id, env));
  const started = Date.now();
  const client = new AppStoreServerAPIClient(key.value(), required("APPLE_KEY_ID"),
    required("APPLE_ISSUER_ID"), bundle, env);
  const result = await client.getAllSubscriptionStatuses(id);
  if (result.bundleId !== bundle || result.environment !== env) throw new Error("Wrong Apple app");
  const plans: Subscription[] = [];
  for (const group of result.data ?? []) {
    for (const item of group.lastTransactions ?? []) {
      if (!item.signedTransactionInfo || !item.signedRenewalInfo || !item.status) continue;
      const t = await apple(env).verifyAndDecodeTransaction(item.signedTransactionInfo);
      const renewal = await apple(env).verifyAndDecodeRenewalInfo(item.signedRenewalInfo);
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

export function createAccessEndpoint(verify: (req: Request) => Promise<{ok: boolean; status?: number; appleId?: string; appleEnvironment?: Environment}>) {
  return onRequest(options, async (req, res) => {
    res.set("Cache-Control", "no-store");
    if (req.method !== "POST") { res.sendStatus(405); return; }
    const auth = await verify(req);
    if (!auth.ok) { res.sendStatus(auth.status ?? 401); return; }
    if (!auth.appleId) {
      if (!enabled()) res.json({ plan: "open" });
      // The app hides the plans when this check fails. Without Apple's proof there is no account to look up, so
      // answer as for someone new. This grants nothing: AI requests are checked on their own.
      // A refresh means the app knows of a purchase, and must not be told it is gone.
      else if (req.body?.refresh === true) res.sendStatus(401);
      else res.json(access({}));
      return;
    }
    const env = auth.appleEnvironment ?? environment();
    const account = accountFor(auth.appleId, env);
    if (!enforceAccount(account)) { res.json({ plan: "open" }); return; }
    try {
      const ref = accountRef(account);
      let data = (await ref.get()).data() ?? {};
      const due = data.subscription && (Date.now() - data.checkedAt > 3600000 ||
        (data.subscription.active && data.subscription.expiresAt <= Date.now() && data.checkedAt < data.subscription.expiresAt));
      if (req.body?.refresh === true || due) {
        await refresh(auth.appleId, env);
        data = (await ref.get()).data() ?? {};
      }
      res.json({ account, ...access(data) });
    } catch {
      res.status(503).json({ error: "Could not refresh your subscription. Try again." });
    }
  });
}

function notifications(target?: Environment) {
  return onRequest(options, async (req, res) => {
  const env = target ?? environment();
  if (req.method !== "POST") { res.sendStatus(405); return; }
  const signed = req.body?.signedPayload;
  if (typeof signed !== "string" || signed.length > 100000) { res.sendStatus(400); return; }
  try {
    const event = await apple(env).verifyAndDecodeNotification(signed);
    const info = event.data?.signedTransactionInfo;
    if (info) {
      const t = await apple(env).verifyAndDecodeTransaction(info);
      if (t.productId && Object.values(products).includes(t.productId)) {
        if (!t.appTransactionId) { res.sendStatus(422); return; }
        await refresh(t.appTransactionId, env);
      }
    }
    res.sendStatus(200);
  } catch (error) {
    const invalid = error instanceof VerificationException &&
      error.status !== VerificationStatus.RETRYABLE_VERIFICATION_FAILURE;
    res.sendStatus(invalid ? 400 : 503);
  }
  });
}

export const appStoreNotifications = notifications();
export const appStoreSandboxNotifications = notifications(Environment.SANDBOX);
