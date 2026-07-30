import { onRequest, Request } from "firebase-functions/v2/https";
import { logger } from "firebase-functions";
import admin from "firebase-admin";
import { createHash, createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import type { Response } from "express";

if (admin.apps.length === 0) {
  admin.initializeApp();
}

const db = admin.firestore();
const REGION = "us-central1";
const APP_CHECK_HEADER = "X-Firebase-AppCheck";
const MIRROR_USER_HEADER = "X-Mirror-User-Id";
const MIRROR_TIMESTAMP_HEADER = "X-Mirror-Timestamp";
const MIRROR_SIGNATURE_HEADER = "X-Mirror-Signature";
const ACCESS_TOKEN_TTL_SECONDS = 60 * 60;
const REFRESH_TOKEN_TTL_SECONDS = 60 * 60 * 24 * 90;
const AUTH_CODE_TTL_SECONDS = 10 * 60;
const PAIRING_CODE_TTL_SECONDS = 10 * 60;
const HISTORY_WINDOW_DAYS = 90;
const MAX_FOODS_PER_LOG_CALL = 20;
const MAX_QUICK_ADDS_RETURNED = 200;
const MAX_RECIPES_RETURNED = 100;
const FUNCTIONS_BASE_URL = "https://us-central1-calorie-tracker-364e3.cloudfunctions.net";
const MCP_RESOURCE_URL = `${FUNCTIONS_BASE_URL}/chatgptMcp`;
const AUTH_ISSUER_URL = `${FUNCTIONS_BASE_URL}/oauthAuthorize`;

type HttpRequest = Request;
type HttpResponse = Response;

type MirrorUser = {
  mirrorUserId: string;
  mirrorDeviceSecretHash: string;
  chatgptConnected: boolean;
  revokedAt?: admin.firestore.Timestamp;
  createdAt?: admin.firestore.Timestamp;
  updatedAt?: admin.firestore.Timestamp;
};

type AuthorizedChatGPT = {
  mirrorUserId: string;
};

type MealGroup = "breakfast" | "lunch" | "dinner" | "snack";

type MirrorMealEntry = {
  id: string;
  name: string;
  calories: number;
  protein: number;
  nutrientValues: Record<string, number>;
  loggedCount?: number;
  servingAmount?: number;
  servingUnit?: string;
  mealGroup: MealGroup;
  createdAt: string;
  source: "app" | "chatgpt";
  pendingImport?: boolean;
};

type MirrorQuickAddFood = {
  id: string;
  name: string;
  calories: number;
  nutrientValues: Record<string, number>;
  servingAmount: number;
  servingUnit: string;
  createdAt: string;
  lastUsedAt: string;
  source: "app" | "chatgpt";
  pendingImport?: boolean;
};

type MirrorRecipeIngredient = {
  id: string;
  sourceQuickAddID?: string;
  name: string;
  baseCalories: number;
  baseNutrients: Record<string, number>;
  baseServingAmount: number;
  servingUnit: string;
  logMultiplier: number;
};

type MirrorRecipe = {
  id: string;
  name: string;
  ingredients: MirrorRecipeIngredient[];
  servingAmount: number;
  servingUnit: string;
  createdAt: string;
  lastUsedAt: string;
  source: "app" | "chatgpt";
  pendingImport?: boolean;
};

type MirrorWeightLog = {
  dayIdentifier: string;
  representativePounds: number;
  selectedSampleDate: string;
  sampleCount: number;
  selectionMethod: string;
};

function nowIso(): string {
  return new Date().toISOString();
}

function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

function randomToken(bytes = 32): string {
  return randomBytes(bytes).toString("base64url");
}

function htmlEscape(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function trimString(value: unknown, maxLength: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  return trimmed.slice(0, maxLength);
}

function validId(value: unknown): string | null {
  const text = trimString(value, 128);
  if (!text || !/^[A-Za-z0-9_-]{8,128}$/.test(text)) return null;
  return text;
}

function cleanNumber(value: unknown, fallback = 0, min = 0, max = 100000): number {
  const num = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(num)) return fallback;
  return Math.min(Math.max(num, min), max);
}

function cleanInt(value: unknown, fallback = 0, min = 0, max = 100000): number {
  return Math.round(cleanNumber(value, fallback, min, max));
}

function cleanNutrients(value: unknown): Record<string, number> {
  if (!value || typeof value !== "object" || Array.isArray(value)) return {};
  const result: Record<string, number> = {};
  for (const [rawKey, rawValue] of Object.entries(value as Record<string, unknown>)) {
    const key = normalizeNutrientKey(rawKey);
    if (!/^[a-z0-9_]+$/.test(key)) continue;
    result[key] = cleanInt(rawValue, 0, 0, 100000);
  }
  return result;
}

function normalizeNutrientKey(rawKey: string): string {
  const normalized = rawKey
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 64);
  const aliases: Record<string, string> = {
    calorie: "calories",
    kcal: "calories",
    calories_kcal: "calories",
    protein: "g_protein",
    protein_g: "g_protein",
    grams_protein: "g_protein",
    grams_of_protein: "g_protein",
    carb: "g_carbs",
    carbs: "g_carbs",
    carbohydrate: "g_carbs",
    carbohydrates: "g_carbs",
    carb_g: "g_carbs",
    carbs_g: "g_carbs",
    carbohydrate_g: "g_carbs",
    carbohydrates_g: "g_carbs",
    grams_carbs: "g_carbs",
    grams_of_carbs: "g_carbs",
    fat: "g_fat",
    total_fat: "g_fat",
    fat_g: "g_fat",
    total_fat_g: "g_fat",
    grams_fat: "g_fat",
    grams_of_fat: "g_fat",
    fiber: "g_fiber",
    fibre: "g_fiber",
    sugar: "g_sugar",
    sugars: "g_sugar",
    sodium: "mg_sodium",
    sodium_mg: "mg_sodium"
  };
  return aliases[normalized] ?? normalized;
}

