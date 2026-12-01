import SwiftUI

extension IslandAppearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct IslandColors {
    let scheme: ColorScheme
    var background: Color { scheme == .dark ? Color(red: 0.10, green: 0.12, blue: 0.15) : Color(red: 0.94, green: 0.96, blue: 0.97) }
    var surface: Color { scheme == .dark ? Color(red: 0.15, green: 0.17, blue: 0.20) : .white }
    var line: Color { .primary.opacity(scheme == .dark ? 0.13 : 0.10) }
    var teal: Color { scheme == .dark ? Color(red: 0.35, green: 0.82, blue: 0.74) : Color(red: 0.0, green: 0.42, blue: 0.38) }
    var copper: Color { scheme == .dark ? Color(red: 1, green: 0.71, blue: 0.43) : Color(red: 0.64, green: 0.29, blue: 0.08) }
}

struct BitcoinMark: View {
    let colors: IslandColors
    let size: CGFloat
    var asset = "BTC"

    var body: some View {
        Group {
            if asset == "BTC" { Image(systemName: "bitcoinsign") }
            else { Text(String(asset.prefix(2))) }
        }
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(colors.copper)
            .frame(width: size, height: size)
            .background(colors.copper.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.33))
            .accessibilityHidden(true)
    }
}

struct IslandView: View {
    let feed: QuoteFeed
    let display: QuoteDisplay
    let preferences: IslandPreferences
    let watch: MarketNewsWatch
    let positions: ManualPositions
    let expanded: Bool
    let pinned: Bool
    let toggleDetails: () -> Void
    let togglePause: () -> Void
    let openMarketPicker: () -> Void
    let openAlerts: () -> Void
    let openPosition: () -> Void
    let openSettings: () -> Void
    let close: () -> Void
    let move: (CGSize) -> Void
    let finishMove: () -> Void

    @Environment(\.colorScheme) private var systemScheme
    @GestureState private var dragging = false
    @State private var candleHistory = CandleHistory()
    @State private var news = BloombergBriefing()

    private var scheme: ColorScheme { preferences.options.appearance.colorScheme ?? systemScheme }
    private var colors: IslandColors { IslandColors(scheme: scheme) }
    private var isLive: Bool {
        guard !display.isPaused else { return false }
        return feed.connection == .live || (feed.connection == .marketSnapshot && feed.stockSnapshot?.ibkrStatus == .live)
    }
    private var status: String {
        if display.isPaused { return "已暂停" }
        if feed.connection == .marketSnapshot, let ibkrStatus = feed.stockSnapshot?.ibkrStatus { return ibkrStatus.label }
        return feed.connection.label
    }
    private var trade: Trade? { display.trade(latest: feed.trade) }
    private var instrument: MarketInstrument { feed.instrument }
    private var price: String { instrument.format(trade?.price) }
    private var position: ManualPosition? { positions.position(for: instrument) }
    private var valuation: ManualPosition.Valuation? { position?.value(at: trade?.price, market: instrument.market) }

    private var positionAmount: String {
        guard let amount = valuation?.profitLoss else { return "—" }
        let digits = instrument.market == .coinFutures ? 8 : 4
        let formatted = amount.formatted(.number.precision(.fractionLength(2...digits)))
        return "\(amount > 0 ? "+" : "")\(formatted) \(instrument.positionCurrency)"
    }

    private var positionColor: Color {
        guard let amount = valuation?.profitLoss, amount != 0 else { return .secondary }
        return amount > 0 ? colors.teal : colors.copper
    }
    private var samples: [Trade] {
        guard let trade else { return [] }
        return feed.history.samples.filter { $0.id <= trade.id }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 24 : 17)
        VStack(spacing: 0) {
            if expanded {
                ScrollView { dashboard }
                    .scrollBounceBehavior(.basedOnSize)
                    .clipShape(shape)
            } else {
                compact
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: shape)
        .background(colors.background.opacity(0.90), in: shape)
        .overlay { shape.strokeBorder(colors.line, lineWidth: 1).allowsHitTesting(false) }
        .environment(\.colorScheme, scheme)
        .tint(colors.teal)
    }

