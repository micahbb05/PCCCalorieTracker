import SwiftUI

/// A month to pick one day from. The system's calendar always marks the picked day in black.
struct CanopyDayPicker: View {
    @Binding var day: Date
    /// Today, and the earliest day that can be picked.
    let first: Date
    let calendar: Calendar

    @State private var month: Date

    init(day: Binding<Date>, first: Date, calendar: Calendar) {
        _day = day
        self.first = first
        self.calendar = calendar
        _month = State(initialValue: Self.start(of: day.wrappedValue, calendar))
    }

    private static func start(of date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// The month's days, after a gap for the weekdays before it begins.
    private var cells: [Date?] {
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        let gap = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: gap) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month) }
    }

    private var weekdays: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols, start = calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }

    var body: some View {
        let cells = cells
        VStack(spacing: 10) {
            HStack(spacing: 20) {
                Text(text(month, .dateTime.month(.wide).year()))
                    .font(.headline)
                    .foregroundStyle(Canopy.ink)
                    .contentTransition(.numericText())
                Spacer()
                Button("Previous month", systemImage: "chevron.backward") { move(by: -1) }
                    .disabled(month <= Self.start(of: first, calendar))
                Button("Next month", systemImage: "chevron.forward") { move(by: 1) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .frame(minHeight: 36)
            Grid(horizontalSpacing: 0, verticalSpacing: 4) {
                GridRow {
                    ForEach(Array(weekdays.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.footnote)
                            .foregroundStyle(Canopy.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                // Always six weeks, so the rows below stay put from month to month.
                ForEach(0..<6, id: \.self) { week in
                    GridRow {
                        ForEach(week * 7..<week * 7 + 7, id: \.self) { index in
                            if cells.indices.contains(index), let date = cells[index] {
                                cell(date)
                            } else {
                                Color.clear.frame(height: 44)
                            }
                        }
                    }
                }
            }
        }
        // Seven columns leave no room for more.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func cell(_ date: Date) -> some View {
        let isPicked = calendar.isDate(date, inSameDayAs: day), isToday = calendar.isDate(date, inSameDayAs: first)
        let isPast = date < first && !isToday
        return Button { day = date } label: {
            Text(calendar.component(.day, from: date).formatted())
                .font(isPicked ? .title3.weight(.semibold) : .title3)
                .monospacedDigit()
                .foregroundStyle(
                    isPicked ? AnyShapeStyle(.white) : isPast ? AnyShapeStyle(.tertiary)
                        : AnyShapeStyle(isToday ? Canopy.accent : Canopy.ink)
                )
                .frame(width: 44, height: 44)
                .background(isPicked ? Canopy.button : isToday ? Canopy.accent.opacity(0.13) : .clear, in: .circle)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isPast)
        .accessibilityLabel(text(date, .dateTime.weekday(.wide).month(.wide).day()) + (isToday ? ", today" : ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func text(_ date: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private func move(by months: Int) {
        guard let next = calendar.date(byAdding: .month, value: months, to: month) else { return }
        withAnimation(.snappy) { month = next }
        Haptics.selection()
    }
}