function firstMacroValue(item: Record<string, unknown>, keys: string[]): unknown {
  for (const key of keys) {
    if (item[key] !== undefined) return item[key];
  }
  return undefined;
}

function applyMacroAliases(item: Record<string, unknown>, nutrientValues: Record<string, number>) {
  const protein = firstMacroValue(item, ["protein", "protein_g", "proteinGrams", "gramsProtein"]);
  const carbs = firstMacroValue(item, ["carbs", "carbs_g", "carbohydrates", "carbohydrates_g", "carbGrams"]);
  const fat = firstMacroValue(item, ["fat", "fat_g", "totalFat", "total_fat", "fatGrams"]);
  if (protein !== undefined && nutrientValues.g_protein === undefined) {
    nutrientValues.g_protein = cleanInt(protein, 0, 0, 5000);
  }
  if (carbs !== undefined && nutrientValues.g_carbs === undefined) {
    nutrientValues.g_carbs = cleanInt(carbs, 0, 0, 5000);
  }
  if (fat !== undefined && nutrientValues.g_fat === undefined) {
    nutrientValues.g_fat = cleanInt(fat, 0, 0, 5000);
  }
}

function cleanMealGroup(value: unknown): MealGroup {
  return value === "breakfast" || value === "lunch" || value === "dinner" || value === "snack"
    ? value
    : "snack";
}

function cleanIsoDate(value: unknown): string {
  if (typeof value === "string") {
    const parsed = new Date(value);
    if (Number.isFinite(parsed.getTime())) return parsed.toISOString();
  }
  return nowIso();
}

function normalizePairingCode(value: unknown): string {
  return (typeof value === "string" ? value : "")
    .toUpperCase()
    .replace(/[^A-F0-9]/g, "")
    .slice(0, 32);
}

function cleanServingUnit(value: unknown, fallback = "serving"): string {
  return trimString(value, 48)?.toLowerCase() ?? fallback;
}

function toMealEntry(raw: unknown, source: "app" | "chatgpt"): MirrorMealEntry | null {
  if (!raw || typeof raw !== "object") return null;
  const item = raw as Record<string, unknown>;
  const id = validId(item.id) ?? randomToken(12);
  const name = trimString(item.name, 120);
  if (!name) return null;
  const nutrientValues = cleanNutrients(item.nutrientValues ?? item.nutrients);
  applyMacroAliases(item, nutrientValues);
  const calories = cleanInt(item.calories ?? nutrientValues.calories, 0, 0, 20000);
  delete nutrientValues.calories;
  const protein = cleanInt(nutrientValues.g_protein ?? item.protein, nutrientValues.g_protein ?? 0, 0, 5000);
  if (protein > 0) nutrientValues.g_protein = protein;
  const servingAmount = item.servingAmount === undefined ? undefined : cleanNumber(item.servingAmount, 1, 0.01, 100000);
  const servingUnit = item.servingUnit === undefined ? undefined : cleanServingUnit(item.servingUnit);
  const loggedCount = item.loggedCount === undefined ? undefined : cleanInt(item.loggedCount, 0, 2, 1000);
  return {
    id,
    name,
    calories,
    protein,
    nutrientValues,
    ...(loggedCount ? { loggedCount } : {}),
    ...(servingAmount ? { servingAmount } : {}),
    ...(servingUnit ? { servingUnit } : {}),
    mealGroup: cleanMealGroup(item.mealGroup),
    createdAt: cleanIsoDate(item.createdAt),
    source
  };
}

function toQuickAdd(raw: unknown, source: "app" | "chatgpt"): MirrorQuickAddFood | null {
  if (!raw || typeof raw !== "object") return null;
  const item = raw as Record<string, unknown>;
  const id = validId(item.id) ?? randomToken(12);
  const name = trimString(item.name, 120);
  if (!name) return null;
  const nutrientValues = cleanNutrients(item.nutrientValues ?? item.nutrients);
  applyMacroAliases(item, nutrientValues);
  const calories = cleanInt(item.calories ?? nutrientValues.calories, 0, 0, 20000);
  delete nutrientValues.calories;
  return {
    id,
    name,
    calories,
    nutrientValues,
    servingAmount: cleanNumber(item.servingAmount, 1, 0.01, 100000),
    servingUnit: cleanServingUnit(item.servingUnit),
    createdAt: cleanIsoDate(item.createdAt),
    lastUsedAt: cleanIsoDate(item.lastUsedAt ?? item.createdAt),
    source
  };
}

