import SwiftUI
import WatchKit

/// Today's calories, drawn like the gauge at the top of the iPhone app, with a way to log a usual food.
struct DashboardView: View {
    @EnvironmentObject private var store: WatchCalorieStore
    /// The meal whose foods are open, chosen as the list opens so it doesn't change under a finger.
    @State private var adding: [String] = []
    /// Just logged, and can still be taken back.
    @State private var logged: WatchLogRequest?

    var body: some View {
        let eaten = store.todaysCalories
        let day = store.reading
        NavigationStack(path: $adding) {
            VStack(spacing: 2) {
                WatchGauge(
                    reading: GaugeReading(eaten: eaten, goal: store.dailyGoal, burned: day.burned, goalType: day.goalType),
                    eaten: eaten,
                    goal: store.dailyGoal
                )
                button
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(WatchPalette.head, for: .navigation)
            // By value, and the list reads the store itself: a destination that captures this view's
            // state redraws both screens without end.
            .navigationDestination(for: String.self) { meal in
                WatchFoodList(meal: meal, logged: $logged)
            }
        }
        .task(id: logged?.id) {
            guard logged != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { logged = nil }
        }
    }

    private var button: some View {
        Button {
            if let request = logged {
                store.undo(request)
                WatchSyncService.shared.sendLogs()
                WKInterfaceDevice.current().play(.click)
                logged = nil
            } else {
                adding = [store.foodMenu.meal(at: Date())]
            }
        } label: {
            Group {
                if logged != nil {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                } else {
                    Image(systemName: "plus").accessibilityLabel("Add food")
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, logged == nil ? 22 : 16)
            .frame(height: 36)
            .background(WatchPalette.track, in: .capsule)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: logged)
    }
}

/// Matches `Canopy` in the iPhone app, which this target can't see.
private enum WatchPalette {
    static let head = Color(red: 26 / 255, green: 43 / 255, blue: 88 / 255)
    static let secondary = Color(red: 185 / 255, green: 198 / 255, blue: 230 / 255)
    static let track = Color.white.opacity(0.16)
}

/// What's usually eaten at this time of day. One tap logs it.
private struct WatchFoodList: View {
    let meal: String
    @Binding var logged: WatchLogRequest?

    @EnvironmentObject private var store: WatchCalorieStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let foods = store.foodMenu.foods[meal] ?? []
        Group {
            if foods.isEmpty {
                Text("Open Calorie Tracker on your iPhone to get your foods.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(WatchPalette.secondary)
                    .padding()
            } else {
                List {
                    Section {
                        ForEach(foods) { food in
                            Button { log(food) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(food.name).lineLimit(2)
                                    Text("\(food.calories.formatted()) cal")
                                        .font(.footnote)
                                        .monospacedDigit()
                                        .foregroundStyle(WatchPalette.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .accessibilityHint("Logs it")
                            .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(WatchPalette.track))
                        }
                    } header: {
                        Text(meal.capitalized)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .textCase(nil)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(WatchPalette.head, for: .navigation)
    }

    private func log(_ food: WatchFood) {
        logged = store.log(food, meal: meal)
        WatchSyncService.shared.sendLogs()
        WKInterfaceDevice.current().play(.success)
        dismiss()
    }
}

private struct WatchGauge: View {
    let reading: GaugeReading
    let eaten: Int
    let goal: Int

    var body: some View {
        GeometryReader { proxy in
            // As wide as the watch allows, with room for the two lines below the arc.
            let radius = min(proxy.size.width / 2 - 12, proxy.size.height / 1.6)
            let line = radius * 0.14
            // Each round cap reaches half a line past its end, so leave a line's width plus a sliver.
            let gap = Double((line + 3) / (.pi * radius))
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    ZStack {
                        GaugeArc().stroke(WatchPalette.track, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        ForEach(reading.segments(gap: gap), id: \.tone) { segment in
                            GaugeArc()
                                .trim(from: segment.start, to: segment.end)
                                .stroke(segment.tone.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        }
                    }
                    .frame(width: radius * 2, height: radius)
                    Text(reading.value.formatted())
                        .font(.system(size: radius * 0.58, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.5)
                        .frame(width: radius * 1.5)
                }
                Text(reading.caption)
                    .font(.system(size: radius * 0.22))
                    .foregroundStyle(WatchPalette.secondary)
                Text("\(eaten.formatted()) of \(goal.formatted())")
                    .font(.system(size: radius * 0.18))
                    .monospacedDigit()
                    .foregroundStyle(WatchPalette.secondary)
                    .padding(.top, radius * 0.06)
            }
            .lineLimit(1)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: reading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.value.formatted()) calories \(reading.caption)")
        .accessibilityValue("\(eaten.formatted()) of \(goal.formatted()) eaten")
    }
}

#Preview {
    DashboardView()
        .environmentObject(WatchCalorieStore())
}
