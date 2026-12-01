import SwiftUI

@MainActor @Observable
final class CandleHistory {
    struct Series {
        var candles: [MarketCandle] = []
        var fetched: ContinuousClock.Instant?
        var failed = false
        var failureMessage: String?
    }

    private var instrumentID: String?
    private var series: [ChartInterval: Series] = [:]

    func snapshot(for instrument: MarketInstrument, interval: ChartInterval) -> Series {
        instrument.id == instrumentID ? series[interval] ?? Series() : Series()
    }

    func load(for instrument: MarketInstrument, interval: ChartInterval,
              fetch: (MarketInstrument, ChartInterval) async throws -> [MarketCandle] = MarketCandle.fetch) async {
        guard !Task.isCancelled else { return }
        if instrument.id != instrumentID {
            series.removeAll()
            instrumentID = instrument.id
        }
        let freshness: Duration = .seconds(interval == .oneDay ? 300 : 15)
        if let time = series[interval]?.fetched, time.duration(to: .now) < freshness { return }
        do {
            let candles = try await fetch(instrument, interval)
            guard !Task.isCancelled, instrumentID == instrument.id else { return }
            series[interval] = Series(candles: candles, fetched: .now)
        } catch {
            guard !Task.isCancelled, instrumentID == instrument.id else { return }
            series[interval, default: Series()].failed = true
            series[interval, default: Series()].failureMessage =
                (error as? IBKRMarketError)?.text ?? (error as? HithinkFinanceError)?.text
        }
    }
}

struct MarketHistoryChart<LiveChart: View>: View {
    let instrument: MarketInstrument
    let active: Bool
    let history: CandleHistory
    @ViewBuilder let liveChart: () -> LiveChart

    @AppStorage("PriceIsland.chartPeriod") private var period = ChartInterval.fifteenMinutes.rawValue
    private var hasLiveChart: Bool { LiveChart.self != EmptyView.self }
    private var interval: ChartInterval? {
        if instrument.market.isStock { return .oneDay }
        if hasLiveChart && period == "live" { return nil }
        return ChartInterval(rawValue: period) ?? .fifteenMinutes
    }

    private var chartTitle: String {
        switch instrument.market {
        case .aShares: "日 K · 不复权"
        case .usStocks: "日 K · IBKR"
        default: interval == nil ? "分时走势" : "K 线"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(chartTitle)
                    .font(.caption.weight(.semibold))
                Spacer()
                if !instrument.market.isStock {
                    Picker("图表周期", selection: Binding(get: { interval?.rawValue ?? "live" }, set: { period = $0 })) {
                        if hasLiveChart { Text("实时").tag("live") }
                        ForEach(ChartInterval.intraday, id: \.rawValue) { interval in
                            Text(interval.title).tag(interval.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: hasLiveChart ? 211 : 156)
                    .accessibilityIdentifier("chart-period")
                }
            }
            if let interval {
                let series = history.snapshot(for: instrument, interval: interval)
                VStack(alignment: .leading, spacing: 6) {
                    candleBody(series, interval: interval)
                    if ChartInterval.intraday.contains(interval) {
                        candleSummary(series, interval: interval)
                    }
                }
                .task(id: active ? "\(instrument.id):\(interval.rawValue)" : nil) {
                    guard active else { return }
                    while !Task.isCancelled {
                        await history.load(for: instrument, interval: interval)
                        do { try await Task.sleep(for: .seconds(interval == .oneDay ? 300 : 15)) } catch { return }
                    }
                }
            } else {
                liveChart()
            }
        }
    }

    @ViewBuilder
    private func candleBody(_ series: CandleHistory.Series, interval: ChartInterval) -> some View {
        if let scale = CandlePriceScale(series.candles, fixedStep: CandlePriceScale.fixedStep(for: instrument)) {
            CandlePlot(candles: series.candles, scale: scale, interval: interval,
                       quoteUnit: instrument.quote, stale: series.failed,
                       dayTimeZone: instrument.market == .usStocks
                           ? TimeZone(identifier: "America/New_York")! : TimeZone(identifier: "Asia/Shanghai")!)
                .frame(height: max(plotHeight, scale.minimumPlotHeight))
                .id("\(instrument.id):\(interval.rawValue)")
                .accessibilityIdentifier("candle-plot")
        } else {
            Text(!active ? "已暂停刷新" : series.failed ? (series.failureMessage ?? "K 线加载失败，稍后重试") :
                    series.fetched == nil ? "正在加载 K 线…" : "暂无 K 线数据")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: plotHeight)
        }
    }

    private func candleSummary(_ series: CandleHistory.Series, interval: ChartInterval) -> some View {
        let range = MarketCandle.priceRange(in: series.candles)
        return HStack(alignment: .top, spacing: 8) {
            summaryField("周期", interval.title)
            summaryField("最高价", instrument.format(range?.upperBound), unit: instrument.quote)
            summaryField("最低价", instrument.format(range?.lowerBound), unit: instrument.quote)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("图中 K 线统计")
        .accessibilityIdentifier("candle-summary")
    }

    private func summaryField(_ label: String, _ value: String, unit: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value == "—" ? "暂无数据" : unit.map { "\(value) \($0)" } ?? value)
    }

    private var plotHeight: CGFloat {
        #if os(macOS)
        100
        #else
        155
        #endif
    }

}

extension MarketHistoryChart where LiveChart == EmptyView {
    init(instrument: MarketInstrument, active: Bool, history: CandleHistory) {
        self.init(instrument: instrument, active: active, history: history) { EmptyView() }
    }
}
