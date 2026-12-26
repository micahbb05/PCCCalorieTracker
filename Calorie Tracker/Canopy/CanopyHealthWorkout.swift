import SwiftUI

/// Corrects how a workout from Apple Health counts in this app, or leaves it out. Health keeps the original.
struct CanopyHealthWorkoutView: View {
    let workout: ExerciseEntry
    /// Nil goes back to the original.
    let onSave: (Int?) -> Void

    @State private var isCounted: Bool
    @State private var calories: Double
    @State private var isZeroTyped = false
    /// Changes to start the ruler over on the original number.
    @State private var resets = 0
    @State private var height: CGFloat = 400
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(workout: ExerciseEntry, corrected: Int?, onSave: @escaping (Int?) -> Void) {
        self.workout = workout
        self.onSave = onSave
        _isCounted = State(initialValue: corrected != 0)
        _calories = State(initialValue: Double(corrected.flatMap { $0 > 0 ? $0 : nil } ?? workout.calories))
    }

    private var isChanged: Bool { isZeroTyped || Int(calories.rounded()) != workout.calories }

    /// What to keep: zero when it's left out, and nothing when it's the same as the original.
    static func correction(calories: Double, isCounted: Bool, original: Int) -> Int? {
        guard isCounted else { return 0 }
        let rounded = Int(calories.rounded())
        return rounded == original || rounded <= 0 ? nil : rounded
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView { controls.padding(.top, 26) }
                    .scrollBounceBehavior(.basedOnSize)
                    .safeAreaInset(edge: .bottom) {
                        doneButton
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .padding(.vertical, 12)
                    }
                    .presentationDetents([.large])
            } else {
                VStack(spacing: 18) {
                    controls
                    doneButton
                }
                .padding(.top, 26)
                .padding(.bottom, 12)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
                .presentationDetents([.height(height)])
            }
        }
        .tint(Canopy.accent)
        .presentationDragIndicator(.visible)
        .canopyShortSheet()
        .closesFromTopWhileTyping()
    }

    private var controls: some View {
        VStack(spacing: 18) {
            VStack(spacing: 2) {
                Text(workout.displayTitle).font(.headline).foregroundStyle(Canopy.ink)
                Text("\(workout.canopyLength), from Apple Health")
                    .font(.subheadline)
                    .foregroundStyle(Canopy.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            CanopyAmountControl(amount: $calories, unit: "cal", isZeroTyped: $isZeroTyped)
                .id(resets)
                .disabled(!isCounted)
                .opacity(isCounted ? 1 : 0.35)
            Button("Back to \(workout.calories.formatted()) cal") {
                calories = Double(workout.calories)
                isZeroTyped = false
                resets += 1
            }
            .fontWeight(.medium)
            .foregroundStyle(Canopy.accent)
            .contentShape(.rect.inset(by: -12))
            .canopyTap(.plain)
            // Keeps its place, so nothing moves while the number changes.
            .opacity(isCounted && isChanged ? 1 : 0)
            .disabled(!isCounted || !isChanged)
            .accessibilityHidden(!isCounted || !isChanged)
            Toggle("Count this workout", isOn: $isCounted.animation(.snappy))
                .foregroundStyle(Canopy.ink)
                .sensoryFeedback(.selection, trigger: isCounted)
        }
        .padding(.horizontal, 20)
    }

    private var doneButton: some View {
        Button {
            onSave(Self.correction(calories: calories, isCounted: isCounted, original: workout.calories))
            dismiss()
        } label: {
            Text("Done").fontWeight(.semibold).frame(maxWidth: .infinity)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .controlSize(.large)
        .disabled(isCounted && isZeroTyped)
        .padding(.horizontal, 20)
    }
}

extension ExerciseEntry {
    /// "45 min" or "3 hr 12 min".
    var canopyLength: String {
        let hours = durationMinutes / 60, minutes = durationMinutes % 60
        if hours == 0 { return "\(minutes) min" }
        return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
    }

    /// The line under a workout from Health on Today.
    func canopyHealthDetail(corrected: Int?) -> String {
        let amount = distanceMiles.map { $0 > 0 } == true ? displayValue : canopyLength
        return switch corrected {
        case nil: amount
        case 0: "Not counted"
        default: "\(amount), changed by you"
        }
    }
}

extension ContentView {
    /// - Parameter calories: Zero leaves the workout out, and nil goes back to the original.
    func correctHealthWorkout(_ workout: ExerciseEntry, to calories: Int?) {
        let before = healthWorkoutChanges.calories(for: workout.id)
        // After midnight the workout belongs to a day that is already added up.
        guard calories != before, centralDayIdentifier(for: workout.createdAt) == todayDayIdentifier else { return }
        saveHealthWorkoutCorrection(calories, for: workout.id)
        Haptics.notification(.success)
        offerCanopyUndo(calories == 0 ? "\(workout.displayTitle) isn't counted" : "Changed \(workout.displayTitle)") {
            saveHealthWorkoutCorrection(before, for: workout.id)
        }
    }

    private func saveHealthWorkoutCorrection(_ calories: Int?, for id: UUID) {
        var changes = healthWorkoutChanges
        changes.set(calories, for: id)
        guard let data = StableJSON.string(changes) else { return }
        withAnimation(.snappy) { storedHealthWorkoutChangesData = data }
        syncCurrentDayGoalArchive()
        scheduleCalibrationEvaluation()
        pushWatchSnapshot()
    }
}
