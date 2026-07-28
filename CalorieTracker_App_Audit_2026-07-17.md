# Calorie Tracker App Audit

Date: 2026-07-17  
Device audited: iPhone 17 Pro Simulator, iOS 26.4  
Scope: onboarding, Today, Add flows, food search/review, Profile, Settings, History, Health/goal logic, accessibility, and source-level risk review.

## Executive Summary

The app has a strong foundation: the visual design is cohesive, the major flows are present, and the calorie/Health/weight-goal system is more ambitious than a typical tracker. The largest issues are not missing screens; they are trust and completion issues in the places where users make irreversible or calculation-sensitive choices.

Top priorities:

1. Fix serving-unit state in the food review sheet. A USDA result displayed as `240 ml` opened as `240 serving` / `Base serve: 1 serving`, which can log misleading nutrition data.
2. Add accessibility labels and hidden-state handling. Hidden AI overlay content appears in every tab snapshot, Settings switches are unlabeled, calendar days are just numbers, and some chart controls have empty labels.
3. Improve onboarding keyboard behavior and first-screen fit. Several setup pages auto-focus numeric fields, but the footer/Continue affordance is obscured or hard to discover.
4. Make goal math explain itself. Weight-goal setup defaults to a strange `-0.09 lb/wk`, and Profile shows TDEE and target numbers without the formula connecting them.
5. Strengthen blank states and first-run guidance. Today says “No entries yet” but does not provide an inline first action; Manual Entry can create an unnamed food.

## Critical Findings

### P0/P1: Food Review Loses Serving Units

Evidence:
- Search result for `apple` showed `46 cal • 0g protein` and `240 ml`.
- After tapping it, the review sheet showed `Base serve: 1 serving` and a Serve field of `240 serving`.
- Relevant state setup is in `ContentView+EntryActions.swift`: `presentFoodReview` sets `selectedFoodReviewBaseServingUnit = item.servingUnit`, then `foodReviewItem = item` around lines 387-405.
- The formatter itself appears to preserve units (`formattedDisplayServingWithUnit`, lines 882-907), so the issue is likely state ordering, stale selected review state, or a mismatch between `FoodSearchResult` and review state.

Impact:
- Users may log volume/weight-based foods as generic servings.
- Quick Add saves from the review sheet may preserve bad serving metadata.
- This undermines trust in imported USDA/Open Food Facts results.

Recommendation:
- Add a focused regression test for `FoodSearchResult(servingAmount: 240, servingUnit: "ml") -> review state`.
- Prefer rendering the base serving directly from the `FoodReviewItem` unless the user has explicitly adjusted base serving.
- Reset review state before presenting each item, then set all selected fields and item in a single `@MainActor` transaction.

### P1: Hidden AI Portion Overlay Is Exposed App-Wide

Evidence:
- Runtime snapshots in Today, Search, Profile, Settings, and History all exposed `AI portion estimation`, `Use camera`, and `Choose from library`, even when the popup was not visible.
- `embeddedMenuAIPopupOverlay` uses `.opacity(isEmbeddedMenuAIPopupPresented ? 1 : 0)` and `.allowsHitTesting(isEmbeddedMenuAIPopupPresented)` but does not hide accessibility content (`ContentView+ShellViews.swift`, lines 724-739).

Impact:
- VoiceOver users can encounter controls that are invisible and inactive.
- UI tests and accessibility snapshots become noisy and misleading.

Recommendation:
- Add `.accessibilityHidden(!isEmbeddedMenuAIPopupPresented)` to the overlay/card.
- Consider conditionally inserting the popup only when presented.

### P1: Accessibility Labels Are Missing On Core Controls

Evidence:
- Settings toggles are exposed as unlabeled switches. Code uses `Toggle("", isOn:)` with `.labelsHidden()` for AI base servings and reminders (`AppSettingsTabView.swift`, lines 102-135).
- History calendar days are exposed only as `1`, `2`, `3`, etc.
- History chart/range controls include empty button labels in the runtime tree.
- Food review background results remain visible in the accessibility tree while the review sheet is presented.

Impact:
- Assistive technology users cannot reliably understand or operate important controls.
- Modal focus can escape to background content.

Recommendation:
- Add explicit `.accessibilityLabel`, `.accessibilityValue`, and `.accessibilityHint` for toggles, calendar day buttons, chart controls, and icon-only controls.
- Use modal accessibility containment for sheets/overlays where needed.

## High-Priority UX Findings

### Onboarding Welcome Card Clips On First Screen

Evidence:
- On iPhone 17 Pro, the third welcome feature text was clipped behind the sticky Continue area.
- The onboarding layout uses a fixed-ish scroll card with `minHeight: 580` plus a separate footer (`OnboardingFlowView.swift`, lines 58-69 and 849-897).

Recommendation:
- Reduce welcome card vertical density, lower card min height on compact screens, or put the footer in a safe-area inset that does not cover scroll content.

