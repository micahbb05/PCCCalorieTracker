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

## Testing purchases

Purchases made in a development build or through TestFlight use Apple's sandbox and are never charged. The live App Store version is not affected: `AI_SUBSCRIPTIONS_ENABLED` stays `false`, so everyone there keeps AI as it is.

### What has to be ready first

| Needed | Where | Done by |
| --- | --- | --- |
| Paid Apps Agreement active, with banking and tax | App Store Connect → Business | Account Holder |
| Both products with reference name, ID, English name and price | Monetization → Subscriptions | Account Holder |
| Free one-week introductory offer on both | Each product → Subscription Prices | Account Holder |
| A sandbox tester, with an email that has never been an Apple Account (`name+test@…` works) | Users and Access → Sandbox → + | Account Holder |
| Sandbox notification URL, Version 2 | App Information → App Store Server Notifications | Account Holder |
| `AI_SUBSCRIPTIONS_SANDBOX_ENABLED=true`, Apple IDs and the key secret on the server | Firebase | Deployed 2026-12-27 |

Sandbox notification URL: `https://us-central1-calorie-tracker-364e3.cloudfunctions.net/appStoreSandboxNotifications`

Production notification URL: `https://us-central1-calorie-tracker-364e3.cloudfunctions.net/appStoreNotifications`

Product changes can take up to an hour to reach the sandbox. Products must have at least a reference name, ID, localized name and price to load.

### Sign in on the iPhone

1. Turn on Developer Mode (Settings → Privacy & Security), which development builds already need.
2. In Calorie Tracker, open Settings → AI & permissions → See plans, and start a purchase. Sign in with the sandbox tester when asked. The purchase sheet must say **[Environment: Sandbox]**. If it doesn't, stop: that is a real purchase.
3. After that first try, the tester is under Settings → Developer → Sandbox Apple Account. Your own Apple Account stays signed in.

For a TestFlight build, first sign out under Settings → your name → Media & Purchases, then sign in with the tester under Settings → Developer. Signing back in to Media & Purchases switches purchases back to your own account, still without a charge.

If Settings shows **Included for you**, that account has complimentary access and never sees plans. Remove `included` from its `aiAccess/sandbox_…` document to test, and put it back afterwards.

### How fast time passes

| | Default sandbox speed | TestFlight |
| --- | --- | --- |
| Monthly renews | every 5 minutes | every day |
| Yearly renews | every hour | every day |
| Stops by itself | after 12 renewals | after 6 renewals |

Change the sandbox speed, or clear purchases, under Settings → Developer → the tester → Manage. Use a new tester if the free week is no longer offered.

### The checks

| # | Do this | It should |
| --- | --- | --- |
| 1 | Open AI & permissions with a new tester | Show 5 Pro estimates left and See plans |
| 2 | Open See plans | Show both prices from Apple and the free week |
| 3 | Use a photo or describe a meal and log it | Count down by one, also after reopening the app. A failed answer costs nothing |
| 4 | Use all five | Move to estimates on the iPhone where supported, or ask for a plan |
| 5 | Subscribe monthly | Unlock at once and show the plan with its renewal date |
| 6 | Wait 5 to 10 minutes, then reopen the app | Still be subscribed, with a later date |
| 7 | Cancel under Developer → the tester → Manage | Say "ends" and keep working until that time |
| 8 | Reopen after it ends | Say once that the plan ended, with no new free tries |
| 9 | Subscribe yearly | Unlock again, without a second free week |
| 10 | Delete the app, reinstall, tap Restore purchases | Bring the plan back |
| 11 | Install on the iPad with the same tester | Have the plan there too |
| 12 | Turn off Allow Purchases & Renewals (Manage → Account Settings) and wait for a renewal | Lock AI. Turning it back on restores it |
| 13 | Turn on Interrupt Purchases, then subscribe | Not unlock until the purchase is finished |
| 14 | Subscribe in Airplane Mode | Show an error and not unlock |

Refunds can't be started from this app: Apple's sandbox only accepts them through an in-app refund page, which the app doesn't have. The server handling is covered by its tests.

If a purchase goes through but AI stays locked, note the time and **Your ID**, then look at the logs of `aiAccessStatus` and `appStoreSandboxNotifications`.

### Before turning it on for everyone

1. All checks above pass on a TestFlight build.
2. Apple's test notification reaches both URLs.
3. Production needs the real Apple app ID, which is set, and one real purchase after release.
4. Version 1.2 doesn't send Apple's proof, so its AI features stop working the moment `AI_SUBSCRIPTIONS_ENABLED` is `true`. Wait until enough people have 2.0.

## Local checks

Use Node 22 and JDK 21. Run npm ci and npm test in functions. The tests use the Firestore emulator and mocked Apple responses. They do not require a private key or a live Apple transaction.

## Staged deployment

Keep `AI_SUBSCRIPTIONS_ENABLED=false` and set `AI_SUBSCRIPTIONS_SANDBOX_ENABLED=true` in the ignored `functions/.env.calorie-tracker-364e3`. Deploy subscription-dependent functions only; this branch does not include all recent website and food sharing functions from main. Do not deploy every function from this branch.

```sh
firebase deploy --project calorie-tracker-364e3 --only functions:aiAccessStatus,functions:appStoreNotifications,functions:appStoreSandboxNotifications,functions:aiDescribeLogged,functions:analyzeFoodText,functions:analyzeFoodPhoto,functions:analyzeFoodChat,functions:estimatePlatePortions,functions:generateWeeklyInsight,functions:aiJobRegisterDevice,functions:aiJobSubmit,functions:aiJobResults,functions:aiJobDelete,functions:aiJobWorker,functions:aiJobCleanup
```

Set the App Store Connect production and sandbox notification URLs to the exact corresponding URLs printed by Firebase, using V2. Verify sandbox transactions before enabling production enforcement.
