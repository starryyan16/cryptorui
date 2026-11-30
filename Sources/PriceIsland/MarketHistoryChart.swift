import SwiftUI

@MainActor @Observable
final class CandleHistory {
    struct Series {
        var candles: [MarketCandle] = []
        var fetched: ContinuousClock.Instant?
        var failed = false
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
        if let time = series[interval]?.fetched, time.duration(to: .now) < .seconds(15) { return }
        do {
            let candles = try await fetch(instrument, interval)
            guard !Task.isCancelled, instrumentID == instrument.id else { return }
            series[interval] = Series(candles: candles, fetched: .now)
        } catch {
            guard !Task.isCancelled, instrumentID == instrument.id else { return }
            series[interval, default: Series()].failed = true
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
        if hasLiveChart && period == "live" { return nil }
        return ChartInterval(rawValue: period) ?? .fifteenMinutes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(interval == nil ? "分时走势" : "K 线")
                    .font(.caption.weight(.semibold))
                Spacer()
                Picker("图表周期", selection: Binding(get: { interval?.rawValue ?? "live" }, set: { period = $0 })) {
                    if hasLiveChart { Text("实时").tag("live") }
                    Text("15min").tag(ChartInterval.fifteenMinutes.rawValue)
                    Text("1h").tag(ChartInterval.oneHour.rawValue)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: hasLiveChart ? 156 : 118)
                .accessibilityIdentifier("chart-period")
            }
            if let interval {
                let series = history.snapshot(for: instrument, interval: interval)
                candleBody(series, interval: interval)
                    .task(id: active ? "\(instrument.id):\(interval.rawValue)" : nil) {
                        guard active else { return }
                        while !Task.isCancelled {
                            await history.load(for: instrument, interval: interval)
                            do { try await Task.sleep(for: .seconds(15)) } catch { return }
                        }
                    }
            } else {
                liveChart()
            }
        }
    }

    @ViewBuilder
    private func candleBody(_ series: CandleHistory.Series, interval: ChartInterval) -> some View {
        if let first = series.candles.first, let last = series.candles.last {
            HStack {
                Text("低 \(instrument.format(series.candles.map(\.low).min()))")
                Spacer()
                if series.failed { Text("待更新").foregroundStyle(.orange) }
                Spacer()
                Text("高 \(instrument.format(series.candles.map(\.high).max()))")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()

            CandlePlot(candles: series.candles, interval: interval)
                .frame(height: plotHeight)
                .accessibilityIdentifier("candle-plot")
            HStack {
                Text(timeLabel(first.openTime, interval: interval))
                Spacer()
                Text(timeLabel(last.openTime, interval: interval))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        } else {
            Text(!active ? "已暂停刷新" : series.failed ? "K 线加载失败，稍后重试" :
                    series.fetched == nil ? "正在加载 K 线…" : "暂无 K 线数据")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: plotHeight + 32)
        }
    }

    private var plotHeight: CGFloat {
        #if os(macOS)
        65
        #else
        120
        #endif
    }

    private func timeLabel(_ time: Date, interval: ChartInterval) -> String {
        interval == .oneHour
            ? time.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
            : time.formatted(date: .omitted, time: .shortened)
    }
}

extension MarketHistoryChart where LiveChart == EmptyView {
    init(instrument: MarketInstrument, active: Bool, history: CandleHistory) {
        self.init(instrument: instrument, active: active, history: history) { EmptyView() }
    }
}