function toRecipeIngredient(raw: unknown): MirrorRecipeIngredient | null {
  if (!raw || typeof raw !== "object") return null;
  const item = raw as Record<string, unknown>;
  const name = trimString(item.name, 120);
  if (!name) return null;
  return {
    id: validId(item.id) ?? randomToken(12),
    ...(validId(item.sourceQuickAddID) ? { sourceQuickAddID: validId(item.sourceQuickAddID)! } : {}),
    name,
    baseCalories: cleanInt(item.baseCalories, 0, 0, 20000),
    baseNutrients: cleanNutrients(item.baseNutrients),
    baseServingAmount: cleanNumber(item.baseServingAmount, 1, 0.01, 100000),
    servingUnit: cleanServingUnit(item.servingUnit),
    logMultiplier: cleanNumber(item.logMultiplier, 1, 0.1, 1000)
  };
}

function toRecipe(raw: unknown, source: "app" | "chatgpt"): MirrorRecipe | null {
  if (!raw || typeof raw !== "object") return null;
  const item = raw as Record<string, unknown>;
  const name = trimString(item.name, 120);
  if (!name) return null;
  const ingredients = Array.isArray(item.ingredients)
    ? item.ingredients.map(toRecipeIngredient).filter((x): x is MirrorRecipeIngredient => x !== null).slice(0, 80)
    : [];
  return {
    id: validId(item.id) ?? randomToken(12),
    name,
    ingredients,
    servingAmount: cleanNumber(item.servingAmount, 1, 0.01, 100000),
    servingUnit: cleanServingUnit(item.servingUnit),
    createdAt: cleanIsoDate(item.createdAt),
    lastUsedAt: cleanIsoDate(item.lastUsedAt ?? item.createdAt),
    source
  };
}

function toWeightLog(raw: unknown): MirrorWeightLog | null {
  if (!raw || typeof raw !== "object") return null;
  const item = raw as Record<string, unknown>;
  const dayIdentifier = trimString(item.dayIdentifier, 16);
  if (!dayIdentifier || !/^\d{8}$/.test(dayIdentifier)) return null;
  return {
    dayIdentifier,
    representativePounds: cleanNumber(item.representativePounds, 0, 1, 2000),
    selectedSampleDate: cleanIsoDate(item.selectedSampleDate),
    sampleCount: cleanInt(item.sampleCount, 1, 1, 1000),
    selectionMethod: trimString(item.selectionMethod, 48) ?? "unknown"
  };
}

function rawBody(req: HttpRequest): string {
  const raw = (req as unknown as { rawBody?: Buffer }).rawBody;
  if (Buffer.isBuffer(raw)) return raw.toString("utf8");
  return typeof req.body === "string" ? req.body : JSON.stringify(req.body ?? {});
}

function bodyParams(req: HttpRequest): Record<string, unknown> {
  if (req.body && typeof req.body === "object" && !Buffer.isBuffer(req.body)) {
    return req.body as Record<string, unknown>;
  }
  const text = rawBody(req);
  if (!text) return {};
  try {
    const parsed = JSON.parse(text);
    if (parsed && typeof parsed === "object") return parsed as Record<string, unknown>;
  } catch {
    // Fall through to form parsing.
  }
  return Object.fromEntries(new URLSearchParams(text).entries());
}

async function verifyAppCheck(req: HttpRequest): Promise<boolean> {
  const token = (req.get(APP_CHECK_HEADER) ?? "").trim();
  if (!token) return false;
  try {
    await admin.appCheck().verifyToken(token);
    return true;
  } catch (error) {
    logger.warn("Rejected mirror request due to invalid App Check token.", { error });
    return false;
  }
}

async function loadMirrorUser(mirrorUserId: string): Promise<{ ref: FirebaseFirestore.DocumentReference; data: MirrorUser } | null> {
  const ref = db.collection("mirrorUsers").doc(mirrorUserId);
  const snap = await ref.get();
  if (!snap.exists) return null;
  return { ref, data: snap.data() as MirrorUser };
}

function verifySignature(secret: string, req: HttpRequest, body: string): boolean {
  const timestamp = (req.get(MIRROR_TIMESTAMP_HEADER) ?? "").trim();
  const signature = (req.get(MIRROR_SIGNATURE_HEADER) ?? "").trim().toLowerCase();
  const timestampMs = Number(timestamp);
  if (!Number.isFinite(timestampMs) || Math.abs(Date.now() - timestampMs) > 5 * 60 * 1000) return false;
  if (!/^[a-f0-9]{64}$/.test(signature)) return false;
  const candidates = new Set([
    req.path,
    req.url.split("?")[0],
    (req as unknown as { originalUrl?: string }).originalUrl?.split("?")[0],
    `/${(req as unknown as { originalUrl?: string }).originalUrl?.split("?")[0]?.split("/").filter(Boolean).pop() ?? ""}`,
    process.env.FUNCTION_TARGET ? `/${process.env.FUNCTION_TARGET}` : ""
  ].filter((value): value is string => typeof value === "string" && value.length > 0));
  return Array.from(candidates).some((path) => {
    const expected = createHmac("sha256", secret)
      .update(`${req.method}\n${path}\n${timestamp}\n${body}`)
      .digest("hex");
    return timingSafeEqual(Buffer.from(signature, "hex"), Buffer.from(expected, "hex"));
  });
}

