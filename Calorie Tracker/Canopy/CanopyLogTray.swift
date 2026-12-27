import SwiftUI

extension View {
    /// The bar that logs the foods picked so far, and the list of them it opens.
    /// It rides above the keyboard, so searching for the next food never hides it.
    func canopyLogTray(
        picked: Binding<[CanopyPortion]>,
        meal: Binding<MealGroup>,
        isEnabled: Bool = true,
        onSaveRecipe: @escaping (String) -> Void,
        onLog: @escaping () -> Void
    ) -> some View {
        modifier(CanopyLogTray(picked: picked, meal: meal, isEnabled: isEnabled, onSaveRecipe: onSaveRecipe, onLog: onLog))
    }
}

private struct CanopyLogTray: ViewModifier {
    @Binding var picked: [CanopyPortion]
    @Binding var meal: MealGroup
    let isEnabled: Bool
    /// Makes a recipe with this name from the picked foods.
    let onSaveRecipe: (String) -> Void
    let onLog: () -> Void

    @State private var isListing = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var calories: Int { picked.reduce(0) { $0 + $1.calories } }

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom) {
                if isEnabled, !picked.isEmpty { bar }
            }
            .fullScreenCover(isPresented: $isListing) {
                CanopyPickedList(picked: $picked, meal: $meal, onClose: { showList(false) }, onSaveRecipe: { name in
                    showList(false)
                    onSaveRecipe(name)
                }) {
                    showList(false)
                    onLog()
                }
                .presentationBackground(.clear)
            }
    }

    /// The list slides itself in and out, so the cover around it just appears.
    private func showList(_ isShown: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isListing = isShown }
    }

    /// One capsule. At accessibility text sizes the meal moves to the list of picked foods, so Log gets the room.
    private var bar: some View {
        Group {
            if typeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    countButton.dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    logButton
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(10)
                .glassEffect(.regular, in: .rect(cornerRadius: 36, style: .continuous))
            } else {
                HStack(spacing: 8) {
                    countButton
                    mealMenu
                    logButton
                }
                .padding(8)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .canopyPadFloating()
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var countButton: some View {
        Button {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            showList(true)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "checkmark").font(.footnote.weight(.bold))
                Text(picked.count.formatted())
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(Canopy.accent)
            .padding(.horizontal, 14)
            .frame(minHeight: typeSize.isAccessibilitySize ? 60 : 48)
            .background(Canopy.picked, in: .capsule)
            .contentShape(.capsule)
        }
        .canopyTap(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("\(picked.count) \(picked.count == 1 ? "food" : "foods") picked")
        .accessibilityHint("Shows the foods to log")
    }

    private var mealMenu: some View {
        Menu {
            Picker("Meal", selection: Binding(get: { meal }, set: { meal = $0; Haptics.selection() })) {
                ForEach(MealGroup.logDisplayOrder) { Label($0.title, systemImage: Canopy.symbol(for: $0)).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: Canopy.symbol(for: meal))
                Text(meal.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(Canopy.foodHeading(meal))
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Canopy.fill, in: .capsule)
            .contentShape(.capsule)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Meal")
        .accessibilityValue(meal.title)
    }

    private var logButton: some View {
        Button(action: onLog) {
            HStack(spacing: 5) {
                Text("Log")
                Text(calories.formatted()).monospacedDigit().contentTransition(.numericText())
                CanopyLargeTextOnly { Text("cal") }
            }
            .font(typeSize.isAccessibilitySize ? .headline.weight(.bold) : .headline)
            .lineLimit(1)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 0.8)
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 48 : nil)
            .padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .accessibilityLabel("Log \(calories.formatted()) calories to \(meal.title.lowercased())")
    }
}

/// Everything picked to log, to check, correct or take out. Only as tall as its foods.
///
/// A glass panel rather than a system sheet: a sheet shifts for a moment whenever it changes
/// height, which made the Log button dip each time a food was removed. This one is held by its
/// bottom edge, so only its top moves.
private struct CanopyPickedList: View {
    @Binding var picked: [CanopyPortion]
    @Binding var meal: MealGroup
    let onClose: () -> Void
    let onSaveRecipe: (String) -> Void
    let onLog: () -> Void

    @State private var isShown = false
    @State private var isNaming = false
    @State private var recipeName = ""
    @State private var drag: CGFloat = 0
    @State private var rowsHeight: CGFloat = 0
    @State private var panelHeight: CGFloat = 800
    @Environment(\.canopyAmountDraft) private var amountDraft
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let margin: CGFloat = 8
    private static let shape = RoundedRectangle(cornerRadius: 46, style: .continuous)

    var body: some View {
        GeometryReader { screen in
            ZStack(alignment: .bottom) {
                Color.black.opacity(isShown ? 0.25 : 0)
                    .ignoresSafeArea()
                    .contentShape(.rect)
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                panel(tallest: screen.size.height - (typeSize.isAccessibilitySize ? 330 : 190))
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { panelHeight = $0 }
                    .padding(Self.margin)
                    .canopyPadFloating()
                    .offset(y: isShown ? drag : panelHeight + 60)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .tint(Canopy.accent)
        .accessibilityAction(.escape) { close() }
        .onAppear { withAnimation(.snappy) { isShown = true } }
        .onChange(of: picked.isEmpty) { _, isEmpty in if isEmpty { close() } }
        .alert("Save as recipe", isPresented: $isNaming) {
            TextField("Recipe name", text: $recipeName)
                .textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = recipeName
                close { onSaveRecipe(name) }
            }
            .disabled(recipeName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func close(then action: (() -> Void)? = nil) {
        guard isShown else { return }
        withAnimation(.snappy(duration: 0.28)) { isShown = false } completion: { (action ?? onClose)() }
    }

    private func panel(tallest: CGFloat) -> some View {
        VStack(spacing: 0) {
            header
                .contentShape(.rect)
                .gesture(dragToClose)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(picked) { portion in
                        row(portion).transition(.opacity)
                    }
                }
                .padding(.horizontal, 20)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    if rowsHeight == 0 { rowsHeight = height } else { withAnimation(.snappy) { rowsHeight = height } }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(height: min(rowsHeight, max(tallest - (picked.count > 1 ? 48 : 0), 120)))
            // One food is nothing to combine.
            if picked.count > 1 { saveRecipeButton }
            CanopyLargeTextOnly {
                CanopyMealLine(meal: $meal)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            }
            logButton
        }
        .clipShape(Self.shape)
        // Frosted with the page colour, enough to read on while the screen still shows through.
        .glassEffect(.regular.tint(Canopy.background.opacity(0.4)), in: Self.shape)
    }

    private var dragToClose: some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { drag = max(0, $0.translation.height) }
            .onEnded { value in
                if value.predictedEndTranslation.height > 140 {
                    close()
                } else {
                    withAnimation(.snappy) { drag = 0 }
                }
            }
    }

    private var saveRecipeButton: some View {
        Button {
            recipeName = ""
            isNaming = true
        } label: {
            Label("Save as recipe", systemImage: "book.closed")
                .fontWeight(.medium)
                .foregroundStyle(Canopy.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
        }
        .canopyTap(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private var logButton: some View {
        let calories = picked.reduce(0) { $0 + $1.calories }
        return Button { close(then: onLog) } label: {
            CanopyActionText(title: typeSize.isAccessibilitySize ? "Log \(calories.formatted()) cal" : "Log \(calories.formatted()) to \(meal.title.lowercased())")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .canopyTap(.glassProminent)
        .tint(Canopy.button)
        .controlSize(.large)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("\(picked.count) \(picked.count == 1 ? "food" : "foods") to log")
                .font(.headline)
                .foregroundStyle(Canopy.ink)
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Canopy.ink)
                    .frame(width: 44, height: 44)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .canopyTap(.plain)
            .accessibilityLabel("Close")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    private func row(_ portion: CanopyPortion) -> some View {
        HStack(spacing: 12) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) { details(portion) }
                Spacer(minLength: 0)
            } else {
                details(portion)
            }
            removeButton(portion)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func details(_ portion: CanopyPortion) -> some View {
        Text(portion.food.name)
            .fontWeight(.medium)
            .foregroundStyle(Canopy.ink)
            .canopyLineLimit(2)
        CanopyRowSpacer(minLength: 0)
        if portion.food.recipe == nil {
            CanopyServingButton(
                name: portion.food.name,
                amount: portion.amount,
                unit: portion.food.servingUnit,
                caloriesPerUnit: portion.food.calories / portion.food.servingAmount,
                requiresConfirmation: true,
                look: .quiet,
                onDraft: { amount in
                    amountDraft?.portion = amount.map { CanopyPortion(portion.food, amount: $0) }
                },
                servingSize: portion.food.servingAmount,
                servingCount: portion.food.servingCount,
                units: portion.food.units,
                onChangeUnit: !portion.food.isNew ? nil : { change in
                    guard let index = picked.firstIndex(where: { $0.id == portion.id }) else { return }
                    withAnimation(.snappy) { picked[index].changeUnit(change) }
                }
            ) { amount in
                guard let index = picked.firstIndex(where: { $0.id == portion.id }) else { return }
                withAnimation(.snappy) { picked[index].amount = amount }
            }
        } else {
            Text(CanopyUnit(portion.food.servingUnit).text(portion.amount))
                .font(.subheadline)
                .foregroundStyle(Canopy.secondary)
                .canopyLineLimit(1)
        }
        Text(typeSize.isAccessibilitySize ? "\(portion.calories.formatted()) cal" : portion.calories.formatted())
            .monospacedDigit()
            .foregroundStyle(Canopy.ink)
            .contentTransition(.numericText())
    }

    private func removeButton(_ portion: CanopyPortion) -> some View {
        Button {
            withAnimation(.snappy) { picked.removeAll { $0.id == portion.id } }
            Haptics.removal()
        } label: {
            Image(systemName: "minus")
                .font(.subheadline.weight(.bold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(portion.food.name)")
    }
}
