import SwiftUI

/// The goal itself, on a device that can only look at it.
struct CanopySharedPlan: View {
    struct Days {
        let title: String
        let detail: String
        /// See `GoalDays`.
        let days: Int
    }

    let symbol: String
    let title: String
    let detail: String
    let basis: String
    /// The days with a goal of their own.
    let days: Days?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Canopy.button, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title2.weight(.semibold)).foregroundStyle(Canopy.ink)
                    Text(detail).font(.subheadline).foregroundStyle(Canopy.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            line
            fact("Daily goal", basis)
            if let days {
                line
                fact(days.title, days.detail)
                week(days.days)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Canopy.fill, in: .rect(cornerRadius: 20))
    }

    private var line: some View { Rectangle().fill(Canopy.ink.opacity(0.08)).frame(height: 1) }

    private func fact(_ title: String, _ value: String) -> some View {
        CanopyFittingRow {
            Text(title).foregroundStyle(Canopy.secondary)
        } trailing: {
            Text(value).fontWeight(.medium).foregroundStyle(Canopy.ink)
        }
        .accessibilityElement(children: .combine)
    }

    /// The title says which days they are, so this is only to look at.
    private func week(_ days: Int) -> some View {
        let calendar = CalorieModelEngine.calendar
        return HStack(spacing: 6) {
            ForEach(GoalDays.weekdays(calendar), id: \.self) { weekday in
                let isOn = GoalDays.contains(days, weekday)
                Text(calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(isOn ? .white : Canopy.secondary)
                    .frame(width: 32, height: 32)
                    .background(isOn ? Canopy.button : Canopy.background, in: .circle)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The settings around the goal, with the ones in use in color.
struct CanopySharedSettings: View {
    struct Setting: Identifiable {
        let title: String
        let value: String
        var detail: String?
        let symbol: String
        /// Nil when it's a choice that is never off.
        let isOn: Bool?
        var id: String { title }
    }

    let settings: [Setting]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width

    /// The last line's tiles share its width, so none is left beside a gap.
    private var lines: [[Setting]] {
        let count = typeSize.isAccessibilitySize ? 1 : width == .regular ? 3 : 2
        return stride(from: 0, to: settings.count, by: count).map { Array(settings[$0..<min($0 + count, settings.count)]) }
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(lines, id: \.first?.id) { line in
                HStack(spacing: 8) { ForEach(line) { tile($0) } }
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ setting: Setting) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: setting.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(setting.isOn == true ? Canopy.accent : Canopy.secondary)
                .frame(height: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(setting.title).font(.subheadline).foregroundStyle(Canopy.secondary)
                Text(setting.value)
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(setting.isOn == false ? Canopy.secondary : Canopy.ink)
                if let detail = setting.detail {
                    Text(detail).font(.footnote).foregroundStyle(Canopy.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(setting.isOn == true ? Canopy.picked : Canopy.fill, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
