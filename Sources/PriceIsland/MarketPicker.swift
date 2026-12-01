import SwiftUI

struct MarketPicker: View {
    let selected: MarketInstrument
    let select: (MarketInstrument) -> Void
    let dismiss: () -> Void
    @State private var market: MarketVenue
    @State private var query = ""
    @State private var catalogs: [MarketVenue: [MarketInstrument]] = [:]
    @State private var unavailable: MarketVenue?
    @State private var retry = 0

    init(selected: MarketInstrument, select: @escaping (MarketInstrument) -> Void,
         dismiss: @escaping () -> Void) {
        self.selected = selected
        self.select = select
        self.dismiss = dismiss
        #if os(macOS)
        _market = State(initialValue: selected.market)
        #else
        _market = State(initialValue: selected.market.isStock ? .usdFutures : selected.market)
        #endif
    }

    private var availableMarkets: [MarketVenue] {
        #if os(macOS)
        MarketVenue.allCases
        #else
        MarketVenue.allCases.filter { !$0.isStock }
        #endif
    }

    private var results: [MarketInstrument] {
        MarketSearch.matches(query, in: catalogs[market] ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(market.isStock ? "选择\(market.title)" : "选择交易对").font(.title2.weight(.semibold))
                Spacer()
                Button("取消", action: dismiss)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(market.isStock ? "搜索股票名称或代码" : "搜索币种或交易对", text: $query)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("market-search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(10)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))

            Picker("市场", selection: $market) {
                ForEach(availableMarkets) { market in Text(market.title).tag(market) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            #if os(macOS)
            if market == .aShares {
                StockPickerResults(query: query, selected: selected, select: select)
            } else if market == .usStocks {
                IBKRPickerResults(query: $query, selected: selected, select: select)
            } else {
                list
            }
            #else
            list
            #endif
        }
        .padding(18)
        .task(id: CatalogRequest(market: market, retry: retry)) {
            let requested = market
            guard !requested.isStock, catalogs[requested] == nil else { return }
            unavailable = nil
            do {
                let instruments = try await requested.instruments()
                guard !Task.isCancelled else { return }
                catalogs[requested] = instruments
            } catch {
                if !Task.isCancelled { unavailable = requested }
            }
        }
        #if os(macOS)
        .onExitCommand(perform: dismiss)
        #endif
    }

    @ViewBuilder
    private var list: some View {
        if unavailable == market {
            VStack(spacing: 10) {
                Text("无法加载 Binance 交易对").foregroundStyle(.secondary)
                Button("重试") { retry += 1 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if catalogs[market] == nil {
            ProgressView("正在加载交易对").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            Text("没有匹配的交易对").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            MarketPickerList(results: results, selected: selected, select: select)
        }
    }

    private struct CatalogRequest: Equatable {
        let market: MarketVenue
        let retry: Int
    }
}

struct MarketPickerList: View {
    let results: [MarketInstrument]
    let selected: MarketInstrument
    let select: (MarketInstrument) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results) { item in
                    Button { select(item) } label: {
                        HStack(spacing: 10) {
                            Text(String((item.market == .usStocks ? item.symbol : item.base).prefix(1)))
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 27, height: 27)
                                .foregroundStyle(.teal)
                                .background(.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.displayName).fontWeight(.semibold)
                                Text(item.market == .aShares ? "\(item.symbol) · \(item.shortLabel)" : item.subtitle)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.id == selected.id {
                                Image(systemName: "checkmark").foregroundStyle(.teal)
                                    .accessibilityLabel("当前交易对")
                            }
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("market-\(item.id)")
                    Divider()
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("market-results")
    }
}

struct ContractMetricsView: View {
    let instrument: MarketInstrument
    let active: Bool
    @State private var metrics: ContractMetrics?
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("合约参考").font(.caption.weight(.medium))
                Spacer()
                if unavailable { Text("暂不可用").font(.caption2) }
                else if instrument.perpetual, let funding = metrics?.nextFunding {
                    Text("下次结算 \(funding.formatted(.dateTime.hour().minute()))").font(.caption2)
                }
            }
            .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                field("标记价格", instrument.format(metrics?.mark))
                field("指数价格", instrument.format(metrics?.index))
                if instrument.perpetual {
                    field("资金费率", metrics?.funding?.formatted(.percent.precision(.fractionLength(4...6))) ?? "—")
                }
            }
        }
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                do {
                    let update = try await ContractMetrics.fetch(for: instrument)
                    guard !Task.isCancelled else { return }
                    metrics = update
                    unavailable = false
                } catch {
                    guard !Task.isCancelled else { return }
                    metrics = nil
                    unavailable = true
                }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