async function authorizeMirrorDevice(req: HttpRequest, res: HttpResponse): Promise<{ mirrorUserId: string; userRef: FirebaseFirestore.DocumentReference } | null> {
  if (!(await verifyAppCheck(req))) {
    res.status(401).json({ error: "Missing or invalid App Check token." });
    return null;
  }
  const mirrorUserId = validId(req.get(MIRROR_USER_HEADER));
  if (!mirrorUserId) {
    res.status(400).json({ error: `Missing or invalid ${MIRROR_USER_HEADER}.` });
    return null;
  }
  const loaded = await loadMirrorUser(mirrorUserId);
  if (!loaded) {
    res.status(404).json({ error: "Mirror user is not registered." });
    return null;
  }
  const body = rawBody(req);
  if (!verifySignature(loaded.data.mirrorDeviceSecretHash, req, body)) {
    res.status(401).json({ error: "Invalid mirror signature." });
    return null;
  }
  return { mirrorUserId, userRef: loaded.ref };
}

async function authorizeChatGPT(req: HttpRequest): Promise<AuthorizedChatGPT | null> {
  const header = req.get("Authorization") ?? "";
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match) return null;
  const tokenHash = sha256(match[1]);
  const snap = await db.collection("chatgptAccessTokens").doc(tokenHash).get();
  if (!snap.exists) return null;
  const token = snap.data();
  if (!token) return null;
  if (token.expiresAt?.toMillis?.() < Date.now()) return null;
  const mirrorUserId = validId(token.mirrorUserId);
  if (!mirrorUserId) return null;
  const loaded = await loadMirrorUser(mirrorUserId);
  if (!loaded?.data.chatgptConnected || loaded.data.revokedAt) return null;
  return { mirrorUserId };
}

function requirePost(req: HttpRequest, res: HttpResponse): boolean {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed." });
    return false;
  }
  return true;
}

async function writePendingImport(mirrorUserId: string, type: string, payload: unknown): Promise<string> {
  const id = randomToken(12);
  await db.collection("mirrorUsers").doc(mirrorUserId).collection("pendingAppImports").doc(id).set({
    id,
    type,
    payload,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    importedAt: null
  });
  return id;
}

export const mirrorRegister = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  if (!(await verifyAppCheck(req))) {
    res.status(401).json({ error: "Missing or invalid App Check token." });
    return;
  }
  const body = req.body as { mirrorUserId?: unknown; mirrorDeviceSecret?: unknown };
  const mirrorUserId = validId(body.mirrorUserId);
  const mirrorDeviceSecret = trimString(body.mirrorDeviceSecret, 256);
  if (!mirrorUserId || !mirrorDeviceSecret || mirrorDeviceSecret.length < 32) {
    res.status(400).json({ error: "Missing or invalid mirror identity." });
    return;
  }
  const ref = db.collection("mirrorUsers").doc(mirrorUserId);
  const snap = await ref.get();
  await ref.set({
    mirrorUserId,
    mirrorDeviceSecretHash: sha256(mirrorDeviceSecret),
    ...(snap.exists ? {} : { chatgptConnected: false }),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    ...(snap.exists ? {} : { createdAt: admin.firestore.FieldValue.serverTimestamp() })
  }, { merge: true });
  res.status(200).json({ ok: true });
});

export const mirrorSyncSnapshot = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  const auth = await authorizeMirrorDevice(req, res);
  if (!auth) return;
  const body = req.body as {
    mealEntries?: unknown[];
    quickAddFoods?: unknown[];
    recipes?: unknown[];
    weightLogs?: unknown[];
    goals?: unknown;
    generatedAt?: unknown;
  };
  const mealEntries = (Array.isArray(body.mealEntries) ? body.mealEntries : []).map((x) => toMealEntry(x, "app")).filter((x): x is MirrorMealEntry => x !== null);
  const quickAddFoods = (Array.isArray(body.quickAddFoods) ? body.quickAddFoods : []).map((x) => toQuickAdd(x, "app")).filter((x): x is MirrorQuickAddFood => x !== null);
  const recipes = (Array.isArray(body.recipes) ? body.recipes : []).map((x) => toRecipe(x, "app")).filter((x): x is MirrorRecipe => x !== null);
  const weightLogs = (Array.isArray(body.weightLogs) ? body.weightLogs : []).map(toWeightLog).filter((x): x is MirrorWeightLog => x !== null);

  const batch = db.batch();
  const userRef = db.collection("mirrorUsers").doc(auth.mirrorUserId);
  batch.set(userRef, {
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    lastSnapshotAt: admin.firestore.FieldValue.serverTimestamp(),
    goals: body.goals && typeof body.goals === "object" ? body.goals : null,
    snapshotGeneratedAt: cleanIsoDate(body.generatedAt)
  }, { merge: true });
  for (const entry of mealEntries) batch.set(userRef.collection("mealEntries").doc(entry.id), entry, { merge: true });
  for (const food of quickAddFoods) batch.set(userRef.collection("quickAddFoods").doc(food.id), food, { merge: true });
  for (const recipe of recipes) batch.set(userRef.collection("recipes").doc(recipe.id), recipe, { merge: true });
  for (const weight of weightLogs) batch.set(userRef.collection("weightLogs").doc(weight.dayIdentifier), weight, { merge: true });
  await batch.commit();
  res.status(200).json({ ok: true, counts: { mealEntries: mealEntries.length, quickAddFoods: quickAddFoods.length, recipes: recipes.length, weightLogs: weightLogs.length } });
});

