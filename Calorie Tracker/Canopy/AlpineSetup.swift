import SwiftUI

/// The welcome illustration is drawn in a fixed coordinate space so the ridges
/// meet the background at every screen width.
struct AlpineLandscape: View {
    /// Fills the space it's given with more hills and sky, instead of keeping its shape.
    var isWide = false

    var body: some View {
        if isWide {
            scene
        } else {
            scene.aspectRatio(360.0 / 390, contentMode: .fit)
        }
    }

    private var scene: some View {
        // Read here, as a canvas doesn't notice by itself that the theme was changed.
        let colors = CanopyThemeStore.current
        return Canvas { context, size in
            var left: CGFloat = 0
            var right: CGFloat = 360
            var top: CGFloat = 0
            if isWide {
                let scale = max(1, min(1.8, size.height / 340))
                left = 180 - size.width / scale / 2
                right = 180 + size.width / scale / 2
                // Ends just under the front trees, where all of it is the page's own color.
                top = 380 - size.height / scale
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -left, y: -top)
            } else {
                context.scaleBy(x: size.width / 360, y: size.height / 390)
            }
            let width = right - left
            let sky = Path(CGRect(x: left, y: top, width: width, height: 390 - top))
            context.fill(sky, with: .linearGradient(
                Gradient(colors: [colors.head, colors.alpine.sky, colors.alpine.horizon]),
                startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: 248)))
            let sun = CGPoint(x: 205, y: 219)
            context.fill(sky, with: .radialGradient(
                Gradient(colors: [.yellow.opacity(0.48), .clear]), center: sun, startRadius: 30, endRadius: isWide ? 170 : 119))
            context.fill(Path(ellipseIn: CGRect(x: 159, y: 173, width: 92, height: 92)),
                         with: .color(colors.alpine.sun))
            var seed = 8
            func random() -> CGFloat {
                seed = seed * 16807 % 2147483647
                return CGFloat(seed) / 2147483647
            }
            for _ in 0..<Int(52 * width / 360) {
                let dot = random() * 1.8
                let star = CGRect(x: left + random() * width, y: top + random() * (175 - top), width: dot, height: dot)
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
            /// The hills in the middle, and the ones that only a wide scene has room for.
            func skyline(_ before: [CGFloat], _ middle: [CGFloat], _ after: [CGFloat], _ color: Color) {
                ridge(isWide ? before + middle + after + [980,390,-640,390] : middle + [360,390,0,390], color)
            }
            skyline([-640,215,-540,182,-470,222,-395,196,-330,232,-255,180,-200,208,-150,190,-70,232],
                    [0,238,72,189,91,202,139,170,175,205,187,202,228,236,310,178,360,219],
                    [410,232,480,186,530,212,575,196,650,236,730,188,800,222,870,196,980,230],
                    colors.alpine.farRidge)
            if isWide {
                ridge([-255,180,-200,208,-222,212,-236,198,-240,203], colors.alpine.sunlitRidge)
                ridge([480,186,410,232,445,222,462,204,468,207], colors.alpine.sunlitRidge)
            }
            ridge([139,170,175,205,187,202,228,236,169,214,157,199,153,202],
                  colors.alpine.sunlitRidge)
            skyline([-640,230,-530,200,-440,238,-350,212,-260,250,-165,205,-95,222,-25,174],
                    [0,186,44,215,67,211,120,239,147,234,199,259,260,226,300,229,360,193],
                    [392,178,455,224,520,208,610,246,700,206,790,236,880,198,980,225],
                    colors.alpine.nearRidge)
            /// How far along a slope a tree stands. A wide scene's slopes turn back at each end, so they never leave the picture.
            func along(_ x: CGFloat) -> CGFloat {
                guard isWide else { return x - 180 }
                let turn = (x + 7200).truncatingRemainder(dividingBy: 720)
                return turn <= 360 ? turn - 180 : 540 - turn
            }
            func forest(_ y: CGFloat, _ height: CGFloat, _ slope: CGFloat, _ color: Color) {
                var x = left - 6
                var points: [CGFloat] = [left - 8,390]
                while x < right + 10 {
                    let base = y + sin(x / 52) * 12 + slope * along(x)
                    let h = (random() + 0.25) * height
                    let w = h * 0.19
                    points += [x,base]
                    ridge([x,base-h,x+w,base+8,x-w,base+8], color)
                    x += 2 + random() * 4
                }
                ridge(points + [right + 10,390], color)
            }
            forest(264, 16, -0.19, colors.alpine.farForest)
            forest(300, 36, 0.19, colors.alpine.nearForest)
            forest(337, 62, -0.14, colors.head)
        }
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

/// The picture above a page's words. On an iPad it fills the screen, down to the words, and `phone` is the page elsewhere.
struct AlpineScenePage<Words: View, Phone: View>: View {
    @ViewBuilder let words: Words
    @ViewBuilder let phone: Phone
    @Environment(\.horizontalSizeClass) private var widthClass

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad, widthClass == .regular {
            GeometryReader { page in
                let bar = page.safeAreaInsets.top
                ScrollView {
                    VStack(spacing: 0) {
                        AlpineLandscape(isWide: true)
                            .frame(minHeight: 260, maxHeight: .infinity)
                        words.fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: page.size.height + bar)
                    // Behind the bar and the clock too.
                    .padding(.top, -bar)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeEffectHidden(true, for: .top)
            }
        } else {
            ScrollView { phone }
        }
    }
}

/// The first page's picture and words.
struct AlpineWelcome: View {
    /// On two lines, or one on an iPad.
    var title = "Your goals,\nyour pace."
    var detail = "Choose a daily calorie target or let it adjust with your activity."

    var body: some View {
        AlpineScenePage {
            words(title.replacing("\n", with: " "))
        } phone: {
            VStack(spacing: 12) {
                AlpineHero()
                    .padding(.top, -60)
                words(title)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func words(_ title: String) -> some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.system(.largeTitle, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .foregroundStyle(Canopy.headSecondary)
                .frame(maxWidth: 330)
                .padding(.horizontal, 24)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 20)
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

/// Where a page is among the ones that count as steps.
struct AlpineProgress {
    let step: Int
    var count = 7
    /// Says "Step 1 of 7" above the title, besides the bars.
    var isNamed = true
}

struct AlpinePage<Content: View>: View {
    /// Nil for a page that isn't one of the steps, and can be answered either way.
    let progress: AlpineProgress?
    let title: String
    var detail = ""
    /// Above the title of a page that isn't one of the steps.
    var note: String? = "Optional"
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    if let note = progress.flatMap({ $0.isNamed ? "Step \($0.step) of \($0.count)" : nil }) ?? note {
                        Text(note).textCase(.uppercase)
                            .font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(Canopy.arc)
                    }
                    Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    if !detail.isEmpty {
                        Text(detail).foregroundStyle(Canopy.headSecondary).fixedSize(horizontal: false, vertical: true)
                    }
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
                if let progress {
                    HStack(spacing: 5) {
                        ForEach(1...progress.count, id: \.self) { index in
                            Capsule().fill(index <= progress.step ? Color.white : Color.white.opacity(0.22))
                                // Seven still fit beside the back button on the narrowest iPhone.
                                .frame(width: 21, height: 4)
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
                if let symbol { Image(systemName: symbol).foregroundStyle(Canopy.alpine.healthSymbol) }
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(Canopy.alpine.action)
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
                        // Zero is an empty box.
                        set: { value = $0 == 0 ? 0 : min(max($0, range.lowerBound), range.upperBound) }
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
