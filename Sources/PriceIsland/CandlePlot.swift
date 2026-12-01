import SwiftUI
#if os(macOS)
import AppKit
#endif

struct CandlePriceScale {
    let low: Decimal
    let high: Decimal
    let prices: [Decimal]
    private let usesFixedStep: Bool

    init?(_ candles: [MarketCandle], fixedStep: Decimal? = nil) {
        guard let range = MarketCandle.priceRange(in: candles) else { return nil }
        let low = range.lowerBound
        let high = range.upperBound
        let fixedPrices = fixedStep.flatMap { Self.alignedPrices(low: low, high: high, step: $0) }
        prices = fixedPrices ?? [high, low + (high - low) / 2, low]
        self.low = fixedPrices?.last ?? low
        self.high = fixedPrices?.first ?? high
        usesFixedStep = fixedPrices != nil
    }

    static func fixedStep(for instrument: MarketInstrument) -> Decimal? {
        guard !instrument.market.isStock, instrument.base == "BTC", ["USD", "USDT", "USDC"].contains(instrument.quote) else { return nil }
        return 1_000
    }

    private static func alignedPrices(low: Decimal, high: Decimal, step: Decimal) -> [Decimal]? {
        guard step > 0 else { return nil }
        var lowUnits = low / step
        var highUnits = high / step
        var lower = Decimal()
        var upper = Decimal()
        NSDecimalRound(&lower, &lowUnits, 0, .down)
        NSDecimalRound(&upper, &highUnits, 0, .up)

        if upper - lower < 2 {
            if lower > 0, lowUnits - lower <= upper - highUnits { lower -= 1 }
            upper = lower + 2
        }
        let intervals = upper - lower
        guard intervals <= 100 else { return nil }
        let count = NSDecimalNumber(decimal: intervals).intValue
        return (0...count).map { (upper - Decimal($0)) * step }
    }

    func labels(locale: Locale = .current) -> [String] {
        let precision = (usesFixedStep ? 0 : 2)...18
        return prices.map { $0.formatted(.number.precision(.fractionLength(precision)).locale(locale)) }
    }

    var minimumPlotHeight: CGFloat { 34 + CGFloat(prices.count - 1) * 14 }

    func guides(height: CGFloat) -> [CGFloat] {
        guard high > low else {
            let inset = min(8, height / 2)
            return [inset, height / 2, height - inset]
        }
        return prices.map { y(for: $0, height: height) }
    }

    static func adjustedZoom(_ initial: Double, drag: CGFloat) -> Double {
        min(8, max(0.125, initial * pow(2, Double(drag) / 56)))
    }

    func zoomed(_ factor: Double, around close: Decimal) -> Self {
        guard factor > 0, factor.isFinite, factor != 1 else { return self }
        let center = min(high, max(low, close))
        let span = high - low
        let padding = span == 0 ? max(center / 200, Decimal(sign: .plus, exponent: -16, significand: 1)) : 0
        let lower = max(0, center - (center - low + padding) * Decimal(factor))
        let upper = center + (high - center + padding) * Decimal(factor)

        let target = NSDecimalNumber(decimal: (upper - lower) / 3).doubleValue
        guard target > 0, target.isFinite else { return self }
        let exponent = Int(floor(log10(target)))
        let magnitude = pow(10, Double(exponent))
        let normalized = target / magnitude
        let units: Decimal
        switch normalized {
        case ..<1.5: units = 1
        case ..<3.5: units = 2
        case ..<7.5: units = 5
        default: units = 10
        }
        let step = Decimal(sign: .plus, exponent: exponent, significand: units)
        let ticks = Self.visibleTicks(low: lower, high: upper, step: step, limit: 8)
        return Self(low: lower, high: upper, prices: ticks, usesFixedStep: usesFixedStep)
    }

    func panOffset(from previous: Decimal, drag: CGFloat, height: CGFloat) -> Decimal {
        let span = high - low
        guard span > 0, height > 16 else { return 0 }
        let shift = span * Decimal(Double(drag / (height - 16)))
        let limit = span * 3 / 4
        return min(limit, max(-min(limit, low), previous + shift))
    }

