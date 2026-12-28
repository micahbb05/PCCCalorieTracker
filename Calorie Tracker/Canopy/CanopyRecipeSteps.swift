import SwiftUI

/// How to make a recipe, with how much of each food to use. Tap a step to tick it off while cooking.
struct CanopyRecipeSteps: View {
    /// All of what the recipe makes, whatever amount is being logged.
    let recipe: Recipe
    let steps: [String]
    let page: URL?
    /// The step to open at.
    var startStep: Int?
    private let guide: CanopyCookingGuide

    @State private var cooking = CanopyCooking.shared

    init(recipe: Recipe, steps: [String], page: URL?, startStep: Int? = nil) {
        self.recipe = recipe
        self.steps = steps
        self.page = page
        self.startStep = startStep
        guide = CanopyCookingGuide(steps: steps, ingredients: recipe.ingredients.map(\.name))
    }

    private var progress: CanopyCooking.Progress { cooking.progress(on: recipe.id, steps: steps) }

    var body: some View {
        ScrollViewReader { reader in
            list.onAppear { if let startStep, startStep > 0 { reader.scrollTo(startStep, anchor: .center) } }
        }
    }

    private var list: some View {
        let progress = progress
        return List {
            Group {
                // Without any amounts in the steps, it would change nothing.
                if guide.steps.contains(where: { !$0.mentions.isEmpty }) { amountRow }
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    row(index, step, progress)
                }
                if let page {
                    Link(destination: page) {
                        CanopyRow("Open original page", symbol: "safari", showsChevron: true)
                    }
                    .canopyTap(.plain)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Canopy.line)
            .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("How to make it")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: progress.done)
        // Hands are busy, so the screen stays on while the steps are up.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - How much to make

    private var isInServings: Bool { CanopyUnit(recipe.servingUnit).label(for: 1) == "serving" }
    private var usualAmount: Double { isInServings ? recipe.servingAmount : 1 }
    private var cookedAmount: Double { progress.amount ?? usualAmount }

    private func amount(of index: Int) -> String {
        let item = recipe.ingredients[index], unit = CanopyUnit(item.servingUnit)
        return unit.text(unit.measurable(item.loggedServingAmount * cookedAmount / usualAmount))
    }

    private var amountRow: some View {
        let amount = cookedAmount, batch = CanopyUnit("batch")
        let less = isInServings ? max(amount.rounded(.up) - 1, 1) : batch.previousAmount(before: amount)
        let more = isInServings ? amount.rounded(.down) + 1 : batch.nextAmount(after: amount)
        return CanopyStackingRow(spacing: 12) {
            Text(isInServings ? "Cooking for" : "Batches").font(.headline).foregroundStyle(Canopy.ink)
            CanopyRowSpacer(minLength: 0)
            HStack(spacing: 14) {
                amountButton("Less", "minus", less).disabled(less >= amount)
                Text(CanopyUnit.number(amount))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Canopy.ink)
                    .contentTransition(.numericText())
                    .frame(minWidth: 26)
                    .accessibilityLabel(isInServings ? "\(CanopyUnit.number(amount)) servings" : "\(CanopyUnit.number(amount)) batches")
                amountButton("More", "plus", more).disabled(more > 100)
            }
        }
    }

