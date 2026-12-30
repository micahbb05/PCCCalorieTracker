> **NEVER MERGE THIS BRANCH INTO `main`.** `ios-18-support` holds the iOS 18 version and stays separate, at Micah's request (2026-12-29). Do not merge, rebase or cherry-pick it into `main`, and do not open a pull request for it.

# Calorie Tracker

Calorie Tracker is an iOS app for logging food, calories, and nutrients.

It includes:
- Manual logging and quick add flows
- PCC dining menu import (Nutrislice)
- USDA food search (through Firebase Functions)
- AI meal text analysis
- AI food photo analysis
- AI plate portion estimation for menu items
- Health/step/exercise integration and widget support

## Repo layout

- `Calorie Tracker/`: main iOS SwiftUI app
- `Calorie Tracker Widgets/`: iOS widgets
- `Calorie TrackerUITests/`: UI test target
- `functions/`: Firebase Functions backend (TypeScript)
- `public/`: Firebase Hosting site (`/privacy` page)
- `scripts/stress/`: stress and regression test runner
- `webapp/`: separate Vite TypeScript sandbox/demo app

## Requirements

- macOS + Xcode (for iOS app development)
- Node.js 20 (for `functions/`)
- Firebase CLI (`npm i -g firebase-tools`)

## Run the iOS app

1. Open `Calorie Tracker.xcodeproj` in Xcode.
2. Select the `Calorie Tracker` scheme.
3. Choose an iOS Simulator or device.
4. Run (`Cmd+R`).

## Backend (Firebase Functions)

The backend exposes these HTTP functions:
- `searchUSDAFoods`
- `estimatePlatePortions`
- `analyzeFoodPhoto`
- `analyzeFoodText`
- `proxyNutrislice`

Current app usage:
- iOS app calls `searchUSDAFoods`, `estimatePlatePortions`, `analyzeFoodPhoto`, and `analyzeFoodText`.
- `proxyNutrislice` is used by Firebase Hosting rewrites for `/api/nutrislice/**`.

### Setup

```bash
cd functions
npm install
firebase functions:secrets:set USDA_API_KEY
firebase functions:secrets:set GEMINI_API_KEY
npm run build
```

### Run emulator

```bash
cd functions
npm run serve
```

### Deploy

```bash
cd functions
npm run deploy
```

## Hosting

Hosting serves files from `public/`.

- `/privacy` rewrites to `public/privacy.html`
- `/api/nutrislice/**` rewrites to the `proxyNutrislice` function

Deploy:

```bash
firebase deploy --only hosting
```

## Stress tests

Run from repo root:

```bash
STRESS_TIER=pr ./scripts/stress/run_all.sh
```

Other tiers: `nightly`, `pre-release`.
Outputs are written under `output/stress/<run-id>/`.

## Notes

- Default Firebase project in this repo is `calorie-tracker-364e3` (see `.firebaserc`).
- The iOS services currently default to the deployed backend URL:
  `https://us-central1-calorie-tracker-364e3.cloudfunctions.net`

## Food list updates

`nightly.py` publishes the list to Firestore. `foodListPush` then sends a silent push to the `food-list-2` topic,
and the app asks `foodList` for the lines that changed since its version. The last 14 lists are kept for that; an
app with an older one, or whose result doesn't match the list's SHA-256, downloads the whole list. The app also
still checks once a day, because iOS can delay or drop silent pushes. Pushing needs an APNs key (.p8) uploaded in
the Firebase console under Project settings > Cloud Messaging.

## Incremental iCloud sync (branch rollout)

The app uses its existing private CloudKit container and `AppState` record type.
The versioned custom zone `AppStateIncrementalV1` contains a small head manifest
and independently stored payload sections. History is partitioned into 16 stable
day-key buckets per archive; other fields have their own sections. Only changed
sections and the head are saved, atomically, using CloudKit change tags. Pulls
compare SHA-256 digests, reuse account-scoped cached sections, and fetch only
missing or changed sections. The cache is disposable and excluded from backup.
Existing food, recipe, deletion-mark and primary-device merge rules still apply.

CloudKit sends silent push notifications via the new zone subscription
`app-state-incremental-v1`. A push is an invalidation: fetch the current head,
not the notification contents. Pushes arriving during a save wait for a catch-up
pull. Launch, foreground and the existing periodic check remain as fallbacks
because iOS can delay, coalesce or omit silent pushes. Background fetch completion
is reported after the pull, with a 25-second guard for cold starts or delays.

### Migration and release precautions

- The first successful sync imports the existing default-zone `user-state`
  record if the incremental head does not yet exist. The original snapshot is
  retained, but is not updated afterward.
- This is a coordinated migration: **all devices using the same account must
  update before continuing to log/edit**. Older builds keep using the legacy
  snapshot, and changes from them are not synchronized into the new zone.
  Rolling back the app version does not roll back the new cloud data.
- Do not ship this migration until the following physical-device checks pass.
  No Firebase deploy is required; the app creates its CloudKit zone/subscription
  using the existing production schema and entitlements.

### Physical-device release checklist

1. Back up existing data; run the new build on two devices using the same
   dedicated test iCloud account with a populated legacy snapshot. Verify the
   migrated history, recipes, preferences and primary-device selection.
2. Log and delete food on each device. Verify push-driven updates without a
   foreground transition and confirm changes made while offline merge after
   reconnecting.
3. Change a historical day, inspect CloudKit Dashboard and verify only the
   affected bucket(s), metadata section and head change. Verify an unchanged
   refresh writes nothing and a relaunched app reuses its valid cache.
4. Make concurrent edits on two devices and verify the atomic-write conflict
   retry preserves both. Check primary-device switching and tombstones.
5. Repeat with one device suspended, with pushes unavailable, after cache
   eviction, and on launch without a local cache. Check account switching.
6. Confirm the CloudKit development and production environments accept the
   existing `AppState` schema in the new zone; verify actual APNs delivery on
   the target signed build. Simulator sync intentionally remains disabled.
