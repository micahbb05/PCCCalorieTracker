// Runs against the Firestore emulator with a fake AI: `npm test`.
import assert from "node:assert/strict";
import http from "node:http";
import { after, before, beforeEach, test } from "node:test";
import admin from "firebase-admin";
import express from "express";

admin.initializeApp({ projectId: "demo-ai-jobs" });
const { createAIJobFunctions, parseJobPayload, userDetailsPrompt } = await import("../lib/aiJobs.js");
const db = admin.firestore();

let runs = [];
let quotaUnits = [];
let nextOutcomes = [];
let quotaAllowed = true;

const functions = createAIJobFunctions({
  verifyIdentity: async (req) => req.get("X-Firebase-AppCheck") === "valid"
    ? { ok: true, identity: { identityHash: "identity", appId: "app", account: "job-test" } }
    : { ok: false, status: 401, error: "Missing App Check token." },
  reserveQuota: async (_owner, _req, units) => {
    quotaUnits.push(units);
    return quotaAllowed ? { ok: true } : { ok: false, status: 429, error: "Quota exceeded." };
  },
  quotaUnits: () => 1,
  run: async (payload) => {
    runs.push(payload);
    const next = nextOutcomes.shift() ?? { status: 200, body: { items: [{ name: "Bar" }] } };
    if (next instanceof Error) throw next;
    return next;
  },
  secrets: [],
  retryDelayMs: 1
});

const deviceId = "device-0123456789abcdef";
const secret = "s".repeat(40);
const pass = { "X-AI-Job-Device": deviceId, "X-AI-Job-Secret": secret };
let server, base, counter = 0;
const newJobId = () => `job-${Date.now()}-${counter++}-abcdefgh`;

