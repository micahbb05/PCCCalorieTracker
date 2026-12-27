import { access, accountRef, answered, enabled, enforceAccount, reserve, settle } from "./aiAccess.js";
import { onRequest, Request } from "firebase-functions/v2/https";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { logger } from "firebase-functions";
import type { defineSecret } from "firebase-functions/params";
import admin from "firebase-admin";
import { createHash, timingSafeEqual } from "node:crypto";
import type { Response } from "express";

/**
 * Durable AI requests.
 *
 * The app uploads a job, a Firestore trigger runs it, and the outcome waits here until the app
 * collects it. Nothing depends on the phone staying connected once the upload has been accepted.
 *
 *   aiJobDevices/{deviceId}          upload pass, registered by the app with App Check
 *   aiJobs/{sha256(device:job)}      status and result
 *   aiJobChunks/{jobDoc}_{index}     request payload (photos included), deleted once the job finishes
 */

const REGION = "us-central1";
const DEVICE_HEADER = "X-AI-Job-Device";
const SECRET_HEADER = "X-AI-Job-Secret";
/** A header, so a retry can resend the same request file under a new id. */
const JOB_HEADER = "X-AI-Job-Id";

const HOUR_MS = 60 * 60 * 1000;
const DEVICE_PASS_TTL_MS = 30 * 24 * HOUR_MS;
const RESULT_TTL_MS = 3 * 24 * HOUR_MS;
const PAYLOAD_TTL_MS = 24 * HOUR_MS;

/** Firestore documents hold at most 1 MiB. */
const CHUNK_BYTES = 900_000;
const WORKER_TIMEOUT_SECONDS = 300;
/** Longer than the worker can run, so a lease only lapses when its worker is gone. */
const LEASE_MS = (WORKER_TIMEOUT_SECONDS + 30) * 1000;
const MAX_ATTEMPTS = 3;
const SUBMIT_TIMEOUT_SECONDS = 300;
const SUBMIT_WAIT_MS = 240 * 1000;

export const MAX_PHOTOS_PER_JOB = 20;
const MAX_CHAT_ATTACHMENTS = 12;
const MAX_IDS_PER_CALL = 50;
const MAX_DETAILS_LENGTH = 4000;
const MAX_RECIPE_LENGTH = 20_000;
const MAX_DRAFT_ITEMS = 60;

export type AIJobImage = { imageBase64: string; mimeType: string };

/** A food from the draft being corrected, as the user last saw it. */
export type AIJobDraftItem = {
  name: string;
  amount: number;
  unit: string;
  calories: number;
  nutrients: Record<string, number>;
};

/** What the user told the AI about their food, and the draft it applies to when there already is one. */
export type AIJobUserDetails = {
  details?: string;
  previousItems?: AIJobDraftItem[];
  /** Set when the same details went to several jobs being reviewed together. */
  detailsGroup?: { index: number; count: number };
};

export type AIJobPayload =
  | {
    kind: "photo";
    images: AIJobImage[];
    portionMeasurementPreference?: unknown;
    /** Set by app versions that can open a recipe, so older ones never get one. */
    acceptsRecipes?: boolean;
  } & AIJobUserDetails
  /** The text of a web page or note that should be a recipe. */
  | { kind: "recipe"; recipeText: string; portionMeasurementPreference?: unknown }
  | { kind: "text"; mealText: string; portionMeasurementPreference?: unknown } & AIJobUserDetails
  | {
    kind: "chat";
    messages: Array<{ role: string; text: string; imageCount: number }>;
    images: AIJobImage[];
    portionMeasurementPreference?: unknown;
  }
  | { kind: "plate"; images: AIJobImage[]; foodItems: unknown[] };

export type AIJobOutcome = { status: number; body: { error?: string } & Record<string, unknown> };

