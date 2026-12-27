import SwiftUI

/// Shown once to people who finished setup before version 2.0.
struct CanopyWhatsNew: View {
    enum Page: Hashable { case color, bigDays, food, menu, sharing }

    static let seenKey = "whatsNewSeen"

    static func isDue(_ defaults: UserDefaults = .standard) -> Bool {
        AppUI.isCanopy && defaults.bool(forKey: "hasCompletedOnboarding") && defaults.string(forKey: seenKey) == nil
    }

    static func markSeen(_ defaults: UserDefaults = .standard) { defaults.set("2.0", forKey: seenKey) }

    /// The question about sharing is left out when another device has already answered it.
    static func pages(hasAnsweredSharing: Bool) -> [Page] {
        [.color, .bigDays, .food, .menu] + (hasAnsweredSharing ? [] : [.sharing])
    }

    let onFinish: () -> Void
    @State private var path: [Page] = []
    @State private var pages = Self.pages(hasAnsweredSharing: FoodSharing.hasAnswered())

    var body: some View {
        NavigationStack(path: $path) {
            AlpineWelcome(
                title: "A new look for\nthe same log.",
                detail: "Welcome to version 2.0. Your food, recipes and goals are all still here."
            )
            .background(Canopy.head.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { CanopySetupTitle() }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { Button("Skip", action: onFinish) }
            }
            .alpineBar {
                AlpineAction(title: "Continue") { path = [pages[0]] }
                    // The button is 360 wide on an iPad.
                    .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 404 : .infinity)
                    .padding(.bottom, 10)
            }
            .navigationDestination(for: Page.self) { AnyView(screen($0)) }
        }
        .foregroundStyle(.white)
        .canopyAlwaysDark()
        .tint(Canopy.arc)
    }

    @ViewBuilder
    private func screen(_ page: Page) -> some View {
        let progress = AlpineProgress(step: (pages.firstIndex(of: page) ?? 0) + 1, count: pages.count, isNamed: false)
        let next = { advance(from: page) }
        switch page {
        case .color: CanopyColorPage(progress: progress, onContinue: next)
        case .bigDays: CanopyBigDaysPage(progress: progress, onContinue: next)
        case .food: CanopyQuickerFoodPage(progress: progress, onContinue: next)
        case .menu: CanopyMenuQuestion(progress: progress, isReturning: true, onAnswer: next)
        case .sharing: CanopySharingQuestion(progress: progress) { _ in next() }
        }
    }

    private func advance(from page: Page) {
        guard let index = pages.firstIndex(of: page), index + 1 < pages.count else { return onFinish() }
        // Set whole, so a second quick tap doesn't open the page twice.
        path = Array(pages[...(index + 1)])
    }
}

/// Picks the theme. The page changes with it right away; the app icon waits for the end, since iOS shows an alert then.
struct CanopyColorPage: View {
    let progress: AlpineProgress
    let onContinue: () -> Void