export const mirrorCreatePairingCode = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  const auth = await authorizeMirrorDevice(req, res);
  if (!auth) return;
  const code = randomBytes(5).toString("hex").toUpperCase();
  const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + PAIRING_CODE_TTL_SECONDS * 1000);
  await db.collection("chatgptPairingCodes").doc(sha256(code)).set({
    mirrorUserId: auth.mirrorUserId,
    expiresAt,
    consumedAt: null,
    createdAt: admin.firestore.FieldValue.serverTimestamp()
  });
  res.status(200).json({ code, expiresAt: expiresAt.toDate().toISOString() });
});

export const mirrorPendingImports = onRequest({ region: REGION }, async (req, res) => {
  const auth = await authorizeMirrorDevice(req, res);
  if (!auth) return;
  const snap = await db.collection("mirrorUsers").doc(auth.mirrorUserId).collection("pendingAppImports")
    .where("importedAt", "==", null)
    .limit(100)
    .get();
  const imports = snap.docs.map((doc) => doc.data()).sort((lhs, rhs) => {
    const lhsMillis = lhs.createdAt?.toMillis?.() ?? 0;
    const rhsMillis = rhs.createdAt?.toMillis?.() ?? 0;
    return lhsMillis - rhsMillis;
  });
  res.status(200).json({ imports });
});

export const mirrorAckImports = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  const auth = await authorizeMirrorDevice(req, res);
  if (!auth) return;
  const body = req.body as { ids?: unknown[] };
  const ids = (Array.isArray(body.ids) ? body.ids : []).map(validId).filter((id): id is string => id !== null).slice(0, 100);
  const batch = db.batch();
  for (const id of ids) {
    batch.set(db.collection("mirrorUsers").doc(auth.mirrorUserId).collection("pendingAppImports").doc(id), {
      importedAt: admin.firestore.FieldValue.serverTimestamp()
    }, { merge: true });
  }
  await batch.commit();
  res.status(200).json({ ok: true, acked: ids.length });
});

export const mirrorRevokeChatGPT = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  const auth = await authorizeMirrorDevice(req, res);
  if (!auth) return;
  await auth.userRef.set({
    chatgptConnected: false,
    revokedAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp()
  }, { merge: true });
  const tokens = await auth.userRef.collection("chatgptTokens").get();
  const batch = db.batch();
  for (const token of tokens.docs) {
    const data = token.data();
    batch.delete(token.ref);
    batch.delete(db.collection("chatgptAccessTokens").doc(token.id));
    if (typeof data.refreshTokenHash === "string") {
      batch.delete(db.collection("chatgptRefreshTokens").doc(data.refreshTokenHash));
    }
  }
  await batch.commit();
  res.status(200).json({ ok: true });
});

function renderAuthorizePage(params: URLSearchParams, message = ""): string {
  const hidden = ["client_id", "redirect_uri", "state", "response_type", "code_challenge", "code_challenge_method", "scope"]
    .map((key) => `<input type="hidden" name="${key}" value="${htmlEscape(params.get(key) ?? "")}">`)
    .join("");
  return `<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><title>Connect Calorie Tracker</title></head>
  <body style="font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:520px;margin:48px auto;padding:0 20px;line-height:1.45">
  <h1>Connect Calorie Tracker</h1>
  <p>Open Calorie Tracker settings, tap Connect ChatGPT, then enter the pairing code shown there.</p>
  ${message ? `<p style="color:#b00020">${htmlEscape(message)}</p>` : ""}
  <form method="post">
  ${hidden}
  <label>Pairing code<br><input name="pairing_code" autocomplete="one-time-code" style="font-size:20px;padding:10px;width:100%;box-sizing:border-box;text-transform:uppercase"></label>
  <button style="margin-top:16px;font-size:17px;padding:10px 14px">Connect</button>
  </form></body></html>`;
}

function sendOAuthProtectedResourceMetadata(res: HttpResponse) {
  res.status(200).json({
    resource: MCP_RESOURCE_URL,
    authorization_servers: [AUTH_ISSUER_URL],
    scopes_supported: ["food:read", "food:write"],
    resource_documentation: "https://calorie-tracker-364e3.web.app/privacy",
    token_endpoint_auth_methods_supported: ["none"]
  });
}

function sendOAuthAuthorizationServerMetadata(res: HttpResponse) {
  res.status(200).json({
    issuer: AUTH_ISSUER_URL,
    authorization_endpoint: `${FUNCTIONS_BASE_URL}/oauthAuthorize`,
    token_endpoint: `${FUNCTIONS_BASE_URL}/oauthToken`,
    token_endpoint_auth_methods_supported: ["none"],
    code_challenge_methods_supported: ["S256"],
    scopes_supported: ["food:read", "food:write"],
    response_types_supported: ["code"],
    grant_types_supported: ["authorization_code", "refresh_token"]
  });
}

