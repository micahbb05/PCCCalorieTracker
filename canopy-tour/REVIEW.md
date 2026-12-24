# Calorie Tracker design review

[Open the interactive demo](index.html) in a browser. The desktop tour opens each example directly. On a phone, start with Today, use + to reach Add food, and open Goals → gear → Watch & widget for companion previews. Reload to reset the sample log.

## What I would ship first

**1. Repeat a meal with a preview.** Both interfaces already support adding individual foods. Canopy has recent foods and a multi-item tray. Reusing yesterday’s group avoids reconstructing a regular meal or maintaining a separate recipe. Start with yesterday, let the user change the destination independently, show possible duplicates and commit the batch with one undo. Keep past entries immutable. In the demo, repeating dinner changes 1,305 left to 725 left.

**2. Make chart coverage explicit.** Canopy Progress averages days above zero. In the example, seven logged days average 1,797 calories. The five marked complete average 2,040. Neither figure describes every day in the week. Show the denominator, distinguish blanks from partial days, and let the user correct a day’s status. Keep the filter local to reporting. A partial log should never silently change the underlying burn model.

**3. Clarify the Watch balance.** DashboardView clamps remaining calories to zero. The widget uses a “Left” label. Use the same signed difference and explicit wording on every surface. Test one calorie below, exactly at and one above goal, plus an unavailable goal, stale data and midnight rollover. Keep “Updated” tied to an actual successful refresh.

## Other working concepts

| Area | What to try | Native integration |
| --- | --- | --- |
| Today and Add | Tap Eggs, remove the entry and undo. Add several items across shelves. | Keep the existing date navigation, customizable nutrients, activity and detailed entries when adopting the compact summary. The demo focuses on the food log. |
| Photo review | Tap the camera on Add and reduce rice to one cup. The projected remainder changes from 622 to 725. | Use uncertainty cues only when supported by the estimate. Keep the original photo and correction tools accessible. |
| Goals | Move 250 calories to each weekend day. Weekdays become 1,415 and weekends 1,765. The total stays 10,605. | Make this an optional fixed-budget mode. The current weekend control changes the offset from burn. Explain which mode is active and how prior balance adjustments affect it. |

## Additional opportunities to validate

| Area and source | Proposed next step | Acceptance check |
| --- | --- | --- |
| Setup · ContentView+CanopyOnboarding | Build on the existing “Still needed” and “From Apple Health” sections with a final source summary. | Decline Health access, enter one value manually and return from Settings without losing it. |
| Dining · MenuSheetView | Preserve the selected plate across search, station changes and retries. Show a persistent count and subtotal. | Select from two stations, simulate a failed refresh and restore both selections or flag a changed item. |
| Recipes · CanopyRecipeView | Show batch totals beside a serving preview when switching from ingredient weight to cooked yield. | Changing the yield changes per-serving values and leaves total ingredients intact. |
| Barcode and search · CanopyBarcodeScreen, CanopyFoodSearch | Carry the failed lookup into manual entry and label the source of each result. | Scan an unknown code, save a food and find it again without typing the barcode. |
| Smart Log and Share · SmartLogChatSheet, SmartLogImportInbox | Group pending imports and failed estimates with their original source and last action. | Retrying a shared screenshot creates one reviewable draft. |
| Activity · ContentView+CanopyBurned | Add a short explanation of what changed since the last estimate. | A late workout shows its contribution separately from projected resting burn. |
| Settings · CanopySettingsView | Put last successful sync and any pending local changes beside Sync now. | In airplane mode, distinguish saved locally from uploaded. |
| Accessibility · CanopyLargeText, CanopyProgressChart | Preserve large-text layouts, give chart days spoken values and status, and pair color with text or pattern. | Test VoiceOver, largest text, increased contrast, reduced motion and dark appearance on device. |

## Scope and checks

Source review covered the Classic and Canopy SwiftUI flows, related services, Watch and widgets. These are design proposals, not findings from a live user study. The separate web sandbox was outside the iOS review. No production code, accounts or health records were changed.

The self-contained HTML uses illustrative data and inline SVG. Photos, companion devices and timestamps are simulated. Search uses a small local list. No network connection or storage is required. Chrome checks covered 320, 375, 402, 430 and 1280 pixel widths, meal selection, portion rounding, undo, chart filtering and dragging the weekly slider. The left-hand references on wide screens are captures from the installed Canopy Test simulator build. The proposed interactions run in HTML. No new native build, hardware, sync or assistive technology testing was performed.