    var body: some View {
        AlpinePage(progress: progress, title: "Pick your color", detail: "The whole app and its icon follow. You can change it anytime in Settings.", note: nil) {
            VStack(spacing: 10) {
                CanopyTodayPicture()
                CanopyThemePicker(ring: Canopy.arc)
                Text(CanopyThemeStore.shared.theme.title).font(.headline).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .alpineBar { AlpineAction(title: "Continue", action: onContinue) }
    }
}

/// Asks whether to show PCC's dining menu, which is otherwise only in Settings.
struct CanopyMenuQuestion: View {
    let progress: AlpineProgress
    /// Came from a version that always had the menu.
    let isReturning: Bool
    let onAnswer: () -> Void
    @AppStorage(CanopyMenuStore.enabledKey) private var isEnabled = false
    /// As it was when the page opened, so the words don't change while the page is leaving.
    @State private var wasEnabled = UserDefaults.standard.bool(forKey: CanopyMenuStore.enabledKey)

    var body: some View {
        AlpinePage(progress: progress, title: "Do you eat at PCC?", detail: detail, note: nil) {
            example
            Text("You can change this anytime in Settings.")
                .font(.footnote).foregroundStyle(Canopy.headSecondary)
        }
        .foregroundStyle(.white)
        .alpineBar {
            VStack(spacing: 0) {
                AlpineAction(title: wasEnabled ? "Keep the menu" : "Turn on the menu") { answer(true) }
                Button(wasEnabled ? "Turn it off" : "Not now") { answer(false) }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.bottom, 10)
        }
    }

    private var detail: String {
        if wasEnabled { return "The dining menu is a tab on the Add page." }
        return isReturning
            ? "The dining menu is now a tab on the Add page. It’s off until you turn it on."
            : "Get the dining menu on the Add page and log your meal straight from it."
    }

    private func answer(_ shows: Bool) {
        isEnabled = shows
        onAnswer()
    }

    private var example: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(CanopyAddView.Shelf.allCases) { shelf in
                    let isMenu = shelf == .menu
                    Text(shelf.rawValue)
                        .font(.footnote.weight(isMenu ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(isMenu ? Color.white.opacity(0.22) : .clear, in: .capsule)
                }
            }
            .padding(3)
            .background(.white.opacity(0.1), in: .capsule)
            .padding(.bottom, 6)
            CanopyExampleFood(name: "Grilled Chicken", amount: "1 serving", calories: 180)
            CanopyExampleFood(name: "Mashed Potatoes", amount: "1 serving", calories: 160)
            CanopyExampleFood(name: "Green Beans", amount: "1 serving", calories: 40, isLast: true)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .alpineCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example of the Menu tab on the Add page, with foods and their calories")
    }
}

private struct CanopyBigDaysPage: View {
    let progress: AlpineProgress
    let onContinue: () -> Void

    var body: some View {
        AlpinePage(progress: progress, title: "Room for big days", detail: "Two new ways to plan for them. Both are in Goals.", note: nil) {
            VStack(alignment: .leading, spacing: 16) {
                week
                AlpinePoint(title: "Save up", detail: "Birthday on Saturday? Eat a little less on the days around it, and have more that day.")
            }
            .alpineCard()
            AlpinePoint(title: "Take a break", detail: "On vacation, eat about what you burn. Your usual goal comes back the day after.")
                .alpineCard()
        }
        .foregroundStyle(.white)
        .alpineBar { AlpineAction(title: "Continue", action: onContinue) }
    }

    /// 50 less on six days makes 300 more on Saturday.
    private var week: some View {
        HStack(alignment: .bottom, spacing: 7) {
            ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { day in
                let isBig = day == "Sat", goal = isBig ? 2050 : 1700
                VStack(spacing: 5) {
                    Text(goal.formatted()).monospacedDigit().fixedSize()
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isBig ? Canopy.arc : Color.white.opacity(0.2))
                        .frame(height: CGFloat(goal) / 2050 * 92)
                    Text(day).foregroundStyle(isBig ? Color.white : Canopy.headSecondary)
                }
                .font(.system(size: 12.5, weight: isBig ? .semibold : .regular))
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example week: a goal of 1,700 calories each day, and 2,050 on Saturday")
    }
}

private struct CanopyQuickerFoodPage: View {
    let progress: AlpineProgress
    let onContinue: () -> Void

    var body: some View {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        AlpinePage(progress: progress, title: "Quicker to add food", detail: "About 14,000 foods are now on your \(device), so they show up as you type.", note: nil) {
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Canopy.headSecondary)
                    Text("chicken br")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 42)
                .background(.white.opacity(0.1), in: .capsule)
                .padding(.bottom, 6)
                CanopyExampleFood(name: "Chicken Breast, cooked", amount: "3 oz", calories: 128)
                CanopyExampleFood(name: "Chicken Breast, raw", amount: "4 oz", calories: 136, isLast: true)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .alpineCard()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Example of a search with foods and their calories")
            VStack(alignment: .leading, spacing: 16) {
                AlpinePoint(title: "Log from your Apple Watch", detail: "What you usually eat at that time of day is one tap away.")
                AlpinePoint(title: "Cook from the steps", detail: "Follow a recipe as you cook, with its timers on your Lock Screen.")
            }
        }
        .foregroundStyle(.white)
        .alpineBar { AlpineAction(title: "Continue", action: onContinue) }
    }
}

// MARK: - Pieces

/// A heading with a sentence under it.
struct AlpinePoint: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(Canopy.headSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CanopyExampleFood: View {
    let name: String
    let amount: String
    let calories: Int
    var isLast = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(name).layoutPriority(1)
            Text(amount).font(.subheadline).foregroundStyle(Canopy.headSecondary)
            Spacer(minLength: 0)
            Text(calories.formatted()).monospacedDigit().layoutPriority(1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.top, 11)
        .padding(.bottom, isLast ? 0 : 11)
        .overlay(alignment: .bottom) {
            if !isLast { Rectangle().fill(.white.opacity(0.14)).frame(height: 0.7) }
        }
    }
}

extension View {
    /// The see-through box setup puts things in.
    fileprivate func alpineCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 22))
    }
}