    private func amountButton(_ title: String, _ symbol: String, _ amount: Double) -> some View {
        Button {
            withAnimation(.snappy) { cooking.setAmount(amount, of: recipe.id, steps: steps) }
            Haptics.selection()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: 26, height: 26)
        }
        .canopyGlassButton(.circle)
        .buttonBorderShape(.circle)
        .accessibilityLabel(title)
    }

    // MARK: - Steps

    private func row(_ index: Int, _ step: CanopyCookingGuide.Step, _ progress: CanopyCooking.Progress) -> some View {
        let isDone = progress.done.contains(index)
        let text = text(of: step, isDone: isDone)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy) { cooking.toggle(index, of: recipe.id, steps: steps) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        if isDone {
                            Image(systemName: "checkmark")
                        } else {
                            Text("\(index + 1)").monospacedDigit()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(isDone ? .white : Canopy.ink)
                    .frame(width: 28, height: 28)
                    .background(isDone ? Canopy.button : Canopy.fill, in: .circle)
                    Text(text)
                        .foregroundStyle(isDone ? Canopy.secondary : Canopy.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Step \(index + 1). \(String(text.characters))")
            .accessibilityAddTraits(isDone ? .isSelected : [])
            if !step.times.isEmpty, !isDone {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(Set(step.times)).sorted { step.times.firstIndex(of: $0)! < step.times.firstIndex(of: $1)! }, id: \.self) { seconds in
                            timerButton(seconds, index, progress.timers.first { $0.step == index && $0.seconds == seconds })
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .padding(.leading, 40)
            }
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 40 }
    }

    private func text(of step: CanopyCookingGuide.Step, isDone: Bool) -> AttributedString {
        var result = AttributedString()
        var start = step.text.startIndex
        for mention in step.mentions {
            result += AttributedString(step.text[start..<mention.end])
            // Kept on one line.
            var amount = AttributedString("\u{00A0}" + self.amount(of: mention.ingredient).replacingOccurrences(of: " ", with: "\u{00A0}"))
            amount.font = .body.weight(.medium)
            if !isDone { amount.foregroundColor = Canopy.accent }
            result += amount
            start = mention.end
        }
        return result + AttributedString(step.text[start...])
    }

    @ViewBuilder
    private func timerButton(_ seconds: Int, _ step: Int, _ timer: CanopyCooking.CookTimer?) -> some View {
        let length = CanopyCooking.length(seconds)
        if let timer {
            CanopyTimerClock(ends: [timer.end]) { now in
                let isDone = now >= timer.end
                Menu {
                    Button("Add 1 minute", systemImage: "plus") {
                        Haptics.impact(.light)
                        withAnimation(.snappy) { cooking.addMinute(to: timer.id) }
                    }
                    Button(isDone ? "Clear timer" : "Stop timer", systemImage: isDone ? "checkmark" : "xmark") {
                        Haptics.impact(.light)
                        withAnimation(.snappy) { cooking.stop(timer.id) }
                    }
                } label: {
                    timerLabel(isDone ? Text("\(length) done") : timer.countdown, isOn: true, symbol: isDone ? "checkmark" : "timer")
                }
                .buttonStyle(.plain)
            }
        } else {
            Button {
                Haptics.impact(.light)
                withAnimation(.snappy) { cooking.start(seconds, step: step, of: recipe, steps: steps, page: page) }
            } label: {
                timerLabel(Text(length), isOn: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start \(length) timer")
        }
    }

    private func timerLabel(_ text: Text, isOn: Bool, symbol: String = "timer") -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            text.monospacedDigit().lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(isOn ? .white : Canopy.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(isOn ? Canopy.button : Canopy.fill, in: .capsule)
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

/// Redraws when a timer ends. The countdowns move by themselves.
private struct CanopyTimerClock<Content: View>: View {
    let ends: [Date]
    @ViewBuilder let content: (Date) -> Content
    @State private var now = Date()

    var body: some View {
        content(now).task(id: ends) {
            now = Date()
            for end in ends.sorted() where end > now {
                try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow + 0.05))
                guard !Task.isCancelled else { return }
                now = max(Date(), end)
            }
        }
    }
}

/// Opens the steps. Shows how far along they are, or the timer that ends next.
struct CanopyRecipeStepsRow: View {
    let recipe: UUID
    let steps: [String]

    @State private var cooking = CanopyCooking.shared

    var body: some View {
        let progress = cooking.progress(on: recipe, steps: steps)
        let ends = progress.timers.map(\.end)
        CanopyTimerClock(ends: ends) { now in
            if let next = progress.timers.filter({ $0.end > now }).min(by: { $0.end < $1.end }) {
                row(nil, next.countdown.foregroundStyle(Canopy.accent).fontWeight(.semibold))
            } else if !progress.timers.isEmpty {
                row(nil, Text("Timer done").foregroundStyle(Canopy.accent).fontWeight(.semibold))
            } else if progress.done.isEmpty {
                row("\(steps.count) step\(steps.count == 1 ? "" : "s")", nil)
            } else {
                row("\(progress.done.count) of \(steps.count)", nil)
            }
        }
    }

    private func row(_ value: String?, _ live: Text?) -> some View {
        var row = CanopyRow("How to make it", value: value, symbol: "book", showsChevron: true)
        row.liveValue = live
        return row
    }
}

/// The next timer to end, above the tabs. Opens its recipe's steps.
struct CanopyCookingBar: View {
    let running: [CanopyCooking.Running]
    /// Only the time, beside something else.
    var isCompact = false
    let open: (CanopyCooking.Running) -> Void

    var body: some View {
        CanopyTimerClock(ends: running.map(\.timer.end)) { now in
            if let next = CanopyCooking.next(in: running, at: now) { bar(next, now) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func bar(_ running: CanopyCooking.Running, _ now: Date) -> some View {
        Button { open(running) } label: {
            HStack(spacing: 10) {
                Image(systemName: "frying.pan").foregroundStyle(Canopy.accent).accessibilityHidden(true)
                if !isCompact {
                    Text(running.recipe.name.isEmpty ? "Cooking" : running.recipe.name).foregroundStyle(Canopy.ink)
                    Spacer(minLength: 4)
                }
                (now >= running.timer.end ? Text("Done") : running.timer.countdown)
                    .monospacedDigit()
                    .foregroundStyle(Canopy.accent)
                    .layoutPriority(1)
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the recipe's steps")
    }
}
