import admin from "firebase-admin";
import { randomUUID } from "node:crypto";
import type { AIJobOutcome } from "./aiJobs.js";

export const freeUses = 5;
export function enabled() {
  return process.env.AI_SUBSCRIPTIONS_ENABLED === "true";
}
// Sandbox entitlement documents are namespaced; enabling sandbox must not lock existing App Store users.
export function sandboxEnabled() {
  return process.env.AI_SUBSCRIPTIONS_SANDBOX_ENABLED === "true";
}
// Version 1.2 has no way to send Apple's proof or show the plans, so its AI stays free while this is on.
export const oldApp = "old_app";
export function oldAppsFree() {
  return enabled() && process.env.AI_SUBSCRIPTIONS_OLD_APPS_FREE === "true";
}
export function enforceAccount(account: string | undefined | null) {
  if (account === oldApp) return !oldAppsFree() && enabled();
  return enabled() || (sandboxEnabled() && typeof account === "string" && account.startsWith("sandbox_"));
}

export type Subscription = {
  plan: "monthly" | "yearly";
  expiresAt: number;
  trial: boolean;
  renews: boolean;
  active: boolean;
};

type Account = {
  included?: boolean;
  subscription?: Subscription;
  used?: number;
  holds?: Record<string, number>;
};

export function access(account: Account, now = Date.now()) {
  if (account.included === true) return { plan: "included" } as const;
  const sub = account.subscription;
  if (sub?.active && sub.expiresAt > now) {
    return { plan: "subscribed", period: sub.plan, expiresAt: sub.expiresAt,
      trial: sub.trial, renews: sub.renews } as const;
  }
  // An ended plan goes back to the locked screen, not another allocation of free tries.
  return { plan: "free", left: sub ? 0 : Math.max(0, freeUses - (account.used ?? 0)), ended: !!sub } as const;
}

export const accountRef = (id: string) => admin.firestore().collection("aiAccess").doc(id);

type Hold = { account: string; id: string };
type Reservation = { ok: true; hold: Hold | null } | { ok: false; status: number; error: string };

// A reservation never counts as a successful use. A crashed handler cannot block access forever.
export async function reserve(tx: admin.firestore.Transaction, account: string | undefined,
  id: string, automatic: boolean): Promise<Reservation> {
  if (!enforceAccount(account)) return { ok: true, hold: null };
  if (!account) return { ok: false, status: 401, error: "Refresh AI access in Calorie Tracker." };
  const ref = accountRef(account);
  const data = (await tx.get(ref)).data() ?? {};
  const state = access(data);
  if (state.plan !== "free") return { ok: true, hold: null };
  if (automatic || state.left === 0) return { ok: false, status: 402, error: "AI subscription required." };
  const now = Date.now();
  const holds = Object.fromEntries(Object.entries(data.holds ?? {}).filter(([, end]) => Number(end) > now));
  if (!holds[id] && Object.keys(holds).length >= state.left) {
    return { ok: false, status: 429, error: "Wait for your pending AI requests to finish." };
  }
  holds[id] = now + 15 * 60_000;
  tx.set(ref, { holds }, { mergeFields: ["holds"] });
  return { ok: true, hold: { account, id } };
}

export function answered(result: AIJobOutcome) {
  if (result.status < 200 || result.status >= 300 || result.body.error) return false;
  const b = result.body;
  if (b.recipe && typeof b.recipe === "object") {
    const recipe = b.recipe as Record<string, unknown>;
    return typeof recipe.name === "string" && !!recipe.name.trim() &&
      Array.isArray(recipe.ingredients) && recipe.ingredients.length > 0;
  }
  if ("ozByFoodName" in b) return [b.ozByFoodName, b.countByFoodName].some(v =>
    !!v && typeof v === "object" && Object.values(v).some(n => typeof n === "number" && Number.isFinite(n) && n > 0));
  if (Array.isArray(b.items)) return b.items.length > 0 ||
    (typeof b.responseText === "string" && !!b.responseText.trim() && b.responseText.trim() !== "I need a little more context before I can draft foods.");
  if (typeof b.insight === "string") return !!b.insight.trim();
  return false;
}

export async function settle(tx: admin.firestore.Transaction, hold: Hold | null, success: boolean) {
  if (!hold) return;
  const ref = accountRef(hold.account);
  const snap = await tx.get(ref);
  if (!snap.get("holds")?.[hold.id]) {
    if (success) throw new Error("AI reservation expired.");
    return;
  }
  tx.update(ref, {
    [`holds.${hold.id}`]: admin.firestore.FieldValue.delete(),
    ...(success ? { used: admin.firestore.FieldValue.increment(1) } : {})
  });
}

export async function withAccess(account: string | undefined, automatic: boolean,
  run: () => Promise<AIJobOutcome>): Promise<AIJobOutcome> {
  if (!enforceAccount(account)) return run();
  const id = randomUUID();
  const db = admin.firestore();
  const r = await db.runTransaction(tx => reserve(tx, account, id, automatic));
  if (!r.ok) return { status: r.status, body: { error: r.error } };
  let success = false;
  try {
    const result = await run();
    success = answered(result);
    return result;
  } finally {
    if (r.hold) await db.runTransaction(tx => settle(tx, r.hold, success));
  }
}

// Describe returns a short-lived receipt shared by every food in one answer.
// The receipt stores no food text and cannot be redeemed by another Apple account.
export async function describe(account: string | undefined, run: () => Promise<AIJobOutcome>): Promise<AIJobOutcome> {
  if (!enforceAccount(account)) return run();
  if (!account) return { status: 401, body: { error: "Refresh AI access." } };
  const state = access((await accountRef(account).get()).data() ?? {});
  if (state.plan !== "free") return run();
  if (!state.left) return { status: 402, body: { error: "AI subscription required." } };
  const result = await run();
  if (!answered(result)) return result;
  const previewId = randomUUID();
  await admin.firestore().doc("aiDescribe/" + previewId).create({
    account, expireAt: admin.firestore.Timestamp.fromMillis(Date.now() + 30 * 86400000)
  });
  return { ...result, body: { ...result.body, previewId } };
}

export async function logDescription(account: string, previewId: string) {
  const db = admin.firestore();
  const receipt = db.doc("aiDescribe/" + previewId);
  const ref = accountRef(account);
  return db.runTransaction(async tx => {
    const [preview, snap] = await tx.getAll(receipt, ref);
    const data = snap.data() ?? {};
    const state = access(data);
    if (preview.get("account") !== account) return state;
    if (state.plan === "free" && state.left && preview.get("expireAt").toMillis() > Date.now()) {
      const pending = Object.values(data.holds ?? {}).filter(end => Number(end) > Date.now()).length;
      if (pending >= state.left) return null;
      tx.set(ref, { used: admin.firestore.FieldValue.increment(1) }, { merge: true });
      tx.delete(receipt); return { ...state, left: state.left - 1 };
    }
    tx.delete(receipt);
    return state;
  });
}