    func panned(by offset: Decimal) -> Self {
        guard offset != 0, let origin = prices.first, prices.count > 1 else { return self }
        let step = origin - prices[1]
        guard step > 0 else { return self }
        let lower = max(0, low + offset)
        let upper = lower + (high - low)
        let ticks = Self.visibleTicks(low: lower, high: upper, step: step, origin: origin, limit: prices.count + 1)
        return Self(low: lower, high: upper, prices: ticks, usesFixedStep: usesFixedStep)
    }

    private static func visibleTicks(low: Decimal, high: Decimal, step: Decimal,
                                     origin: Decimal = 0, limit: Int) -> [Decimal] {
        var topIndex = (high - origin) / step
        var index = Decimal()
        NSDecimalRound(&index, &topIndex, 0, .down)
        var ticks: [Decimal] = []
        while ticks.count < limit {
            let price = origin + index * step
            guard price >= low else { break }
            ticks.append(price)
            index -= 1
        }
        return ticks
    }

    private init(low: Decimal, high: Decimal, prices: [Decimal], usesFixedStep: Bool) {
        self.low = low
        self.high = high
        self.prices = prices
        self.usesFixedStep = usesFixedStep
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
    let scale: CandlePriceScale
    let interval: ChartInterval
    let quoteUnit: String
    let stale: Bool
    let dayTimeZone: TimeZone

    @Environment(\.colorScheme) private var scheme
    @State private var zoom = 1.0
    @State private var priceOffset: Decimal = 0
    @GestureState private var drag: CGFloat = 0
    @GestureState private var panDrag: CGFloat = 0
    #if os(macOS)
    @State private var axisHovered = false
    @State private var plotHovered = false
    #endif

    var body: some View {
        let factor = CandlePriceScale.adjustedZoom(zoom, drag: drag)
        let viewport = scale.zoomed(factor, around: candles.last?.close ?? scale.high)
        GeometryReader { geometry in
            let height = geometry.size.height - 18
            let offset = viewport.panOffset(from: priceOffset, drag: panDrag, height: height)
            let display = viewport.panned(by: offset)
            let labels = display.labels()
            HStack(spacing: 8) {
                plot(display)
                    .overlay(alignment: .top) { plotDragArea(viewport, height: height) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("K 线图")
                    .accessibilityValue(accessibilitySummary(labels: labels))
                    .accessibilityIdentifier("candle-price-plot")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: movePlot(viewport, drag: 12, height: height)
                        case .decrement: movePlot(viewport, drag: -12, height: height)
                        @unknown default: break
                        }
                    }
                    .accessibilityAction(named: Text("恢复图表"), reset)
                axis(display, labels: labels)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func plotDragArea(_ viewport: CandlePriceScale, height: CGFloat) -> some View {
        Color.clear
            .frame(height: max(0, height))
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { over in
                plotHovered = over
                (over ? NSCursor.openHand : .arrow).set()
            }
            .onChange(of: panDrag != 0) { _, dragging in
                if plotHovered { (dragging ? NSCursor.closedHand : .openHand).set() }
            }
            .onDisappear {
                if plotHovered { NSCursor.arrow.set() }
            }
            #endif
            .highPriorityGesture(
                DragGesture(minimumDistance: 2)
                    .updating($panDrag) { value, translation, _ in translation = value.translation.height }
                    .onEnded { value in movePlot(viewport, drag: value.translation.height, height: height) }
            )
            .onTapGesture(count: 2, perform: reset)
            .help("上下拖动移动价格区间，双击恢复")
            .accessibilityHidden(true)
    }

    private func movePlot(_ viewport: CandlePriceScale, drag: CGFloat, height: CGFloat) {
        priceOffset = viewport.panOffset(from: priceOffset, drag: drag, height: height)
    }

    private func reset() {
        zoom = 1
        priceOffset = 0
    }

    private func plot(_ display: CandlePriceScale) -> some View {
        let rising = scheme == .dark ? Color(red: 0.35, green: 0.82, blue: 0.74) : Color(red: 0, green: 0.42, blue: 0.38)
        let falling = scheme == .dark ? Color(red: 1, green: 0.71, blue: 0.43) : Color(red: 0.64, green: 0.29, blue: 0.08)
        return Canvas { context, size in
            guard let first = candles.first, let last = candles.last, size.height >= 42 else { return }
            let plotWidth = size.width
            guard plotWidth > 0 else { return }

            let priceHeight = size.height - 18
            let span = last.openTime.timeIntervalSince(first.openTime) + interval.seconds
            let slot = plotWidth * interval.seconds / span
            let bodyWidth = min(12, max(1, slot * 0.62))
            func y(_ price: Decimal) -> CGFloat { display.y(for: price, height: priceHeight) }

            var grid = Path()
            for lineY in display.guides(height: priceHeight) {
                grid.move(to: CGPoint(x: 0, y: lineY))
                grid.addLine(to: CGPoint(x: plotWidth, y: lineY))
            }
            context.stroke(grid, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))

            var marks = context
            marks.clip(to: Path(CGRect(x: 0, y: 2, width: plotWidth, height: priceHeight - 4)))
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
                marks.stroke(wick, with: .color(color), lineWidth: 1)

                let bodyHeight = max(1, bottom - top)
                let body = Path(CGRect(x: x - bodyWidth / 2, y: (top + bottom - bodyHeight) / 2,
                                       width: bodyWidth, height: bodyHeight))
                if candle.close > candle.open {
                    marks.stroke(body, with: .color(color), lineWidth: 1)
                } else {
                    marks.fill(body, with: .color(color))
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
    }

    private func axis(_ display: CandlePriceScale, labels: [String]) -> some View {
        ZStack(alignment: .trailing) {
            ForEach(labels.indices, id: \.self) { index in
                Text(labels[index]).font(axisFont).hidden()
            }
        }
        .padding(.horizontal, 3)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 44, alignment: .trailing)
        .frame(maxHeight: .infinity)
        .overlay {
            Canvas { context, size in
                for (lineY, value) in zip(display.guides(height: size.height - 18), labels) {
                    var label = context.resolve(Text(value).font(axisFont))
                    label.shading = .color(.secondary)
                    context.draw(label, at: CGPoint(x: size.width - 3, y: lineY), anchor: .trailing)
                }
            }
        }
        #if os(macOS)
        .background(.primary.opacity(axisHovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 4))
        .onHover { over in
            axisHovered = over
            (over ? NSCursor.resizeUpDown : .arrow).set()
        }
        .onDisappear {
            if axisHovered { NSCursor.arrow.set() }
        }
        #endif
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 2)
                .updating($drag) { value, translation, _ in translation = value.translation.height }
                .onEnded { value in zoom = CandlePriceScale.adjustedZoom(zoom, drag: value.translation.height) }
        )
        .onTapGesture(count: 2, perform: reset)
        .help("向上拖动放大，向下拖动缩小，双击恢复")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("价格刻度缩放")
        .accessibilityValue((1 / zoom).formatted(.percent.precision(.fractionLength(0))))
        .accessibilityIdentifier("candle-price-axis")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: zoom = CandlePriceScale.adjustedZoom(zoom, drag: -14)
            case .decrement: zoom = CandlePriceScale.adjustedZoom(zoom, drag: 14)
            @unknown default: break
            }
        }
        .accessibilityAction(named: Text("恢复价格刻度"), reset)
    }

    private var axisFont: Font { .system(size: 10, weight: .medium).monospacedDigit() }

    private func timeLabel(_ time: Date) -> String {
        switch interval {
        case .oneMinute, .fifteenMinutes: return time.formatted(date: .omitted, time: .shortened)
        case .oneHour: return time.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
        case .oneDay:
            var style = Date.FormatStyle().month(.twoDigits).day(.twoDigits)
            style.timeZone = dayTimeZone
            return time.formatted(style)
        }
    }

    private func accessibilitySummary(labels: [String]) -> String {
        guard let last = candles.last else { return "暂无数据" }
        var dateStyle = Date.FormatStyle(date: .abbreviated, time: interval == .oneDay ? .omitted : .shortened)
        if interval == .oneDay { dateStyle.timeZone = dayTimeZone }
        let time = last.openTime.formatted(dateStyle)
        let prices = labels.joined(separator: "、")
        let status = stale ? "待更新。" : ""
        return "\(status)价格刻度从上到下 \(prices) \(quoteUnit)。共 \(candles.count) 根。最近一根 \(time)，开盘 \(last.open)，最高 \(last.high)，最低 \(last.low)，收盘 \(last.close)。"
    }
}