export const oauthAuthorize = onRequest({ region: REGION }, async (req, res) => {
  if (req.method === "GET" && req.path === "/.well-known/oauth-authorization-server") {
    sendOAuthAuthorizationServerMetadata(res);
    return;
  }
  if (req.method === "GET" && req.path === "/.well-known/openid-configuration") {
    sendOAuthAuthorizationServerMetadata(res);
    return;
  }

  const params = new URLSearchParams();
  const source = req.method === "POST" ? bodyParams(req) : req.query as Record<string, unknown>;
  for (const key of ["client_id", "redirect_uri", "state", "response_type", "code_challenge", "code_challenge_method", "scope"]) {
    const value = typeof source[key] === "string" ? source[key] as string : "";
    params.set(key, value);
  }
  if (req.method === "GET") {
    res.status(200).send(renderAuthorizePage(params));
    return;
  }
  if (req.method !== "POST") {
    res.status(405).send("Method not allowed.");
    return;
  }
  const redirectUri = params.get("redirect_uri") ?? "";
  const state = params.get("state") ?? "";
  const pairingCode = normalizePairingCode(bodyParams(req).pairing_code);
  const pairingRef = db.collection("chatgptPairingCodes").doc(sha256(pairingCode));
  const pairingSnap = await pairingRef.get();
  const pairing = pairingSnap.data();
  if (!pairingSnap.exists || !pairing || pairing.consumedAt || pairing.expiresAt.toMillis() < Date.now()) {
    logger.warn("OAuth pairing code rejected.", {
      exists: pairingSnap.exists,
      consumed: Boolean(pairing?.consumedAt),
      expired: pairing?.expiresAt ? pairing.expiresAt.toMillis() < Date.now() : null,
      codeLength: pairingCode.length
    });
    res.status(400).send(renderAuthorizePage(params, "That pairing code is invalid or expired."));
    return;
  }
  const mirrorUserId = pairing.mirrorUserId as string;
  const code = randomToken(24);
  await db.collection("oauthAuthCodes").doc(sha256(code)).set({
    mirrorUserId,
    clientId: params.get("client_id"),
    redirectUri,
    codeChallenge: params.get("code_challenge"),
    expiresAt: admin.firestore.Timestamp.fromMillis(Date.now() + AUTH_CODE_TTL_SECONDS * 1000),
    createdAt: admin.firestore.FieldValue.serverTimestamp()
  });
  await pairingRef.set({ consumedAt: admin.firestore.FieldValue.serverTimestamp() }, { merge: true });
  await db.collection("mirrorUsers").doc(mirrorUserId).set({
    chatgptConnected: true,
    revokedAt: null,
    updatedAt: admin.firestore.FieldValue.serverTimestamp()
  }, { merge: true });
  let redirect: URL;
  try {
    redirect = new URL(redirectUri);
  } catch {
    logger.warn("OAuth authorize rejected invalid redirect URI.", { redirectUri });
    res.status(400).send(renderAuthorizePage(params, "ChatGPT did not provide a valid callback URL."));
    return;
  }
  logger.info("OAuth pairing accepted.", {
    mirrorUserId,
    clientId: params.get("client_id"),
    redirectOrigin: redirect.origin,
    hasCodeChallenge: Boolean(params.get("code_challenge"))
  });
  redirect.searchParams.set("code", code);
  if (state) redirect.searchParams.set("state", state);
  res.redirect(302, redirect.toString());
});

export const oauthToken = onRequest({ region: REGION }, async (req, res) => {
  if (!requirePost(req, res)) return;
  const body = bodyParams(req);
  const grantType = trimString(body.grant_type, 64);
  let mirrorUserId: string | null = null;
  if (grantType === "authorization_code") {
    const code = trimString(body.code, 256);
    if (!code) {
      logger.warn("OAuth token request missing authorization code.");
      res.status(400).json({ error: "invalid_request" });
      return;
    }
    const ref = db.collection("oauthAuthCodes").doc(sha256(code));
    const snap = await ref.get();
    const data = snap.data();
    if (!snap.exists || !data || data.expiresAt.toMillis() < Date.now()) {
      logger.warn("OAuth token authorization code rejected.", {
        exists: snap.exists,
        expired: data?.expiresAt ? data.expiresAt.toMillis() < Date.now() : null
      });
      res.status(400).json({ error: "invalid_grant" });
      return;
    }
    mirrorUserId = data.mirrorUserId as string;
    await ref.delete();
  } else if (grantType === "refresh_token") {
    const refreshToken = trimString(body.refresh_token, 512);
    if (!refreshToken) {
      logger.warn("OAuth refresh request missing refresh token.");
      res.status(400).json({ error: "invalid_request" });
      return;
    }
    const refreshHash = sha256(refreshToken);
    const snap = await db.collection("chatgptRefreshTokens").doc(refreshHash).get();
    const token = snap.data();
    mirrorUserId = token && token.refreshExpiresAt?.toMillis?.() >= Date.now()
      ? validId(token.mirrorUserId)
      : null;
    if (!mirrorUserId) {
      logger.warn("OAuth refresh token rejected.");
      res.status(400).json({ error: "invalid_grant" });
      return;
    }
  } else {
    logger.warn("OAuth token request used unsupported grant type.", { grantType });
    res.status(400).json({ error: "unsupported_grant_type" });
    return;
  }
  const loaded = mirrorUserId ? await loadMirrorUser(mirrorUserId) : null;
  if (!loaded?.data.chatgptConnected || loaded.data.revokedAt) {
    logger.warn("OAuth token request rejected for disconnected mirror user.", { mirrorUserId, grantType });
    res.status(400).json({ error: "invalid_grant" });
    return;
  }
  const accessToken = randomToken(32);
  const refreshToken = randomToken(32);
  const accessTokenHash = sha256(accessToken);
  const refreshTokenHash = sha256(refreshToken);
  const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + ACCESS_TOKEN_TTL_SECONDS * 1000);
  const refreshExpiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + REFRESH_TOKEN_TTL_SECONDS * 1000);
  const tokenRecord = {
    mirrorUserId,
    accessTokenHash,
    refreshTokenHash,
    expiresAt,
    refreshExpiresAt,
    createdAt: admin.firestore.FieldValue.serverTimestamp()
  };
  const batch = db.batch();
  batch.set(db.collection("mirrorUsers").doc(mirrorUserId).collection("chatgptTokens").doc(accessTokenHash), tokenRecord);
  batch.set(db.collection("chatgptAccessTokens").doc(accessTokenHash), tokenRecord);
  batch.set(db.collection("chatgptRefreshTokens").doc(refreshTokenHash), tokenRecord);
  await batch.commit();
  logger.info("OAuth token issued.", { mirrorUserId, grantType });
  res.status(200).json({
    access_token: accessToken,
    token_type: "Bearer",
    expires_in: ACCESS_TOKEN_TTL_SECONDS,
    scope: "food:read food:write",
    refresh_token: refreshToken
  });
});

