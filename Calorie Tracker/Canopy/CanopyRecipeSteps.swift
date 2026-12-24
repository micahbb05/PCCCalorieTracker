import SwiftUI

/// How to make a recipe. Tap a step to tick it off while cooking.
struct CanopyRecipeSteps: View {
    let steps: [String]
    let page: URL?

    @State private var done: Set<Int> = []

    var body: some View {
        List {
            Group {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    row(index, step)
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
        .sensoryFeedback(.selection, trigger: done)
    }

    private func row(_ index: Int, _ step: String) -> some View {
        let isDone = done.contains(index)
        return Button {
            withAnimation(.snappy) { done.formSymmetricDifference([index]) }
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
                Text(step)
                    .foregroundStyle(isDone ? Canopy.secondary : Canopy.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(index + 1). \(step)")
        .accessibilityAddTraits(isDone ? .isSelected : [])
    }
}
