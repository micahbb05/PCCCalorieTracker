# Calorie Tracker AI subscriptions

## App Store Connect

1. In Business, check the Paid Apps Agreement, banking and tax details.
2. Under Apps → Calorie Tracker → App Information, record the numeric Apple ID. Confirm the bundle ID is `Micah.Calorie-Tracker`.
3. Open Monetization → Subscriptions. Create one group called **Calorie Tracker AI**. Add an English group localization. Create both auto-renewable products at the same level because they unlock the same features.

| Reference name | Product ID | Duration | US price |
| --- | --- | --- | --- |
| AI Monthly | `Micah.CalorieTracker.pro.monthly` | 1 month | $4.99 |
| AI Yearly | `Micah.CalorieTracker.pro.yearly` | 1 year | $39.99 |

4. Set availability, prices and localizations on both. Suggested description for each is “AI meal logging, food photos, and weekly insights.”
5. For each product open Subscription Prices → View all Subscription Pricing → Set up Introductory Offer. Choose regions, dates, Free, and 1 Week. Confirm. Apple limits eligibility across the group. No additional trial product is needed. Display trial copy only when StoreKit reports eligibility. Show the localized renewal price and period.
6. In Users and Access → Integrations → Keys → In-App Purchase, create a key for this backend. Record the Key ID and Issuer ID. Store the one-time .p8 download in a secret manager outside the repo.
7. After a separate deployment, set the V2 notification URLs in App Information to the deployed appStoreNotifications (production) and appStoreSandboxNotifications (sandbox) endpoints. Verify Apple's TEST notification in each environment. Leave these fields alone while working locally.
8. Once the client and backend are tested together, upload paywall review screenshots, fill out review notes, and submit the first subscriptions with the new app version.

## Server configuration

Enforcement is off by default. Sandbox verification can be enabled separately in the same Firebase project for staged testing: Apple-signed sandbox identities use sandbox-prefixed account documents, distinct from production balances, and are reconciled only with Apple’s sandbox API. Production remains in open rollout while the production flag is false. Both environments share existing App Check and Gemini rate limits. The standalone sandbox V2 notification endpoint always validates against Apple’s sandbox environment.

| Name | Value |
| --- | --- |
| AI_SUBSCRIPTIONS_ENABLED | Set to true only after the client sends verified identity on all AI routes and existing devices re-register. |
| AI_SUBSCRIPTIONS_SANDBOX_ENABLED | Set to true for staged sandbox testing while production enforcement stays false. |
| APPLE_STORE_ENVIRONMENT | sandbox or production |
| APPLE_APP_ID | Numeric App Store app ID |
| APPLE_ISSUER_ID | Apple issuer UUID |
| APPLE_KEY_ID | In-App Purchase key ID |
| APPLE_IAP_PRIVATE_KEY | Firebase Functions secret containing the full multiline .p8 PEM. Only status and notification handlers use it. |

The bundled public [Apple Root CA G3](https://www.apple.com/certificateauthority/AppleRootCA-G3.cer) is the trust anchor for Apple's server library. The server checks signed transactions, bundle, environment and production app ID. It reads current subscription statuses from Apple on reconciliation. Neither notification order nor a device's local plan decides entitlement.

## iOS integration contract

* Send POST requests with the existing App Check and client instance headers. When enabled, add X-Apple-App-Transaction with the verified StoreKit AppTransaction.shared JWS on direct requests, status, Describe confirmations and aiJobRegisterDevice. Treat it as a credential. Re-register on Apple account changes. The background uploader continues using the registered device pass.
* Call aiAccessStatus at launch and foreground. Send {"refresh":true} after a purchase, restore, transaction update or when StoreKit has access missing from the server. The server uses Apple's appTransactionId to reconcile without requiring a separate user account. Refresh errors should be retried. Do not overwrite paid access with a guessed free state.
* Map plan values open, free (left, ended), subscribed (period, trial, renews, expiresAt in Unix milliseconds) and included to CanopyAIAccess. Show the ended sheet once per transition. A stopped renewal retains access through expiration. An ended subscription goes to zero free uses. Set included to true in the private aiAccess/{account} Firestore document to grant complimentary access, using the account hash returned by aiAccessStatus. Remove that field to revoke. Never grant clients Firestore write access.
* Use X-AI-Automatic equal to 1 for unattended non-Describe work. Free users cannot run it. HTTP 402 prompts for a plan. HTTP 429 indicates quota or outstanding reservations. Existing Gemini daily and IP limits remain in force for everyone.
* For Describe, POST analyzeFoodText with describePreview true. Keep the returned previewId on the results. After a food is logged, POST aiDescribeLogged with {"previewId":"..."}. One receipt covers all foods from one response. A saved food or recipe may carry the receipt until logged. The client queues confirmations across offline periods. Repeated delivery is safe. The server deletes redeemed receipts and cleans up unused receipts after 30 days. The log is local, so confirmation depends on the client reporting it. Previews still consume Gemini capacity.
* Keep the current open rollout until the StoreKit purchase, restore, eligibility, status refresh and authentication work is finished. The paywall uses StoreKit in real builds; the debug AI_PLAN previews simulate a purchase. Do not enable enforcement until sandbox and production verification, device registration, automatic-call markers, and end-to-end purchase reconciliation are verified. Test a real Apple sandbox account, renewal, billing grace, refund, reinstall, other device, and disabled access before enabling production.

## Local checks

Use Node 22 and JDK 21. Run npm ci and npm test in functions. The tests use the Firestore emulator and mocked Apple responses. They do not require a private key or a live Apple transaction.

## Staged deployment

Keep `AI_SUBSCRIPTIONS_ENABLED=false` and set `AI_SUBSCRIPTIONS_SANDBOX_ENABLED=true` in the ignored `functions/.env.calorie-tracker-364e3`. Deploy subscription-dependent functions only; this branch does not include all recent website and food sharing functions from main. Do not deploy every function from this branch.

```sh
firebase deploy --project calorie-tracker-364e3 --only functions:aiAccessStatus,functions:appStoreNotifications,functions:appStoreSandboxNotifications,functions:aiDescribeLogged,functions:analyzeFoodText,functions:analyzeFoodPhoto,functions:analyzeFoodChat,functions:estimatePlatePortions,functions:generateWeeklyInsight,functions:aiJobRegisterDevice,functions:aiJobSubmit,functions:aiJobResults,functions:aiJobDelete,functions:aiJobWorker,functions:aiJobCleanup
```

Set the App Store Connect production and sandbox notification URLs to the exact corresponding URLs printed by Firebase, using V2. Verify sandbox transactions before enabling production enforcement.
