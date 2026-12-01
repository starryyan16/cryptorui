import SwiftUI

struct CandlePriceScale {
    let low: Decimal
    let high: Decimal

    init?(_ candles: [MarketCandle]) {
        guard let low = candles.map(\.low).min(), let high = candles.map(\.high).max() else { return nil }
        self.low = low
        self.high = high
    }

    var prices: [Decimal] { [high, low + (high - low) / 2, low] }

    func labels(locale: Locale = .current) -> [String] {
        prices.map { $0.formatted(.number.precision(.fractionLength(2...18)).locale(locale)) }
    }

    func guides(height: CGFloat) -> [CGFloat] {
        let inset = min(8, height / 2)
        return [inset, height / 2, height - inset]
    }

    func y(for price: Decimal, height: CGFloat) -> CGFloat {
        guard high > low else { return height / 2 }
        let inset = min(8, height / 2)
        let fraction = NSDecimalNumber(decimal: (high - price) / (high - low)).doubleValue
        return inset + fraction * (height - 2 * inset)
    }
}

struct CandlePlot: View {
    let candles: [MarketCandle]
    let interval: ChartInterval
    let quoteUnit: String
    let stale: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let rising = scheme == .dark ? Color(red: 0.35, green: 0.82, blue: 0.74) : Color(red: 0, green: 0.42, blue: 0.38)
        let falling = scheme == .dark ? Color(red: 1, green: 0.71, blue: 0.43) : Color(red: 0.64, green: 0.29, blue: 0.08)
        let scale = CandlePriceScale(candles)
        let labels = scale?.labels() ?? []
        Canvas { context, size in
            guard let first = candles.first, let last = candles.last, let scale, size.height >= 42 else { return }
            let labelTexts = labels.map { value in
                var resolved = context.resolve(Text(value).font(.system(size: 10, weight: .medium).monospacedDigit()))
                resolved.shading = .color(.secondary)
                return resolved
            }
            let labelWidth = labelTexts.map { $0.measure(in: size).width }.max() ?? 0
            let plotWidth = size.width - labelWidth - 10
            guard plotWidth > 0 else { return }

            let priceHeight = size.height - 18
            let span = last.openTime.timeIntervalSince(first.openTime) + interval.seconds
            let slot = plotWidth * interval.seconds / span
            let bodyWidth = min(12, max(1, slot * 0.62))
            func y(_ price: Decimal) -> CGFloat { scale.y(for: price, height: priceHeight) }

            var grid = Path()
            for (lineY, label) in zip(scale.guides(height: priceHeight), labelTexts) {
                grid.move(to: CGPoint(x: 0, y: lineY))
                grid.addLine(to: CGPoint(x: plotWidth, y: lineY))
                context.draw(label, at: CGPoint(x: size.width - 2, y: lineY), anchor: .trailing)
            }
            context.stroke(grid, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))

            for candle in candles {
                let x = plotWidth * candle.openTime.timeIntervalSince(first.openTime) / span + slot / 2
                let top = y(max(candle.open, candle.close))
                let bottom = y(min(candle.open, candle.close))
                let color: Color = candle.close >= candle.open ? rising : falling
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: y(candle.high)))
                wick.addLine(to: CGPoint(x: x, y: top))
                wick.move(to: CGPoint(x: x, y: bottom))
                wick.addLine(to: CGPoint(x: x, y: y(candle.low)))
                context.stroke(wick, with: .color(color), lineWidth: 1)

                let bodyHeight = max(1, bottom - top)
                let body = Path(CGRect(x: x - bodyWidth / 2, y: (top + bottom - bodyHeight) / 2,
                                       width: bodyWidth, height: bodyHeight))
                if candle.close > candle.open {
                    context.stroke(body, with: .color(color), lineWidth: 1)
                } else {
                    context.fill(body, with: .color(color))
                }
            }

            let timeY = size.height - 6
            for (time, x, anchor) in [(first.openTime, 0, UnitPoint.leading), (last.openTime, plotWidth, .trailing)] {
                var label = context.resolve(Text(timeLabel(time)).font(.caption2.monospacedDigit()))
                label.shading = .color(.secondary)
                context.draw(label, at: CGPoint(x: x, y: timeY), anchor: anchor)
            }
            if stale {
                var label = context.resolve(Text("待更新").font(.caption2))
                label.shading = .color(.orange)
                context.draw(label, at: CGPoint(x: plotWidth / 2, y: timeY))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("K 线图")
        .accessibilityValue(accessibilitySummary(labels: labels))
    }

    private func timeLabel(_ time: Date) -> String {
        interval == .oneHour
            ? time.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
            : time.formatted(date: .omitted, time: .shortened)
    }

    private func accessibilitySummary(labels: [String]) -> String {
        guard let last = candles.last else { return "暂无数据" }
        let time = last.openTime.formatted(date: .abbreviated, time: .shortened)
        let prices = labels.joined(separator: "、")
        let status = stale ? "待更新。" : ""
        return "\(status)价格刻度从上到下 \(prices) \(quoteUnit)。共 \(candles.count) 根。最近一根 \(time)，开盘 \(last.open)，最高 \(last.high)，最低 \(last.low)，收盘 \(last.close)。"
    }
}