async function mcpToolList() {
  const nutrientSchema = {
    type: "object",
    description: "Nutrient totals for the logged serving. Use g_protein, g_carbs, and g_fat for macros in grams.",
    properties: {
      g_protein: { type: "number", description: "Protein in grams." },
      g_carbs: { type: "number", description: "Carbohydrates in grams." },
      g_fat: { type: "number", description: "Fat in grams." },
      g_fiber: { type: "number", description: "Fiber in grams." },
      g_sugar: { type: "number", description: "Sugar in grams." },
      mg_sodium: { type: "number", description: "Sodium in milligrams." }
    },
    additionalProperties: { type: "number" }
  };
  const mealEntrySchema = {
    type: "object",
    properties: {
      name: { type: "string" },
      calories: { type: "number" },
      nutrients: nutrientSchema,
      nutrientValues: nutrientSchema,
      protein: { type: "number", description: "Protein in grams. Also include this as nutrientValues.g_protein." },
      carbs: { type: "number", description: "Carbohydrates in grams. Also include this as nutrientValues.g_carbs." },
      fat: { type: "number", description: "Fat in grams. Also include this as nutrientValues.g_fat." },
      servingAmount: { type: "number" },
      servingUnit: { type: "string" },
      mealGroup: { type: "string", enum: ["breakfast", "lunch", "dinner", "snack"] },
      createdAt: { type: "string", description: "ISO-8601 date-time for when the food was eaten." }
    },
    required: ["name", "calories", "servingAmount", "servingUnit", "mealGroup"]
  };
  return [
    {
      name: "log_food",
      description: "Log confirmed food entries to the connected user's Calorie Tracker. Ask the user to confirm calories and macros before calling. Always put macros in nutrientValues using g_protein, g_carbs, and g_fat.",
      inputSchema: {
        type: "object",
        properties: {
          items: { type: "array", items: mealEntrySchema }
        },
        required: ["items"]
      }
    },
    { name: "save_quick_add", description: "Save a confirmed reusable quick-add food. Always put macros in nutrientValues using g_protein, g_carbs, and g_fat.", inputSchema: { type: "object", properties: { food: mealEntrySchema }, required: ["food"] } },
    { name: "save_recipe", description: "Save a confirmed recipe.", inputSchema: { type: "object", properties: { recipe: { type: "object" } }, required: ["recipe"] } },
    { name: "get_history", description: "Read the user's last 90 days of intake, weight, goals, and saved-food context.", inputSchema: { type: "object", properties: {} } },
    { name: "get_quick_adds", description: "Read saved quick-add foods for the connected user.", inputSchema: { type: "object", properties: {} } },
    { name: "get_recipes", description: "Read saved recipes for the connected user.", inputSchema: { type: "object", properties: {} } }
  ];
}