    private var compact: some View {
        HStack(spacing: 2) {
            Button(action: toggleDetails) {
                HStack(spacing: 8) {
                    BitcoinMark(colors: colors, size: 24, asset: instrument.base)
                    HStack(spacing: 5) {
                        Text(instrument.displayName).fontWeight(.semibold).lineLimit(1)
                        if preferences.options.showsContract {
                            Text(instrument.shortLabel).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    .font(.system(size: 11))
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(price)
                            .font(.system(size: 15, weight: .semibold))
                        if position != nil {
                            Text("盈亏 \(positionAmount)")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(positionColor)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    if preferences.options.showsCompactStatus {
                        statusIndicator(showText: !isLive)
                    }
                }
                .padding(.leading, 8)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开 \(instrument.symbol) \(instrument.subtitle) 行情")
            .accessibilityValue("\(price) \(instrument.quote)，\(status)" +
                                (position == nil ? "" : "，未实现盈亏 \(positionAmount)"))
            dragHandle
        }
        .padding(.trailing, 5)
    }

    private var marketCaption: String {
        switch instrument.market {
        case .aShares: "同花顺 · \(instrument.symbol) · \(instrument.shortLabel)"
        case .usStocks: "IBKR · \(instrument.subtitle)"
        default: "Binance · \(instrument.subtitle)"
        }
    }

    private func tradeTimeLabel(_ time: Date) -> String {
        switch instrument.market {
        case .aShares: return HithinkFinance.quoteTime(time)
        case .usStocks:
            guard time != .distantPast else { return "IBKR 未提供成交时间" }
            var format = Date.FormatStyle().month().day().hour().minute().second()
            format.timeZone = IBKRMarket.newYork
            return "美东 \(time.formatted(format))"
        default: return "成交 \(time.formatted(.dateTime.hour().minute().second()))"
        }
    }

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                BitcoinMark(colors: colors, size: 32, asset: instrument.base)
                Button(action: openMarketPicker) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(instrument.displayName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                        }
                        Text(marketCaption)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("选择交易对")
                .accessibilityLabel("选择交易对，当前 \(instrument.symbol) \(instrument.subtitle)")
                Spacer()
                iconButton(pinned ? "pin.fill" : "pin",
                           pinned ? "取消固定" : "固定展开", action: toggleDetails)
                    .foregroundStyle(pinned ? colors.teal : .secondary)
                iconButton("chart.bar.xaxis", "仓位盈亏", action: openPosition)
                iconButton("bell", "价格提醒", action: openAlerts)
                iconButton("slider.horizontal.3", "偏好设置", action: openSettings)
                dragHandle
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(display.isPaused ? "暂停时成交价" : "最新成交价")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    statusIndicator(showText: true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(price)
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .accessibilityIdentifier("dashboard-quote")
                    Text(instrument.quote).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(colors.surface.opacity(0.86), in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(colors.line).allowsHitTesting(false) }

            if let position { positionRow(position) }

            if preferences.options.showsChart {
                MarketHistoryChart(instrument: instrument, active: !display.isPaused, history: candleHistory) {
                    trend
                }
                .padding(.horizontal, 3)
            }
            if instrument.market.isContract {
                ContractMetricsView(instrument: instrument, active: !display.isPaused)
                    .id(instrument.id)
                    .padding(.horizontal, 3)
            } else if instrument.market.isStock {
                StockSnapshotView(instrument: instrument, snapshot: feed.stockSnapshot, failure: feed.stockErrorText)
                    .padding(.horizontal, 3)
            }

            if preferences.options.showsNews && !instrument.market.isStock {
                BloombergNewsView(briefing: news, watch: watch, instrument: instrument,
                                  active: !display.isPaused, colors: colors)
            }

            Divider()
            HStack(spacing: 10) {
                if let time = trade?.time {
                    Text(tradeTimeLabel(time))
                        .monospacedDigit()
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    Text("等待首笔成交").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(display.actionTitle, action: togglePause)
                Button("关闭", action: close)
                    .help("关闭行情并退出 cryptorui灵动岛")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 15)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private func positionRow(_ position: ManualPosition) -> some View {
        Button(action: openPosition) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("未实现盈亏").font(.caption.weight(.semibold))
                    Spacer()
                    if let valuation {
                        let percentage = valuation.returnOnCapital
                        let roi = (percentage > 0 ? "+" : "") +
                            percentage.formatted(.percent.precision(.fractionLength(2)))
                        Text("\(positionAmount)  ·  \(roi)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(positionColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    } else {
                        Text("等待有效报价").font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 5) {
                    if instrument.market.isContract {
                        Text("\(position.side.title) \(position.leverage.formatted())×")
                    }
                    Text("入场 \(instrument.format(position.entryPrice))")
                    Spacer()
                    Text("按成交价估算")
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(colors.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("position-profit-loss")
        .help("编辑仓位")
    }

    private var trend: some View {
        let points = samples
        let values = points.map(\.price)
        let change = points.count > 1 ? points.last.flatMap { last in
            points.first.map { (last.price - $0.price) / $0.price }
        } : nil
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("近一分钟采样")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let change {
                    Text((change > 0 ? "+" : "") + change.formatted(.percent.precision(.fractionLength(2))))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(change < 0 ? colors.copper : colors.teal)
                }
            }
            if points.count > 1 {
                PriceTrace(samples: points, tint: colors.teal, grid: colors.line)
                    .frame(height: 65)
                    .accessibilityLabel("近一分钟采样价格走势")
            } else {
                Text("等待更多成交")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 65, maxHeight: 65)
            }
            HStack {
                Text("低 \(instrument.format(values.min()))")
                Spacer()
                Text("高 \(instrument.format(values.max()))")
            }
            .monospacedDigit()
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        }
    }

    private var dragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 25, height: expanded ? 32 : 42)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { move($0.translation) })
            .onChange(of: dragging) { _, active in
                if !active { finishMove() }
            }
            .help("拖动可移动灵动岛")
            .accessibilityLabel("拖动可移动灵动岛")
    }

    private func iconButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(title)
        .help(title)
    }

    private func statusIndicator(showText: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(isLive ? colors.teal : colors.copper).frame(width: 5, height: 5)
                .accessibilityHidden(true)
            if showText {
                Text(status).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isLive ? colors.teal : .secondary)
                    .fixedSize()
            }
        }
    }

}

private struct PriceTrace: View {
    let samples: [Trade]
    let tint: Color
    let grid: Color

    var body: some View {
        Canvas { context, size in
            let values = samples.map { NSDecimalNumber(decimal: $0.price).doubleValue }
            guard let low = values.min(), let high = values.max(), let newest = samples.last else { return }
            let start = newest.time.addingTimeInterval(-60)
            let points = zip(samples, values).map { sample, value in
                CGPoint(x: size.width * sample.time.timeIntervalSince(start) / 60,
                        y: size.height * (high == low ? 0.5 : 0.12 + 0.76 * (high - value) / (high - low)))
            }
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: size.height - 1))
            baseline.addLine(to: CGPoint(x: size.width, y: size.height - 1))
            context.stroke(baseline, with: .color(grid), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            guard let first = points.first, let last = points.last else { return }
            let trace = Path { path in
                path.move(to: first)
                path.addLines(points)
            }
            var fill = trace
            fill.addLine(to: CGPoint(x: last.x, y: size.height))
            fill.addLine(to: CGPoint(x: first.x, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(tint.opacity(0.12)))
            context.stroke(trace, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }
}
