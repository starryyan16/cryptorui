import SwiftUI

struct CandlePlot: View {
    let candles: [MarketCandle]
    let interval: ChartInterval

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let rising = scheme == .dark ? Color(red: 0.35, green: 0.82, blue: 0.74) : Color(red: 0, green: 0.42, blue: 0.38)
        let falling = scheme == .dark ? Color(red: 1, green: 0.71, blue: 0.43) : Color(red: 0.64, green: 0.29, blue: 0.08)
        Canvas { context, size in
            guard let first = candles.first, let last = candles.last,
                  let low = candles.map(\.low).min(), let high = candles.map(\.high).max(),
                  size.height > 4, size.width > 0 else { return }
            let span = last.openTime.timeIntervalSince(first.openTime) + interval.seconds
            let slot = size.width * interval.seconds / span
            let bodyWidth = min(12, max(1, slot * 0.62))
            func y(_ price: Decimal) -> CGFloat {
                guard high > low else { return size.height / 2 }
                let fraction = NSDecimalNumber(decimal: (high - price) / (high - low)).doubleValue
                return 2 + fraction * (size.height - 4)
            }

            var grid = Path()
            for y in [2, size.height / 2, size.height - 2] {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.primary.opacity(0.12)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))

            for candle in candles {
                let x = size.width * candle.openTime.timeIntervalSince(first.openTime) / span + slot / 2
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
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("K 线图")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        guard let last = candles.last else { return "暂无数据" }
        let time = last.openTime.formatted(date: .abbreviated, time: .shortened)
        return "共 \(candles.count) 根。最近一根 \(time)，开盘 \(last.open)，最高 \(last.high)，最低 \(last.low)，收盘 \(last.close)。"
    }
}
