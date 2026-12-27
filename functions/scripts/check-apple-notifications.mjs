// Request Apple's genuine V2 TEST notifications. No purchase or entitlement is created.
import { AppStoreServerAPIClient, Environment, SendAttemptResult } from "@apple/app-store-server-library";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath } from "node:url";

process.loadEnvFile(fileURLToPath(new URL("../.env.calorie-tracker-364e3", import.meta.url)));
const keyId = process.env.APPLE_KEY_ID;
const issuerId = process.env.APPLE_ISSUER_ID;
if (!keyId || !issuerId) throw new Error("Apple key ID or issuer ID is missing from the local configuration.");
const pem = readFileSync(process.argv[2] ?? join(homedir(), "Downloads", `SubscriptionKey_${keyId}.p8`), "utf8");

async function check(environment) {
  const client = new AppStoreServerAPIClient(pem, keyId, issuerId, "Micah.Calorie-Tracker", environment);
  try {
    const { testNotificationToken: token } = await client.requestTestNotification();
    if (!token) throw new Error("Apple did not return a test token.");
    console.log(`${environment}: test requested; waiting for Apple's delivery result...`);
    let latest;
    for (let i = 0; i < 12; i++) {
      await sleep(5000);
      try {
        const result = await client.getTestNotificationStatus(token);
        latest = result.sendAttempts?.at(-1)?.sendAttemptResult;
        if (latest === SendAttemptResult.SUCCESS) {
          console.log(`${environment}: SUCCESS`);
          return true;
        }
        if (latest) { console.log(`${environment}: ${latest}`); return false; }
      } catch (e) {
        if (i === 11) throw e;
      }
    }
    console.log(`${environment}: no delivery result yet`);
    return false;
  } catch (e) {
    // Never print the private key, JWT, signed notification, or complete exception.
    console.log(`${environment}: check failed${e.httpStatusCode ? ` (HTTP ${e.httpStatusCode})` : ""}${e.apiError ? ` (Apple error ${e.apiError})` : ""}`);
    return false;
  }
}
const outcomes = await Promise.all([Environment.SANDBOX, Environment.PRODUCTION].map(check));
if (outcomes.some(ok => !ok)) process.exitCode = 1;
