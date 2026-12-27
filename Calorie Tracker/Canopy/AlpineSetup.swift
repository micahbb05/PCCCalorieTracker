import SwiftUI

/// The welcome illustration is drawn in a fixed coordinate space so the ridges
/// meet the background at every screen width.
struct AlpineLandscape: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 360, y: size.height / 390)
            let sky = Path(CGRect(x: 0, y: 0, width: 360, height: 390))
            context.fill(sky, with: .linearGradient(
                Gradient(colors: [Canopy.head, Color(red: 0.32, green: 0.47, blue: 0.70), Color(red: 1, green: 0.8, blue: 0.64)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: 248)))
            let sun = CGPoint(x: 205, y: 219)
            context.fill(sky, with: .radialGradient(
                Gradient(colors: [.yellow.opacity(0.48), .clear]), center: sun, startRadius: 30, endRadius: 119))
            context.fill(Path(ellipseIn: CGRect(x: 159, y: 173, width: 92, height: 92)),
                         with: .color(Color(red: 1, green: 0.94, blue: 0.77)))
            var seed = 8
            func random() -> CGFloat {
                seed = seed * 16807 % 2147483647
                return CGFloat(seed) / 2147483647
            }
            for _ in 0..<52 {
                let width = random() * 1.8
                let star = CGRect(x: random() * 360, y: random() * 175, width: width, height: width)
                context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.65)))
            }
            func ridge(_ points: [CGFloat], _ color: Color) {
                var path = Path()
                for i in stride(from: 0, to: points.count, by: 2) {
                    let point = CGPoint(x: points[i], y: points[i+1])
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            ridge([0,238,72,189,91,202,139,170,175,205,187,202,228,236,310,178,360,219,360,390,0,390],
                  Color(red: 0.51, green: 0.55, blue: 0.70))
            ridge([139,170,175,205,187,202,228,236,169,214,157,199,153,202],
                  Color(red: 1, green: 0.84, blue: 0.74))
            ridge([0,186,44,215,67,211,120,239,147,234,199,259,260,226,300,229,360,193,360,390,0,390],
                  Color(red: 0.32, green: 0.43, blue: 0.63))
            func forest(_ y: CGFloat, _ height: CGFloat, _ slope: CGFloat, _ color: Color) {
                var x: CGFloat = -6
                var points: [CGFloat] = [-8,390]
                while x < 370 {
                    let base = y + sin(x / 52) * 12 + slope * (x - 180)
                    let h = (random() + 0.25) * height
                    let w = h * 0.19
                    points += [x,base]
                    ridge([x,base-h,x+w,base+8,x-w,base+8], color)
                    x += 2 + random() * 4
                }
                ridge(points + [370,390], color)
            }
            forest(264, 16, -0.19, Color(red: 0.23, green: 0.34, blue: 0.52))
            forest(300, 36, 0.19, Color(red: 0.14, green: 0.24, blue: 0.42))
            forest(337, 62, -0.14, Canopy.head)
        }
        .aspectRatio(360.0 / 390, contentMode: .fit)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The landscape across the top of a page. Where the page is wider than the picture, its sides fade out.
struct AlpineHero: View {
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let edge: Color = widthClass == .regular ? .clear : .black
        AlpineLandscape()
            .frame(maxWidth: 490)
            .mask(LinearGradient(
                stops: [.init(color: edge, location: 0), .init(color: .black, location: 0.2),
                        .init(color: .black, location: 0.8), .init(color: edge, location: 1)],
                startPoint: .leading, endPoint: .trailing))
            // Gives the words more of the screen when they are large.
            .padding(.top, typeSize.isAccessibilitySize ? -120 : 0)
    }
}

extension View {
    /// Keeps a page's main action at the bottom, with the page fading out behind it.
    func alpineBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) { bar() }
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .background {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [Canopy.head.opacity(0), Canopy.head], startPoint: .top, endPoint: .bottom)
                            .frame(height: 12)
                        Canopy.head
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                }
        }
    }
}

struct AlpinePage<Content: View>: View {
    /// Nil for a page that isn't one of the steps, and can be answered either way.
    let step: Int?
    let title: String
    let detail: String
    /// Above the title of a page that isn't one of the steps.
    var note: String? = "Optional"
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    if let note = step.map({ "Step \($0) of 3" }) ?? note {
                        Text(note).textCase(.uppercase)
                            .font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(Canopy.arc)
                    }
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(detail).foregroundStyle(Canopy.headSecondary).fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: 500, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        // Scrolled words fade out below the progress bar rather than running behind it, over the picture.
        .scrollEdgeEffectHidden(true, for: .top)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.black
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .background {
            Canopy.head.ignoresSafeArea()
                .overlay(alignment: .topTrailing) {
                    AlpineLandscape().frame(width: 320)
                        // Faded before it moves, or the fade stays behind and leaves a hard edge.
                        .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: UnitPoint(x: 0.75, y: 0.5)))
                        .offset(x: 80, y: -156)
                        .opacity(0.32)
                }
                .ignoresSafeArea()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let step {
                    HStack(spacing: 5) {
                        ForEach(1...3, id: \.self) { index in
                            Capsule().fill(index <= step ? Color.white : Color.white.opacity(0.22))
                                .frame(width: 30, height: 4)
                        }
                    }.accessibilityHidden(true)
                }
            }
        }
    }
}

struct AlpineAction: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            HStack {
                if let symbol { Image(systemName: symbol).foregroundStyle(Color(red: 0.93, green: 0.10, blue: 0.30)) }
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(Color(red: 0.10, green: 0.17, blue: 0.35))
            .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.glassProminent)
        .tint(.white)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .frame(maxWidth: 548)
    }
}

struct AlpineAmount: View {
    let title: String
    @Binding var value: Int
    var range = 0...2500
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Canopy.headSecondary)
            GlassEffectContainer {
                HStack(spacing: 12) {
                    adjust(-50)
                    CanopyNumberTextField(title: title, value: Binding(
                        get: { value },
                        set: { value = min(max($0, range.lowerBound), range.upperBound) }
                    ), focus: $editing, field: true)
                    .canopyBigNumber(48, design: .rounded)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    adjust(50)
                }
            }
            Text("calories per day").font(.subheadline).foregroundStyle(Canopy.headSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func adjust(_ delta: Int) -> some View {
        Button {
            editing = false
            value = min(max(value + delta, range.lowerBound), range.upperBound)
            Haptics.selection()
        } label: {
            Image(systemName: delta < 0 ? "minus" : "plus")
                .font(.title3.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(width: 32, height: 32)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .disabled(delta < 0 ? value <= range.lowerBound : value >= range.upperBound)
        .accessibilityLabel(delta < 0 ? "Decrease by 50" : "Increase by 50")
    }
}
