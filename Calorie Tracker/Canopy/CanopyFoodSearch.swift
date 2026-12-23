import SwiftUI

/// Search on navy, with AI inside the field and the barcode and camera buttons beside it.
struct CanopySearchBar: View {
    @Binding var text: String
    @Binding var isAI: Bool
    var isTyping: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onBarcode: () -> Void
    let onPhoto: (PlateImagePickerView.Source) -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: isAI ? "sparkles" : "magnifyingglass")
                        .foregroundStyle(isAI ? Canopy.arc : Canopy.headSecondary)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                    TextField(
                        "Search",
                        text: $text,
                        prompt: Text(isAI ? "Describe what you ate" : "Search foods").foregroundStyle(Canopy.headSecondary)
                    )
                    .foregroundStyle(.white)
                    .focused(isTyping)
                    .submitLabel(isAI ? .go : .search)
                    .autocorrectionDisabled(!isAI)
                    .onSubmit(onSubmit)
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Canopy.headSecondary)
                    }
                    Button {
                        withAnimation(.snappy) { isAI.toggle() }
                        if isAI { isTyping.wrappedValue = true }
                        Haptics.selection()
                    } label: {
                        Text("AI")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(isAI ? Canopy.head : .white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(isAI ? Canopy.arc : .white.opacity(0.16), in: .capsule)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Estimate with AI")
                    .accessibilityAddTraits(isAI ? .isSelected : [])
                }
                .buttonStyle(.plain)
                .padding(.leading, 14)
                .padding(.trailing, 7)
                .frame(height: 46)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button("Scan a barcode", systemImage: "barcode.viewfinder", action: { Haptics.impact(.light); onBarcode() })
                    .labelStyle(CanopyRoundGlass())
                    .accessibilityLabel("Scan a barcode")
                Menu {
                    Button("Take photo", systemImage: "camera") { Haptics.impact(.light); onPhoto(.camera) }
                    Button("Choose from library", systemImage: "photo.on.rectangle") { Haptics.impact(.light); onPhoto(.photoLibrary) }
                } label: {
                    Label("Use a photo", systemImage: "camera").labelStyle(CanopyRoundGlass())
                }
                .accessibilityLabel("Use a photo")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .environment(\.colorScheme, .dark)
        // Outside the dark environment, so it is the same navy as the header below.
        .background(Canopy.head)
    }
}

private struct CanopyRoundGlass: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
    }
}

/// A food to pick, with its serving always one tap away.
struct CanopyPickRow: View {
    let food: CanopyFood
    @Binding var picked: [CanopyPortion]

    private var index: Int? { picked.firstIndex { $0.id == food.id } }

    var body: some View {
        let portion = index.map { picked[$0] } ?? CanopyPortion(food)
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Group {
                        if index != nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Canopy.accent, in: .circle)
                        } else {
                            FoodLogIconView(token: FoodIconMLMapper.icon(for: food.name), accent: Canopy.accent, size: 26)
                                .frame(width: 38, height: 38)
                                .background(Canopy.fill, in: .circle)
                        }
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.name)
                            .foregroundStyle(Canopy.ink)
                            .lineLimit(2)
                        Text(["\(portion.calories.formatted()) cal", food.source].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Canopy.secondary)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(index != nil ? .isSelected : [])

            CanopyServingButton(
                name: food.name,
                amount: portion.amount,
                unit: food.servingUnit,
                caloriesPerUnit: food.calories / food.servingAmount,
                recent: food.recentAmounts
            ) { amount in
                withAnimation(.snappy) {
                    if let index { picked[index].amount = amount } else { picked.append(CanopyPortion(food, amount: amount)) }
                }
            }
            .layoutPriority(1)
        }
    }

    private func toggle() {
        withAnimation(.snappy) {
            if let index { picked.remove(at: index) } else { picked.append(CanopyPortion(food)) }
        }
        Haptics.selection()
    }
}

/// Matches from your own foods, then packaged foods.
struct CanopySearchResults<RowMenu: View>: View {
    let query: String
    let library: CanopyFoodLibrary
    let packaged: CanopyPackagedSearch
    @Binding var picked: [CanopyPortion]
    let onEstimate: () -> Void
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    var body: some View {
        let mine = CanopyFoodLibrary.matches(library.foods, query: query)
        let isDone = packaged.state == .loaded || packaged.state == .failed || query.count < 3
        if mine.isEmpty, isDone, packaged.foods.isEmpty { estimateRow }
        if !mine.isEmpty {
            CanopySectionTitle(title: "Your foods and recipes")
            ForEach(mine.prefix(8)) { food in
                CanopyPickRow(food: food, picked: $picked).contextMenu { rowMenu(food) }
            }
        }
        if query.count >= 3 {
            CanopySectionTitle(title: "Packaged foods")
            switch packaged.state {
            case .idle, .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Searching…").foregroundStyle(Canopy.secondary)
                }
                .listRowSeparator(.hidden)
            case .failed:
                note("Packaged foods couldn't load. Check your connection.")
            case .loaded where packaged.foods.isEmpty:
                note("No packaged foods match.")
            case .loaded:
                ForEach(packaged.foods) { food in
                    CanopyPickRow(food: food, picked: $picked).contextMenu { rowMenu(food) }
                }
            }
        }
        if !(mine.isEmpty && isDone && packaged.foods.isEmpty) { estimateRow }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Canopy.secondary)
    }

    private var estimateRow: some View {
        Button(action: onEstimate) {
            CanopyRow(
                "Estimate “\(query)” with AI",
                subtitle: "Works out the calories and nutrients",
                symbol: "sparkles",
                showsChevron: true
            )
        }
        .canopyTap(.plain)
    }
}

/// The camera, looking for a barcode.
struct CanopyBarcodeScreen: View {
    let isLookingUp: Bool
    let didScan: Bool
    var message: String?
    let onScan: (String) -> Void

    var body: some View {
        BarcodeScannerView(onScan: onScan, didScan: didScan)
            .ignoresSafeArea()
            .overlay(alignment: .bottom) {
                HStack(spacing: 10) {
                    if isLookingUp { ProgressView() }
                    Text(isLookingUp ? "Looking up nutrition…" : message ?? "Point the camera at a barcode")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 24)
            }
            .navigationTitle("Barcode")
            .navigationBarTitleDisplayMode(.inline)
    }
}