/// The top of Today in the picked theme, light or dark like the app will be.
private struct CanopyTodayPicture: View {
    @Environment(\.phoneColorScheme) private var phone

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "sunrise")
                    Text("Breakfast")
                    Spacer()
                    Text("410").foregroundStyle(Canopy.ink)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Canopy.breakfast.text)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Canopy.breakfast.bar)
                row("Latte", "12 fl oz", 130)
                row("Blueberries", "100 g", 60)
                row("Oatmeal", "1 bowl", 220)
            }
            .background(Canopy.mealCard, in: .rect(cornerRadius: 16, style: .continuous))
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .padding(12)
            .background(Canopy.background, in: .rect(topLeadingRadius: 22, topTrailingRadius: 22))
        }
        .background(Canopy.head)
        .clipShape(.rect(cornerRadius: 30, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .frame(maxWidth: 290)
        .environment(\.colorScheme, phone ?? .light)
        .accessibilityHidden(true)
    }

    private var header: some View {
        VStack(spacing: 0) {
            Text("Today").font(.system(size: 15, weight: .semibold)).padding(.top, 14)
            ZStack(alignment: .bottom) {
                let style = StrokeStyle(lineWidth: 8, lineCap: .round)
                ZStack {
                    Circle().trim(from: 0.5, to: 1).stroke(Canopy.headTrack, style: style)
                    Circle().trim(from: 0.5, to: 0.77).stroke(Canopy.arc, style: style)
                }
                .frame(width: 168, height: 168)
                // Only the top half of the circle is drawn.
                .frame(height: 88, alignment: .top)
                VStack(spacing: 0) {
                    Text("815").font(.system(size: 38, weight: .semibold))
                    Text("calories left").font(.system(size: 12)).foregroundStyle(Canopy.headSecondary)
                }
            }
            .padding(.top, 12)
            HStack(spacing: 14) {
                nutrient("Protein", "48 / 150 g", 0.32, Canopy.protein)
                nutrient("Carbs", "132 / 200 g", 0.66, Canopy.carbs)
                nutrient("Fat", "23 / 60 g", 0.38, Canopy.fat)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
    }

    private func nutrient(_ name: String, _ amount: String, _ part: CGFloat, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).foregroundStyle(Canopy.headSecondary)
            Capsule().fill(Canopy.headTrack).frame(height: 4)
                .overlay { GeometryReader { Capsule().fill(color).frame(width: $0.size.width * part) } }
            Text(amount)
        }
        .font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ name: String, _ amount: String, _ calories: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(name).foregroundStyle(Canopy.ink)
            Text(amount).font(.system(size: 13)).foregroundStyle(Canopy.secondary)
            Spacer()
            Text("\(calories)").foregroundStyle(Canopy.ink)
        }
        .font(.system(size: 15))
        .padding(.horizontal, 14)
        .frame(height: 36)
    }
}