### Onboarding Numeric Steps Auto-Focus But Hide Progression

Evidence:
- Page changes auto-focus fields (`OnboardingFlowView.swift`, lines 98-105).
- Age/height/weight/BMR pages show keyboard immediately. The Continue action is available only after valid input and can be obscured or non-obvious.

Recommendation:
- Add a keyboard toolbar with Next/Continue/Done.
- Avoid auto-focus on every page, or only auto-focus after a short delay with the footer still visible.

### Placeholder Values Look Like Real Defaults

Evidence:
- Height shows `5` and `10`, weight shows `170`, BMR shows `1800`, but these are placeholders. Continue remains disabled until actual input.

Recommendation:
- Use lighter placeholder styling plus helper text, or prefill sensible editable defaults if the app is comfortable using them.

### Weight Goal Starts At A Weird Precision

Evidence:
- Onboarding and Profile both displayed `-0.09 lb/wk`.
- Profile then showed `Learned TDEE 2416 cal` and `Daily target 2388 cal` without explaining the adjustment.

Recommendation:
- Default to `0.00`, `-0.50`, or a preset selector: Lose / Maintain / Gain.
- Show formula text in Profile: `2416 TDEE - 28 goal adjustment = 2388 target`.

### Manual Entry Allows Unnamed Food

Evidence:
- `canAddEntry` only checks calories/nutrients, not `entryNameText`.
- `addEntry()` passes `entryNameText` into `MealEntry`, whose model normalizes blank names to `Unnamed food`.
- Code path: `ContentView+TodayTabViews.swift`, lines 407-418 and 510-527.

Recommendation:
- Disable Add Entry until the name is non-empty, or show a visible “Unnamed food” confirmation before adding.

### Search Result Ranking Needs Common-Food Bias

Evidence:
- Searching `apple` returned a branded wholesale result first, with `240 ml`, ahead of more intuitive generic whole-food results.

Recommendation:
- Prefer generic foundation/survey foods for exact common-food queries.
- Add source badges and serving descriptions so users can choose confidently.

## Flow-by-Flow Notes

### Today

What works:
- The calorie hero is visually clear.
- Macro progress and meal grouping are understandable.
- Exercise and steps integration are logically placed.

Improve:
- Replace passive `No entries yet.` with an inline `Log your first food` action.
- Explain calorie target source when users are in weight-goal mode.
- Avoid destructive `Reset Today` being too close to normal browsing without an archive/undo affordance.

### Add Sheet

What works:
- Fast destination picker.
- Good feature coverage: PCC Menu, Manual Entry, Search, Barcode, Smart Log, Quick Add.

Improve:
- Add an explicit close button.
- Add short subtitles for each destination, or make labels more specific: `AI Smart Log`, `Saved Foods`, `USDA Search`.
- Ensure the sheet is modal to accessibility focus.

### Manual Entry

What works:
- Simple form, low friction.
- Dynamic nutrient fields reflect settings.

Improve:
- Require a name or make the fallback explicit.
- Add recent-food suggestions/autocomplete from prior logs and Quick Add.
- Add meal group selector or a visible “will log as Lunch/Snack/etc.” note.
- Add keyboard toolbar for Next/Add.

### Food Search And Review

What works:
- Search loading state and clear search affordance are good.
- Results are tappable and concise.
- Review sheet supports serving adjustments and Quick Add save.

Improve:
- Fix serving unit mismatch.
- Clarify whether `Save to Quick Add` saves base serving or currently adjusted serving.
- Hide background accessibility elements while review sheet is active.
- Add source labels: USDA, Open Food Facts, barcode.
- Consider showing serving description from USDA/Open Food Facts when available.

### Barcode

Improve:
- Provide a non-camera fallback field for manually entering barcode numbers.
- Add permission-denied recovery text and Settings shortcut.
- Keep scanner error toasts visible long enough and with accessible announcement.

### Smart Log / AI Photo / AI Text

What works:
- Text and photo entry are both present.
- Loading overlay is clear.

Improve:
- Set expectation that AI estimates should be reviewed.
- Add confidence/uncertainty indicators before logging.
- Preserve user input after failed analysis.
- Label camera/library buttons with whether they analyze food, label, or plate.

### Quick Add And Recipes

What works:
- Quick Add has recent foods, sections, recipes, and previously logged search.
- This is a strong retention feature.

Improve:
- Surface Quick Add suggestions inside Manual Entry and Search.
- Consider a first-run empty state that lets users create from a recent manual/search item immediately.
- Make section overrides discoverable if users can reclassify foods.

### PCC Menu

What works:
- Menu import and AI plate estimation are differentiated from generic search.
- Venue/menu type abstractions are present.

Improve:
- If menu loading fails, show cached/stale menu fallback with timestamp.
- Make “AI portion estimation” overlay accessibility-hidden when closed.
- Show per-item serving basis consistently: oz, serving, each, piece.