async function call(name, body, headers = pass, options = {}) {
  const response = await fetch(`${base}/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: JSON.stringify(body),
    ...options
  });
  return { status: response.status, body: await response.json() };
}

const submit = ({ jobId, ...payload }, headers = pass, options = {}) =>
  call("aiJobSubmit", payload, { ...headers, "X-AI-Job-Id": jobId }, options);

async function onlyJob() {
  const jobs = await db.collection("aiJobs").get();
  assert.equal(jobs.size, 1);
  return jobs.docs[0];
}

async function waitFor(check) {
  for (let i = 0; i < 100; i++) {
    const value = await check();
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error("Timed out");
}

/** Stands in for the Firestore trigger, which the emulator suite does not run here. */
const work = (docId) => functions.aiJobWorker.run({ params: { docId } });
const pendingJob = () => waitFor(async () => (await db.collection("aiJobs").get()).docs[0]);
const count = async (name) => (await db.collection(name).get()).size;

before(async () => {
  const app = express();
  app.use(express.json({ limit: "32mb" }));
  for (const name of ["aiJobRegisterDevice", "aiJobSubmit", "aiJobResults", "aiJobDelete"]) {
    app.post(`/${name}`, functions[name]);
  }
  server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  server.closeAllConnections();
  server.close();
  await admin.app().delete();
});

beforeEach(async () => {
  for (const name of ["aiJobs", "aiJobChunks", "aiJobDevices"]) await db.recursiveDelete(db.collection(name));
  runs = []; quotaUnits = []; nextOutcomes = []; quotaAllowed = true;
  const registered = await call("aiJobRegisterDevice", { deviceId, secret }, { "X-Firebase-AppCheck": "valid" });
  assert.equal(registered.status, 200);
});

test("registration needs App Check and cannot take over another pass", async () => {
  assert.equal((await call("aiJobRegisterDevice", { deviceId, secret }, {})).status, 401);
  const takeover = await call("aiJobRegisterDevice", { deviceId, secret: "x".repeat(40) }, { "X-Firebase-AppCheck": "valid" });
  assert.equal(takeover.status, 403);
});

test("wrong or expired passes are refused", async () => {
  const wrong = { ...pass, "X-AI-Job-Secret": "x".repeat(40) };
  assert.equal((await submit({ jobId: newJobId(), kind: "text", mealText: "eggs" }, wrong)).status, 401);
  await db.collection("aiJobDevices").doc(deviceId).update({ validUntil: admin.firestore.Timestamp.fromMillis(1) });
  assert.equal((await call("aiJobResults", { jobIds: [] })).status, 401);
});

test("the upload response carries the result, and the photo is deleted", async () => {
  const jobId = newJobId();
  const imageBase64 = "QUJD".repeat(600_000); // 2.4 MB, so it spans several documents
  const submitted = submit({ jobId, kind: "photo", images: [{ imageBase64, mimeType: "image/png" }] });
  const job = await pendingJob();
  assert.equal(await count("aiJobChunks"), 3);
  await work(job.id);

  const response = await submitted;
  assert.equal(response.status, 200);
  assert.deepEqual(response.body, { jobId, status: "done", result: { items: [{ name: "Bar" }] } });
  assert.equal(runs[0].images[0].imageBase64, imageBase64);
  assert.equal(await count("aiJobChunks"), 0);
});

test("a job finishes after the phone disconnects and can be collected later", async () => {
  const jobId = newJobId();
  const abort = new AbortController();
  const submitted = submit({ jobId, kind: "text", mealText: "two eggs" }, pass, { signal: abort.signal });
  const job = await pendingJob();
  abort.abort();
  await assert.rejects(submitted);
  assert.equal((await call("aiJobResults", { jobIds: [jobId] })).body.jobs[0].status, "pending");
  await work(job.id);

  const collected = await call("aiJobResults", { jobIds: [jobId, "never-submitted-job"] });
  assert.deepEqual(collected.body.jobs.map((j) => j.status), ["done", "unknown"]);
  await call("aiJobDelete", { jobIds: [jobId] });
  assert.equal(await count("aiJobs"), 0);
});

test("resubmitting a job neither reruns the AI nor charges quota again", async () => {
  const body = { jobId: newJobId(), kind: "text", mealText: "toast" };
  const first = submit(body);
  const job = await pendingJob();
  const second = submit(body);
  await work(job.id);
  await work(job.id); // redelivered event
  assert.equal((await first).body.status, "done");
  assert.equal((await second).body.status, "done");
  assert.equal(runs.length, 1);
  assert.deepEqual(quotaUnits, [1]);
});

test("another device cannot read a job", async () => {
  const jobId = newJobId();
  const submitted = submit({ jobId, kind: "text", mealText: "toast" });
  await work((await pendingJob()).id);
  await submitted;
  const other = { deviceId: "device-another-one-123", secret: "o".repeat(40) };
  await call("aiJobRegisterDevice", other, { "X-Firebase-AppCheck": "valid" });
  const response = await call("aiJobResults", { jobIds: [jobId] }, { "X-AI-Job-Device": other.deviceId, "X-AI-Job-Secret": other.secret });
  assert.equal(response.body.jobs[0].status, "unknown");
});

test("temporary AI failures are retried once, then reported", async () => {
  nextOutcomes = [new Error("network"), { status: 200, body: { items: [] } }];
  const recovered = submit({ jobId: newJobId(), kind: "text", mealText: "toast" });
  await work((await pendingJob()).id);
  assert.equal((await recovered).body.status, "done");

  await db.recursiveDelete(db.collection("aiJobs"));
  nextOutcomes = [{ status: 502, body: { error: "Busy" } }, { status: 502, body: { error: "Busy" } }];
  const failed = submit({ jobId: newJobId(), kind: "text", mealText: "toast" });
  await work((await pendingJob()).id);
  const response = (await failed).body;
  assert.equal(response.status, "failed");
  assert.equal(response.error, "Busy");
});

test("a job whose worker died is picked up again once its lease lapses", async () => {
  const submitted = submit({ jobId: newJobId(), kind: "text", mealText: "toast" });
  const job = await pendingJob();
  await job.ref.update({ status: "processing", attempts: 1, leaseUntil: admin.firestore.Timestamp.fromMillis(Date.now() + 60_000) });
  await assert.rejects(work(job.id), /already being processed/);
  await job.ref.update({ leaseUntil: admin.firestore.Timestamp.fromMillis(1) });
  await work(job.id);
  assert.equal((await submitted).body.status, "done");
});

test("a job discarded while running is not brought back", async () => {
  const jobId = newJobId();
  const abort = new AbortController();
  const submitted = submit({ jobId, kind: "text", mealText: "toast" }, pass, { signal: abort.signal });
  const job = await pendingJob();
  abort.abort();
  await assert.rejects(submitted);
  let finish;
  nextOutcomes = [new Promise((resolve) => { finish = resolve; })];
  const working = work(job.id);
  await waitFor(() => runs.length === 1);
  await call("aiJobDelete", { jobIds: [jobId] });
  finish({ status: 200, body: { items: [] } });
  await working;
  assert.equal(await count("aiJobs"), 0);
});

test("invalid jobs and exhausted quota store nothing", async () => {
  const images = Array.from({ length: 21 }, () => ({ imageBase64: "QUJD" }));
  assert.equal((await submit({ jobId: newJobId(), kind: "photo", images })).status, 400);
  assert.equal((await submit({ jobId: newJobId(), kind: "nope" })).status, 400);
  quotaAllowed = false;
  assert.equal((await submit({ jobId: newJobId(), kind: "text", mealText: "toast" })).status, 429);
  assert.equal(await count("aiJobs"), 0);
  assert.equal(await count("aiJobChunks"), 0);
});

test("cleanup removes only expired data", async () => {
  const past = admin.firestore.Timestamp.fromMillis(1);
  const future = admin.firestore.Timestamp.fromMillis(Date.now() + 60_000);
  await db.collection("aiJobs").doc("old").set({ expireAt: past });
  await db.collection("aiJobs").doc("new").set({ expireAt: future });
  await db.collection("aiJobChunks").doc("orphan_0").set({ expireAt: past });
  await functions.aiJobCleanup.run({});
  assert.equal((await onlyJob()).id, "new");
  assert.equal(await count("aiJobChunks"), 0);
  assert.equal(await count("aiJobDevices"), 1);
});

test("user details and the draft they correct reach the AI", () => {
  const images = [{ imageBase64: "AAAA", mimeType: "image/jpeg" }];
  const plain = parseJobPayload({ kind: "photo", images, details: "  " });
  assert.equal("details" in plain, false);
  assert.equal(userDetailsPrompt(plain), "");

  const payload = parseJobPayload({
    kind: "photo", images, details: " It's turkey ",
    previousItems: [
      { name: "Chicken", amount: 6, unit: "oz", calories: 280, nutrients: { g_protein: 50, bad: "x" } },
      { name: " " }, null
    ]
  });
  assert.equal(payload.details, "It's turkey");
  assert.deepEqual(payload.previousItems, [
    { name: "Chicken", amount: 6, unit: "oz", calories: 280, nutrients: { g_protein: 50 } }
  ]);
  const prompt = userDetailsPrompt(payload);
  assert.match(prompt, /It's turkey/);
  assert.match(prompt, /Earlier draft: .*Chicken/);
  assert.doesNotMatch(prompt, /groups/);
  assert.match(userDetailsPrompt(payload, { index: 1, count: 2 }), /group 2/);
  const shared = parseJobPayload({ kind: "photo", images, details: "x", detailsGroup: { index: 1, count: 3 } });
  assert.match(userDetailsPrompt(shared, { index: 1, count: 2 }), /split into 6 groups and you have group 4/);
  assert.equal("detailsGroup" in parseJobPayload({ kind: "photo", images, details: "x", detailsGroup: { index: 3, count: 3 } }), false);

  assert.equal(parseJobPayload({ kind: "text", mealText: "toast", details: "with butter" }).details, "with butter");
});

test("a background job spends the last free try once across redelivery and retry", async () => {
  process.env.AI_SUBSCRIPTIONS_ENABLED = "true";
  try {
    const account = db.doc("aiAccess/job-test");
    await account.set({ used: 4 });
    const body = { jobId: newJobId(), kind: "text", mealText: "toast" };
    const submitted = submit(body);
    const job = await pendingJob();
    await work(job.id);
    await work(job.id);
    assert.equal((await submitted).body.status, "done");
    assert.equal((await submit(body)).body.status, "done");
    assert.equal((await submit({ ...body, jobId: newJobId() })).status, 402);
    assert.equal((await account.get()).get("used"), 5);
    assert.equal(runs.length, 1);
  } finally {
    delete process.env.AI_SUBSCRIPTIONS_ENABLED;
  }
});