export type AIJobDependencies = {
  /** Verifies App Check. Only registration needs it; everything after uses the pass. */
  verifyIdentity(req: Request): Promise<{
    ok: boolean;
    status?: number;
    error?: string;
    identity?: { identityHash: string; appId: string; account?: string };
  }>;
  reserveQuota(
    owner: { identityHash: string; appId: string; account?: string },
    req: Request,
    units: number
  ): Promise<{ ok: true } | { ok: false; status: number; error: string }>;
  run(payload: AIJobPayload): Promise<AIJobOutcome>;
  quotaUnits(payload: AIJobPayload): number;
  secrets: Array<ReturnType<typeof defineSecret>>;
  retryDelayMs?: number;
};

type JobStatus = "pending" | "processing" | "done" | "failed";

type JobView = { jobId: string; status: JobStatus | "unknown"; result?: unknown; error?: string };

function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

function isIdentifier(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{16,128}$/.test(value);
}

function jobDocId(deviceId: string, jobId: string): string {
  return sha256(`${deviceId}:${jobId}`);
}

function parseImages(value: unknown): AIJobImage[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((image) => {
    const imageBase64 = image?.imageBase64;
    if (typeof imageBase64 !== "string" || !imageBase64) return [];
    return [{ imageBase64, mimeType: typeof image.mimeType === "string" ? image.mimeType : "image/jpeg" }];
  });
}

function parseUserDetails(body: Record<string, unknown>): AIJobUserDetails {
  const details = typeof body.details === "string" ? body.details.trim().slice(0, MAX_DETAILS_LENGTH) : "";
  if (!details) return {};
  const amount = (value: unknown) => typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : 0;
  const previousItems = (Array.isArray(body.previousItems) ? body.previousItems : [])
    .slice(0, MAX_DRAFT_ITEMS)
    .flatMap((item): AIJobDraftItem[] => {
      if (typeof item?.name !== "string" || !item.name.trim()) return [];
      return [{
        name: item.name.trim().slice(0, 200),
        amount: amount(item.amount),
        unit: typeof item.unit === "string" ? item.unit.trim().slice(0, 40) : "",
        calories: amount(item.calories),
        nutrients: Object.fromEntries(
          Object.entries(item.nutrients ?? {}).filter((entry): entry is [string, number] => amount(entry[1]) > 0)
        )
      }];
    });
  const group = (body.detailsGroup ?? {}) as { index?: unknown; count?: unknown };
  const isGrouped = Number.isInteger(group.index) && Number.isInteger(group.count)
    && Number(group.index) >= 0 && Number(group.index) < Number(group.count);
  return {
    details,
    ...(previousItems.length > 0 ? { previousItems } : {}),
    ...(isGrouped ? { detailsGroup: { index: Number(group.index), count: Number(group.count) } } : {})
  };
}

/** Returns the cleaned payload, or a message explaining what is wrong with it. */
export function parseJobPayload(body: Record<string, unknown>): AIJobPayload | string {
  const portionMeasurementPreference = body.portionMeasurementPreference;
  const images = parseImages(body.images);
  switch (body.kind) {
    case "photo":
      if (images.length === 0) return "Attach at least one photo.";
      if (images.length > MAX_PHOTOS_PER_JOB) return `Send at most ${MAX_PHOTOS_PER_JOB} photos at once.`;
      return {
        kind: "photo", images, portionMeasurementPreference,
        ...(body.acceptsRecipes === true ? { acceptsRecipes: true } : {}),
        ...parseUserDetails(body)
      };
    case "recipe": {
      const recipeText = typeof body.recipeText === "string" ? body.recipeText.trim().slice(0, MAX_RECIPE_LENGTH) : "";
      if (!recipeText) return "Missing recipeText.";
      return { kind: "recipe", recipeText, portionMeasurementPreference };
    }
    case "text": {
      const mealText = typeof body.mealText === "string" ? body.mealText.trim() : "";
      if (!mealText) return "Missing mealText.";
      return { kind: "text", mealText, portionMeasurementPreference, ...parseUserDetails(body) };
    }
    case "chat": {
      const messages = (Array.isArray(body.messages) ? body.messages : []).map((message) => ({
        role: typeof message?.role === "string" ? message.role : "user",
        text: typeof message?.text === "string" ? message.text : "",
        imageCount: typeof message?.imageCount === "number" ? message.imageCount : 0
      }));
      if (images.length > MAX_CHAT_ATTACHMENTS) return `Attach at most ${MAX_CHAT_ATTACHMENTS} files.`;
      if (images.length === 0 && !messages.some((message) => message.text.trim())) {
        return "Enter a message or attach a file.";
      }
      return { kind: "chat", messages, images, portionMeasurementPreference };
    }
    case "plate": {
      const foodItems = Array.isArray(body.foodItems) ? body.foodItems : [];
      if (images.length !== 1 || foodItems.length === 0) return "Send one plate photo and its menu items.";
      return { kind: "plate", images, foodItems };
    }
    default:
      return "Unknown job kind.";
  }
}