async function callTool(auth: AuthorizedChatGPT, name: string, args: Record<string, unknown>) {
  const userRef = db.collection("mirrorUsers").doc(auth.mirrorUserId);
  if (name === "log_food") {
    const items = (Array.isArray(args.items) ? args.items : [args]).map((x) => toMealEntry(x, "chatgpt")).filter((x): x is MirrorMealEntry => x !== null).slice(0, MAX_FOODS_PER_LOG_CALL);
    if (items.length === 0) throw new Error("No valid food entries were provided.");
    const batch = db.batch();
    for (const item of items) {
      const withPending = { ...item, pendingImport: true };
      batch.set(userRef.collection("mealEntries").doc(item.id), withPending, { merge: true });
      const importId = randomToken(12);
      batch.set(userRef.collection("pendingAppImports").doc(importId), {
        id: importId,
        type: "mealEntry",
        payload: withPending,
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        importedAt: null
      });
    }
    await batch.commit();
    return { ok: true, logged: items };
  }
  if (name === "save_quick_add") {
    const food = toQuickAdd(args.food ?? args, "chatgpt");
    if (!food) throw new Error("No valid quick-add food was provided.");
    const withPending = { ...food, pendingImport: true };
    await userRef.collection("quickAddFoods").doc(food.id).set(withPending, { merge: true });
    const pendingImportId = await writePendingImport(auth.mirrorUserId, "quickAddFood", withPending);
    return { ok: true, food, pendingImportId };
  }
  if (name === "save_recipe") {
    const recipe = toRecipe(args.recipe ?? args, "chatgpt");
    if (!recipe) throw new Error("No valid recipe was provided.");
    const withPending = { ...recipe, pendingImport: true };
    await userRef.collection("recipes").doc(recipe.id).set(withPending, { merge: true });
    const pendingImportId = await writePendingImport(auth.mirrorUserId, "recipe", withPending);
    return { ok: true, recipe, pendingImportId };
  }
  if (name === "get_quick_adds") {
    const snap = await userRef.collection("quickAddFoods").orderBy("lastUsedAt", "desc").limit(MAX_QUICK_ADDS_RETURNED).get();
    return { quickAddFoods: snap.docs.map((doc) => doc.data()) };
  }
  if (name === "get_recipes") {
    const snap = await userRef.collection("recipes").orderBy("lastUsedAt", "desc").limit(MAX_RECIPES_RETURNED).get();
    return { recipes: snap.docs.map((doc) => doc.data()) };
  }
  if (name === "get_history") {
    const cutoff = new Date(Date.now() - HISTORY_WINDOW_DAYS * 24 * 60 * 60 * 1000).toISOString();
    const [userSnap, mealsSnap, weightsSnap, quickSnap] = await Promise.all([
      userRef.get(),
      userRef.collection("mealEntries").where("createdAt", ">=", cutoff).orderBy("createdAt", "desc").limit(1200).get(),
      userRef.collection("weightLogs").orderBy("dayIdentifier", "desc").limit(HISTORY_WINDOW_DAYS + 10).get(),
      userRef.collection("quickAddFoods").orderBy("lastUsedAt", "desc").limit(80).get()
    ]);
    const meals = mealsSnap.docs.map((doc) => doc.data() as MirrorMealEntry);
    const totalsByDay: Record<string, { calories: number; protein: number; nutrientTotals: Record<string, number>; entryCount: number }> = {};
    for (const meal of meals) {
      const day = meal.createdAt.slice(0, 10).replace(/-/g, "");
      const target = totalsByDay[day] ?? { calories: 0, protein: 0, nutrientTotals: {}, entryCount: 0 };
      target.calories += meal.calories;
      target.protein += meal.protein;
      target.entryCount += 1;
      for (const [key, value] of Object.entries(meal.nutrientValues ?? {})) target.nutrientTotals[key] = (target.nutrientTotals[key] ?? 0) + value;
      totalsByDay[day] = target;
    }
    return {
      generatedAt: nowIso(),
      historyWindowDays: HISTORY_WINDOW_DAYS,
      goals: userSnap.data()?.goals ?? null,
      totalsByDay,
      mealEntries: meals,
      weightLogs: weightsSnap.docs.map((doc) => doc.data()),
      quickAddFoods: quickSnap.docs.map((doc) => doc.data())
    };
  }
  throw new Error(`Unknown tool: ${name}`);
}

export const chatgptMcp = onRequest({ region: REGION }, async (req, res) => {
  if (req.method === "GET" && req.path === "/.well-known/oauth-protected-resource") {
    sendOAuthProtectedResourceMetadata(res);
    return;
  }

  const auth = await authorizeChatGPT(req);
  if (!auth) {
    res.set("WWW-Authenticate", `Bearer resource_metadata="${MCP_RESOURCE_URL}/.well-known/oauth-protected-resource", scope="food:read food:write"`);
    res.status(401).json({ error: "Unauthorized." });
    return;
  }
  const request = req.body as { jsonrpc?: string; id?: unknown; method?: string; params?: Record<string, unknown> };
  const id = request?.id ?? null;
  try {
    if (request.method === "initialize") {
      res.status(200).json({
        jsonrpc: "2.0",
        id,
        result: {
          protocolVersion: "2025-06-18",
          capabilities: { tools: {} },
          serverInfo: { name: "Calorie Tracker", version: "1.0.0" },
          instructions: "Use write tools only after the user confirms the exact calories, macros, serving, meal group, and date."
        }
      });
      return;
    }
    if (request.method === "tools/list") {
      res.status(200).json({ jsonrpc: "2.0", id, result: { tools: await mcpToolList() } });
      return;
    }
    if (request.method === "tools/call") {
      const params = request.params ?? {};
      const toolName = trimString(params.name, 80);
      const args = (params.arguments && typeof params.arguments === "object" ? params.arguments : {}) as Record<string, unknown>;
      if (!toolName) throw new Error("Missing tool name.");
      const result = await callTool(auth, toolName, args);
      res.status(200).json({
        jsonrpc: "2.0",
        id,
        result: {
          content: [{ type: "text", text: JSON.stringify(result) }],
          structuredContent: result
        }
      });
      return;
    }
    res.status(200).json({ jsonrpc: "2.0", id, error: { code: -32601, message: "Method not found." } });
  } catch (error) {
    res.status(200).json({
      jsonrpc: "2.0",
      id,
      error: { code: -32000, message: error instanceof Error ? error.message : "Tool call failed." }
    });
  }
});
