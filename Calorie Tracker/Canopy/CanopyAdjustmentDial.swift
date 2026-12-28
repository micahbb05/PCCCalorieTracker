import SwiftUI

/// Smart adjustment's header: the average in use on a dial, with the range it is probably in and the standard estimate.
struct CanopyAdjustmentDial: View {
    struct Learned: Equatable {
        let average: Int
        /// How far off the average could be.
        let margin: Int
    }

    let averageBurned: Int
    /// What the standard estimate gives for the same days.
    let standard: Int
    /// Nil until there is something learned. Kept while smart adjustment is off, so the dial's ends stay put.
    let learned: Learned?
    let isOn: Bool
    let caption: String

    private static let thickness: CGFloat = 24

    /// Everything that moves when the switch does, so it all moves as one.
    private struct Reading: Equatable {
        let average: Int
        let margin: Int?
        let caption: String
    }

    private var margin: Int? { isOn ? learned?.margin : nil }
    private var reading: Reading { Reading(average: averageBurned, margin: margin, caption: caption) }

    /// The same whether smart adjustment is on or off, and at least 1,200 calories wide, so a narrow range looks narrow.
    private var scale: ClosedRange<Double> {
        let values = [standard, averageBurned] + (learned.map { [$0.average - $0.margin, $0.average + $0.margin] } ?? [])
        let half = max(values.map { abs(Double($0 - standard)) }.max() ?? 0, 500) + 100
        return (((Double(standard) - half) / 100).rounded(.down) * 100)...(((Double(standard) + half) / 100).rounded(.up) * 100)
    }

    private func part(_ calories: Int, of scale: ClosedRange<Double>) -> Double {
        min(max((Double(calories) - scale.lowerBound) / (scale.upperBound - scale.lowerBound), 0), 1)
    }

    var body: some View {
        let scale = scale
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let radius = min((proxy.size.width - Self.thickness) / 2, proxy.size.height - 46)
                let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height - Self.thickness / 2)
                dial(scale, radius: radius, center: center)
                number
                    .frame(width: max(radius * 2 - Self.thickness * 2, 1))
                    .position(x: center.x, y: center.y - radius * 0.34)
            }
            .frame(height: 200)
            HStack {
                Text(Int(scale.lowerBound).formatted())
                Spacer()
                Text(Int(scale.upperBound).formatted())
            }
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(Canopy.headSecondary)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .frame(maxWidth: 340)
        .animation(.smooth(duration: 0.45), value: reading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Average burned, \(averageBurned.formatted()) calories a day")
        .accessibilityValue(
            margin.map {
                "\(caption). Probably \((averageBurned - $0).formatted()) to \((averageBurned + $0).formatted())"
            } ?? caption
        )
    }

    private var number: some View {
        VStack(spacing: 0) {
            Text(averageBurned.formatted())
                .canopyBigNumber(52)
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(averageBurned)))
            Text(caption)
                .monospacedDigit()
                .foregroundStyle(Canopy.headSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func dial(_ scale: ClosedRange<Double>, radius: CGFloat, center: CGPoint) -> some View {
        let arc = CanopyDialArc(radius: radius, center: center)
        let stroke = StrokeStyle(lineWidth: Self.thickness, lineCap: .round)
        let ball = part(averageBurned, of: scale)
        // The round ends reach past the range, so it is drawn that much shorter.
        let end = Self.thickness / 2 / (.pi * max(radius, 1))
        let reach = max(Double(margin ?? 0) / (scale.upperBound - scale.lowerBound) - end, 0.0001)
        let standardPart = part(standard, of: scale)
        return ZStack {
            arc.stroke(Canopy.headTrack, style: stroke)
            // Always here, closing on the ball as it moves. Added and removed, it would be gone before the ball set off.
            arc.trim(from: max(ball - reach, 0), to: min(ball + reach, 1))
                .stroke(Canopy.arc, style: stroke)
                .opacity(margin == nil ? 0 : 0.55)
            Capsule().fill(Canopy.headSecondary)
                .frame(width: Self.thickness + 14, height: 3)
                .offset(x: -radius)
                .rotationEffect(.degrees(180 * standardPart))
                .position(center)
            Circle().fill(.white)
                .frame(width: 20, height: 20)
                .offset(x: -radius)
                .rotationEffect(.degrees(180 * ball))
                .position(center)
            standardLabel(standardPart, radius: radius, center: center)
        }
    }

    /// Outside the arc at the standard estimate's mark, reading away from it.
    private func standardLabel(_ part: Double, radius: CGFloat, center: CGPoint) -> some View {
        let angle = Double.pi * (1 - part), reach = radius + Self.thickness / 2 + 12
        let side = cos(angle)
        let alignment: Alignment = side < -0.12 ? .trailing : side > 0.12 ? .leading : .center
        let width: CGFloat = 80
        let shift: CGFloat = alignment == .trailing ? -width / 2 : alignment == .leading ? width / 2 : 0
        return Text("Standard")
            .font(.footnote)
            .foregroundStyle(Canopy.headSecondary)
            .lineLimit(1)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .frame(width: width, alignment: alignment)
            .position(x: center.x + reach * side + shift, y: center.y - reach * sin(angle) - 4)
    }
}

/// The top half of a circle, from left to right.
private struct CanopyDialArc: Shape {
    let radius: CGFloat
    let center: CGPoint

    func path(in rect: CGRect) -> Path {
        Path { $0.addArc(center: center, radius: max(radius, 0), startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false) }
    }
}