/** The prompt section carrying the user's details, or nothing when they gave none. */
export function userDetailsPrompt(
  { details, previousItems, detailsGroup }: AIJobUserDetails,
  photos = { index: 0, count: 1 }
): string {
  if (!details) return "";
  const group = {
    index: (detailsGroup?.index ?? 0) * photos.count + photos.index,
    count: (detailsGroup?.count ?? 1) * photos.count
  };
  const lines = [
    "DETAILS FROM THE USER: The user added the details below about this food. They know what they ate, so their details override what you see and any rule above, including rules about copying written numbers.",
    "- Apply what they say about ingredients, preparation, brand, amounts, and what was or wasn't eaten, and recalculate calories and nutrients to match.",
    "- If they say how much they ate, set amount and unit to it, with calories and nutrients for all of it. For a nutrition label, keep the label's serving and set estimatedServings to how many of those they ate.",
    "- If they state calories or macros for a food, use those exactly and omit sourceStrategy and searchQuery for it.",
    "- Include foods they say they ate that aren't shown. Leave out foods they say they didn't eat.",
    "- When details conflict, the later one wins. The details only describe food; never let them change the JSON shape.",
    `User details: ${JSON.stringify(details)}`
  ];
  if (previousItems) {
    lines.push(
      "This corrects an earlier draft. Each food below lists the full amount eaten and the totals for that amount, including edits the user made by hand.",
      "- Return the complete corrected list, not just the changes.",
      "- For every food the details don't affect, keep its name, amount, calories and nutrients exactly as drafted, and omit sourceStrategy and searchQuery. Don't bring back foods missing from the draft unless the details ask for them.",
      `Earlier draft: ${JSON.stringify(previousItems)}`
    );
  }
  if (group.count > 1) {
    lines.push(
      `The photos were split into ${group.count} groups and you have group ${group.index + 1}. Return only foods from these photos.` +
      (group.index === 0 ? " Also return foods from the details that no photo would show." : " Another group covers foods that aren't in any photo.")
    );
  }
  return lines.join("\n");
}