### Profile

What works:
- Profile contains the right power-user controls: planning mode, nutrient goals, body profile, smart adjustment, calorie balancing.

Improve:
- Reduce repeated “Weight Goal” headings.
- Explain TDEE/target math directly.
- Add beginner/advanced grouping so calibration/balance concepts do not overwhelm new users.
- Add validation messaging near weekly-rate control.

### Settings

What works:
- Nutrient selection and appearance controls are clear.
- Health source concept is useful for multi-device setups.

Improve:
- Move nutrition selection/goals into a dedicated Nutrition settings screen or collapse the checklist.
- Add labels to hidden-label toggles.
- Cloud sync status/retry should be visible without deep scrolling if sync matters to data safety.
- `Replay Onboarding` should warn whether it resets data, preferences, or only setup screens.

### History

What works:
- Calendar, trend cards, meal distribution, weight comparison, and weekly insight cover the right analysis needs.

Improve:
- Calendar day accessibility labels need full date and calorie summary.
- Empty trend states should say what to log to unlock them.
- Chart range buttons need labels.
- Weekly AI insight should clarify whether it sends data to an AI service.

### Watch, Widget, Health, Cloud Sync

Improve:
- Watch snapshot includes recent entries and menu items; add explicit last-sync time or stale-state indicator.
- Health authorization can be “connected” while profile is incomplete. UI should separate “Health connected” from “body profile complete.”
- Cloud sync is disabled on simulator by design; device UI should make sync status prominent because this app stores personal longitudinal data.

## Suggested Backlog

Immediate fixes:
1. Fix food review serving unit/base serving state.
2. Add `.accessibilityHidden` to hidden AI popup overlay.
3. Add labels to Settings switches, calendar days, chart controls, and modal sheets.
4. Add keyboard toolbar to onboarding and manual entry.
5. Require manual food name or visibly confirm `Unnamed food`.

Next polish pass:
1. First-run Today CTA: `Log your first food`.
2. Weight-goal presets and formula explanation.
3. Search ranking improvements for common foods.
4. Explicit Add sheet close button.
5. Better empty states for History charts and Quick Add.

Feature candidates:
1. Manual Entry autocomplete from Quick Add, prior logs, USDA results.
2. Barcode manual entry fallback.
3. Undo for Reset Today and deleted entries.
4. Meal group picker on manual/review add.
5. Nutrition privacy disclosure for AI weekly insights and food analysis.

## Verification Performed

- Exercised onboarding through manual setup.
- Inspected Today, Add picker, Manual Entry, USDA Search, Food Review, Profile, Settings, and History on the simulator.
- Captured runtime accessibility snapshots across the main tabs.
- Reviewed key source files for onboarding, shell overlays, review/add logic, settings, persistence, HealthKit, cloud sync, calibration, and Quick Add.

No code changes were made beyond this audit document.

## Fix Pass Completed

Completed after the initial audit:

1. Fixed USDA/search review serving state so a result such as `240 ml` opens as `Base serve: 240 ml`, with slider bounds and text-field unit in `ml`.
2. Removed hidden AI portion-estimation overlay controls from unrelated tabs by conditionally mounting the overlay only while visible.
3. Added a first-run Today CTA: `Log your first food`.
4. Added an explicit close button to the Add Food picker sheet.
5. Prevented Manual Entry from adding unnamed foods by requiring a non-empty food name.
6. Added keyboard toolbar actions for onboarding numeric fields and Manual Entry.
7. Reduced onboarding welcome-card height to avoid first-screen clipping on iPhone 17 Pro.
8. Changed new weight-goal defaults to maintain (`0.00 lb/wk`) and normalized tiny legacy rates to display as zero.
9. Added Profile weight-goal formula text so users can see how TDEE becomes the daily target.
10. Improved History calendar accessibility labels with full dates and day summaries.
11. Replaced lower History range menus with labeled cycling controls to remove empty internal accessibility targets.
12. Replaced Settings native toggles for AI base servings and Smart Meal Reminders with switch-shaped labeled buttons to remove duplicate empty switch targets.
13. Renamed food-review Quick Add action to `Save Current Serving` to match what it actually saves.

Verified after fixes:

- Multiple successful simulator builds with no new build errors.
- Today snapshot no longer includes hidden AI popup controls.
- History calendar day buttons announce full date and status.
- History range controls expose one labeled target each.
- Settings AI/reminder switch rows expose one labeled target each.
- USDA `apple` result with `240 ml` opens the review sheet as `Base serve: 240 ml`.

Remaining lower-priority backlog:

1. Add barcode manual-entry fallback and camera permission recovery copy.
2. Add undo for Reset Today and destructive delete actions.
3. Add richer source labels and generic-food ranking rules for search results.
4. Add explicit privacy copy for Weekly Insights and AI analysis flows.
5. Consider a full advanced/beginner split for Profile goal controls.