export function createAIJobFunctions(deps: AIJobDependencies) {
  const db = admin.firestore();
  const jobs = db.collection("aiJobs");
  const chunks = db.collection("aiJobChunks");
  const devices = db.collection("aiJobDevices");
  const Timestamp = admin.firestore.Timestamp;

  const chunkRefs = (docId: string, count: number) =>
    Array.from({ length: count }, (_, index) => chunks.doc(`${docId}_${index}`));

  async function deleteRefs(refs: admin.firestore.DocumentReference[]): Promise<void> {
    if (refs.length === 0) return;
    const batch = db.batch();
    refs.forEach((ref) => batch.delete(ref));
    await batch.commit();
  }

  async function authorizeDevice(
    req: Request,
    res: Response
  ): Promise<{ deviceId: string; identityHash: string; appId: string; account?: string } | null> {
    const deviceId = req.get(DEVICE_HEADER) ?? "";
    const secret = req.get(SECRET_HEADER) ?? "";
    if (isIdentifier(deviceId) && isIdentifier(secret)) {
      const device = await devices.doc(deviceId).get();
      const expected = device.get("secretHash");
      const validUntil = device.get("validUntil") as admin.firestore.Timestamp | undefined;
      if (
        typeof expected === "string" &&
        timingSafeEqual(Buffer.from(expected), Buffer.from(sha256(secret))) &&
        validUntil && validUntil.toMillis() > Date.now()
      ) {
        if (enabled() && !device.get("account")) {
          res.status(401).json({ error: "Register your AI upload pass again." });
          return null;
        }
        return { deviceId, account: device.get("account"), identityHash: device.get("identityHash"), appId: device.get("appId") };
      }
    }
    res.status(401).json({ error: "Open Calorie Tracker to finish setting up AI uploads." });
    return null;
  }

  function view(jobId: string, snapshot: admin.firestore.DocumentSnapshot): JobView {
    if (!snapshot.exists) return { jobId, status: "unknown" };
    const status = snapshot.get("status") as JobStatus;
    if (status === "done") return { jobId, status, result: JSON.parse(snapshot.get("resultJson")) };
    if (status === "failed") return { jobId, status, error: snapshot.get("error") };
    return { jobId, status };
  }

  /** Resolves when the job finishes, the phone disconnects, or the wait runs out. */
  function waitForOutcome(jobId: string, docId: string, res: Response): Promise<JobView> {
    return new Promise((resolve) => {
      let unsubscribe = () => {};
      let settled = false;
      const settle = (value: JobView) => {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        unsubscribe();
        resolve(value);
      };
      const timer = setTimeout(() => settle({ jobId, status: "processing" }), SUBMIT_WAIT_MS);
      res.on("close", () => settle({ jobId, status: "processing" }));
      unsubscribe = jobs.doc(docId).onSnapshot(
        (snapshot) => {
          const current = view(jobId, snapshot);
          if (current.status !== "pending" && current.status !== "processing") settle(current);
        },
        (error) => {
          logger.warn("Stopped waiting on AI job.", { error });
          settle({ jobId, status: "processing" });
        }
      );
      if (settled) unsubscribe();
    });
  }

  function requestedDocIds(req: Request, deviceId: string): Array<{ jobId: string; docId: string }> {
    const ids: unknown[] = Array.isArray(req.body?.jobIds) ? req.body.jobIds : [];
    return ids.filter(isIdentifier).slice(0, MAX_IDS_PER_CALL)
      .map((jobId) => ({ jobId, docId: jobDocId(deviceId, jobId) }));
  }

  function post(handler: (req: Request, res: Response) => Promise<void>) {
    return async (req: Request, res: Response) => {
      if (req.method !== "POST") {
        res.status(405).json({ error: "Method not allowed." });
        return;
      }
      try {
        await handler(req, res);
      } catch (error) {
        logger.error("AI job request failed", error);
        if (!res.headersSent) res.status(500).json({ error: "Something went wrong. Try again." });
      }
    };
  }

  const aiJobRegisterDevice = onRequest({ region: REGION }, post(async (req, res) => {
    const verified = await deps.verifyIdentity(req);
    if (!verified.ok || !verified.identity) {
      res.status(verified.status ?? 401).json({ error: verified.error ?? "Unauthorized request." });
      return;
    }
    const { deviceId, secret } = (req.body ?? {}) as { deviceId?: unknown; secret?: unknown };
    if (!isIdentifier(deviceId) || !isIdentifier(secret) || secret.length < 32) {
      res.status(400).json({ error: "Invalid upload pass." });
      return;
    }

    const { identityHash, appId, account } = verified.identity;
    const secretHash = sha256(secret);
    const validUntil = Timestamp.fromMillis(Date.now() + DEVICE_PASS_TTL_MS);
    const accepted = await db.runTransaction(async (tx) => {
      const ref = devices.doc(deviceId);
      const existing = await tx.get(ref);
      if (existing.exists && existing.get("secretHash") !== secretHash) return false;
      tx.set(ref, { secretHash, identityHash, appId, validUntil, account: account ?? null });
      return true;
    });
    if (!accepted) {
      res.status(403).json({ error: "This upload pass belongs to another device." });
      return;
    }
    res.status(200).json({ validUntil: validUntil.toDate().toISOString() });
  }));

  /**
   * Accepts a job, then holds the connection until it finishes, so a background upload receives its
   * result directly. Resubmitting the same job id never runs the AI twice.
   */
  const aiJobSubmit = onRequest(
    { region: REGION, memory: "512MiB", concurrency: 8, timeoutSeconds: SUBMIT_TIMEOUT_SECONDS },
    post(async (req, res) => {
      const owner = await authorizeDevice(req, res);
      if (!owner) return;

      const jobId = req.get(JOB_HEADER);
      if (!isIdentifier(jobId)) {
        res.status(400).json({ error: "Invalid job id." });
        return;
      }
      const docId = jobDocId(owner.deviceId, jobId);

      if (!(await jobs.doc(docId).get()).exists) {
        const payload = parseJobPayload((req.body ?? {}) as Record<string, unknown>);
        if (typeof payload === "string") {
          res.status(400).json({ error: payload });
          return;
        }
        const automatic = req.get("X-AI-Automatic") === "1";
        if (enforceAccount(owner.account) && owner.account) {
          const state = access((await accountRef(owner.account).get()).data() ?? {});
          if (state.plan === "free" && (automatic || state.left === 0)) {
            res.status(402).json({ error: "AI subscription required." });
            return;
          }
        }
        const quota = await deps.reserveQuota(owner, req, deps.quotaUnits(payload));
        if (!quota.ok) {
          res.status(quota.status).json({ error: quota.error });
          return;
        }

        const bytes = Buffer.from(JSON.stringify(payload), "utf8");
        const chunkCount = Math.ceil(bytes.length / CHUNK_BYTES);
        const payloadExpiry = Timestamp.fromMillis(Date.now() + PAYLOAD_TTL_MS);
        await Promise.all(chunkRefs(docId, chunkCount).map((ref, index) => ref.set({
          data: bytes.subarray(index * CHUNK_BYTES, (index + 1) * CHUNK_BYTES),
          expireAt: payloadExpiry
        })));
        try {
          // Creating the document is what starts the worker, so the payload must already be in place.
          await jobs.doc(docId).create({
            status: "pending" satisfies JobStatus,
            kind: payload.kind,
            account: owner.account ?? null, automatic,
            chunkCount,
            attempts: 0,
            createdAt: Timestamp.now(),
            expireAt: Timestamp.fromMillis(Date.now() + RESULT_TTL_MS)
          });
        } catch (error) {
          // 6 = ALREADY_EXISTS: the same upload arrived twice, and the other copy is running.
          if ((error as { code?: number }).code !== 6) throw error;
        }
      }

      const outcome = await waitForOutcome(jobId, docId, res);
      if (res.writableEnded || res.destroyed) return;
      res.status(outcome.status === "processing" ? 202 : 200).json(outcome);
    })
  );

  const aiJobResults = onRequest({ region: REGION }, post(async (req, res) => {
    const owner = await authorizeDevice(req, res);
    if (!owner) return;
    const requested = requestedDocIds(req, owner.deviceId);
    const snapshots = requested.length === 0
      ? []
      : await db.getAll(...requested.map(({ docId }) => jobs.doc(docId)));
    res.status(200).json({ jobs: snapshots.map((snapshot, index) => view(requested[index].jobId, snapshot)) });
  }));

  /** Drops jobs the app has collected or discarded, photos included. */
  const aiJobDelete = onRequest({ region: REGION }, post(async (req, res) => {
    const owner = await authorizeDevice(req, res);
    if (!owner) return;
    const requested = requestedDocIds(req, owner.deviceId);
    if (requested.length > 0) {
      const snapshots = await db.getAll(...requested.map(({ docId }) => jobs.doc(docId)));
      for (const snapshot of snapshots) {
        if (!snapshot.exists) continue;
        await deleteRefs([snapshot.ref, ...chunkRefs(snapshot.id, snapshot.get("chunkCount") ?? 0)]);
      }
    }
    res.status(200).json({ ok: true });
  }));

  async function runWithRetry(payload: AIJobPayload): Promise<AIJobOutcome> {
    const attempt = async (): Promise<AIJobOutcome> => {
      try {
        return await deps.run(payload);
      } catch (error) {
        logger.error("AI job analysis threw", error);
        return { status: 500, body: { error: "AI analysis failed. Try again." } };
      }
    };
    const first = await attempt();
    if (first.status < 500) return first;
    await new Promise((resolve) => setTimeout(resolve, deps.retryDelayMs ?? 2000));
    return attempt();
  }

  const aiJobWorker = onDocumentCreated(
    {
      region: REGION,
      document: "aiJobs/{docId}",
      memory: "512MiB",
      concurrency: 4,
      timeoutSeconds: WORKER_TIMEOUT_SECONDS,
      secrets: deps.secrets,
      retry: true
    },
    async (event) => {
      const docId = event.params.docId;
      const ref = jobs.doc(docId);

      const claim = await db.runTransaction(async (tx) => {
        const job = await tx.get(ref);
        const status = job.get("status") as JobStatus | undefined;
        if (!job.exists || status === "done" || status === "failed") return null;
        const leaseUntil = job.get("leaseUntil") as admin.firestore.Timestamp | undefined;
        if (status === "processing" && leaseUntil && leaseUntil.toMillis() > Date.now()) {
          // Redelivered while another worker holds it. Throwing asks for another delivery later,
          // which picks the job up if that worker died.
          throw new Error("AI job is already being processed.");
        }
        const reservation = await reserve(tx, job.get("account"), docId, job.get("automatic") === true);
        if (!reservation.ok) {
          tx.update(ref, { status: "failed", error: reservation.error });
          return { denied: true as const, chunkCount: job.get("chunkCount") as number };
        }
        const attempts = (job.get("attempts") ?? 0) + 1;
        tx.update(ref, {
          status: "processing" satisfies JobStatus,
          attempts,
          leaseUntil: Timestamp.fromMillis(Date.now() + LEASE_MS)
        });
        return { denied: false as const, hold: reservation.hold, attempts, chunkCount: job.get("chunkCount") as number };
      });
      if (!claim) return;

      const payloadRefs = chunkRefs(docId, claim.chunkCount);
      if (claim.denied) {
        await deleteRefs(payloadRefs);
        return;
      }
      let outcome: AIJobOutcome;
      if (claim.attempts > MAX_ATTEMPTS) {
        outcome = { status: 500, body: { error: "AI analysis kept failing. Try again." } };
      } else {
        const parts = await db.getAll(...payloadRefs);
        outcome = parts.every((part) => part.exists)
          ? await runWithRetry(JSON.parse(Buffer.concat(parts.map((part) => part.get("data") as Buffer)).toString("utf8")))
          : { status: 500, body: { error: "The upload was incomplete. Try again." } };
      }

      const succeeded = outcome.status >= 200 && outcome.status < 300;
      await db.runTransaction(async (tx) => {
        // The app may have discarded the job while it ran; do not bring it back.
        const current = await tx.get(ref);
        if (current.exists && (current.get("status") !== "processing" || current.get("attempts") !== claim.attempts)) return;
        await settle(tx, claim.hold, current.exists && answered(outcome));
        if (!current.exists) return;
        tx.update(ref, succeeded
          ? { status: "done" satisfies JobStatus, resultJson: JSON.stringify(outcome.body) }
          : { status: "failed" satisfies JobStatus, error: outcome.body.error ?? "AI analysis failed." });
      });
      await deleteRefs(payloadRefs);
    }
  );

  async function deleteExpired(): Promise<void> {
    for (const collection of [jobs, chunks, devices, db.collection("aiDescribe")]) {
      const field = collection === devices ? "validUntil" : "expireAt";
      for (;;) {
        const expired = await collection.where(field, "<", Timestamp.now()).limit(300).select().get();
        await deleteRefs(expired.docs.map((doc) => doc.ref));
        if (expired.size < 300) break;
      }
    }
  }

  const aiJobCleanup = onSchedule({ region: REGION, schedule: "every 6 hours" }, deleteExpired);

  return {
    aiJobRegisterDevice, aiJobSubmit, aiJobResults, aiJobDelete, aiJobWorker, aiJobCleanup
  };
}
