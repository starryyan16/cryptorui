import SwiftUI

@main
struct PriceIslandPhoneApp: App {
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup { ContractView() }
    }
}

@MainActor
private struct ContractView: View {
    @Environment(\.scenePhase) private var phase
    @State private var feed = QuoteFeed()
    @State private var island = LiveActivityController()
    @State private var choosingMarket = false
    @State private var showingAlerts = false
    @State private var stockRefresh = 0
    private let alerts = PriceAlerts.shared
    @State private var candleHistory = CandleHistory()

    private var streamingInstrument: MarketInstrument? {
        phase == .active && island.isOn && island.pausedQuote == nil && !island.isReplacing ? island.instrument : nil
    }
    private let gold = Color(red: 1, green: 0.76, blue: 0.33)

    private var quote: PerpetualQuote {
        if let paused = island.pausedQuote { return paused }
        guard feed.instrument == island.instrument, let trade = feed.trade else { return island.lastQuote }
        if let snapshot = feed.stockSnapshot { return MobileMarketQuote.stock(snapshot) }
        let quote = PerpetualQuote(price: trade.price.description,
                                   tradeTime: Int64((trade.time.timeIntervalSince1970 * 1_000).rounded()))
        return island.align(quote)
    }

    private var status: String {
        if island.pausedQuote != nil { return "已暂停" }
        if island.instrument.market.isStock {
            guard feed.instrument.id == island.instrument.id else { return "连接中" }
            guard feed.connection == .marketSnapshot else { return feed.connection.label }
            return quote.stockStatus ?? feed.connection.label
        }
        if quote.date == nil, let problem = island.lastQuote.problem { return problem }
        return quote.date != nil && !quote.isRecent() ? "待更新" : feed.connection.label
    }

    var body: some View {
        ZStack {
            if island.isOn {
                activeView
            } else {
                VStack(spacing: 18) {
                    marketButton
                    Button {
                        feed = QuoteFeed(instrument: island.instrument)
                        island.open()
                    } label: {
                        Label("开启", systemImage: "power")
                            .font(.title2.weight(.semibold))
                            .padding(.horizontal, 26)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(gold)
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("power-on")
                    Button("价格提醒", systemImage: "bell") { showingAlerts = true }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .task(id: phase) {
            if phase == .active { await island.reconcileOnOpen() }
            if phase == .background { island.enterBackground() }
        }
        .task(id: "\(streamingInstrument?.id ?? ""):\(stockRefresh)") {
            guard let instrument = streamingInstrument else { return }
            let session = QuoteFeed(instrument: instrument)
            feed = session
            await session.follow()
        }
        .onChange(of: feed.connection) { _, connection in
            let session = feed
            let first = quote
            Task {
                guard streamingInstrument == session.instrument, feed === session else { return }
                if connection == .live { await island.update(first) }
                if connection == .reconnecting { await island.streamDisconnected() }
            }
        }
        .onChange(of: feed.stockSnapshot) { _, snapshot in
            guard let snapshot, streamingInstrument?.id == feed.instrument.id else { return }
            let session = feed
            Task {
                guard feed === session, streamingInstrument?.id == session.instrument.id else { return }
                await island.update(MobileMarketQuote.stock(snapshot), allowOlder: true)
            }
        }
        .task(id: streamingInstrument) {
            guard let instrument = streamingInstrument, !instrument.market.isStock else { return }
            while !Task.isCancelled, streamingInstrument == instrument {
                island.renewClockIfNeeded()
                if feed.instrument == instrument, feed.connection == .live { await island.update(quote) }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .onChange(of: streamingInstrument != nil, initial: true) { _, enabled in
            alerts.setMonitoring(enabled)
        }
        .sheet(isPresented: $showingAlerts) {
            let instrument = island.instrument
            PriceAlertsView(instrument: instrument, reference: {
                guard streamingInstrument?.id == instrument.id, feed.instrument.id == instrument.id,
                      feed.connection == .live || (instrument.market.isStock && feed.connection == .marketSnapshot
                          && MobileMarketQuote.canTriggerAlert(quote)) else { return nil }
                return feed.trade?.price
            }, alerts: alerts, dismiss: { showingAlerts = false })
        }
        .sheet(isPresented: $choosingMarket) {
            MarketPicker(selected: island.instrument) { selected in
                choosingMarket = false
                if selected.market.isStock && selected == island.instrument { stockRefresh += 1 }
                else { Task { await island.select(selected) } }
            } dismiss: { choosingMarket = false }
        }
    }

    private var marketProvider: String {
        switch island.instrument.market {
        case .aShares: "同花顺"
        case .usStocks: "IBKR"
        default: "Binance"
        }
    }

    private var marketButton: some View {
        Button { choosingMarket = true } label: {
            VStack(alignment: .leading, spacing: 7) {
                Text("\(marketProvider) · \(island.instrument.subtitle)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(gold)
                HStack(spacing: 8) {
                    Text(island.instrument.symbol).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.68)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(island.isReplacing)
        .accessibilityIdentifier("market-picker")
        .accessibilityLabel("选择交易对，当前 \(island.instrument.symbol) \(island.instrument.subtitle)")
    }

    private var activityLocation: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "锁屏" : "主屏幕或锁屏"
    }

    private var activeView: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    marketButton
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("最新成交价")
                            Spacer()
                            Text(status)
                                .accessibilityIdentifier("quote-status")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        Text(quote.formattedPrice(for: island.instrument))
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("quote-price")
                        HStack {
                            Text(island.instrument.quote).fontWeight(.semibold)
                            Spacer()
                            if let date = quote.date {
                                Text("成交于 \(date.formatted(date: .omitted, time: .standard))")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                    MarketHistoryChart(instrument: island.instrument, active: streamingInstrument != nil, history: candleHistory)
                        .id(island.instrument.id)
                        .tint(gold)
                        .padding(20)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
                    if island.instrument.market.isStock {
                        StockSnapshotView(instrument: island.instrument, snapshot: feed.stockSnapshot,
                                          failure: feed.stockErrorText)
                            .id(island.instrument.id)
                    } else if island.instrument.market.isContract {
                        ContractMetricsView(instrument: island.instrument, active: streamingInstrument != nil)
                            .id(island.instrument.id)
                    }

                    Button {
                        let snapshot = quote
                        if island.pausedQuote != nil { feed = QuoteFeed(instrument: island.instrument) }
                        Task { await island.togglePause(snapshot) }
                    } label: {
                        Label(island.pausedQuote == nil ? "暂停显示" : "恢复显示",
                              systemImage: island.pausedQuote == nil ? "pause.fill" : "play.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .disabled(island.isReplacing)
                    .accessibilityIdentifier(island.pausedQuote == nil ? "pause-display" : "resume-display")

                    Button {
                        Task { await island.close() }
                    } label: {
                        Label("关闭", systemImage: "power")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(gold)
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("power-off")
                    if island.pausedQuote == nil && feed.connection == .reconnecting {
                        Text("与 Binance 行情的连接中断，正在重试。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message = island.message {
                        Text(message).font(.footnote).foregroundStyle(gold)
                    } else if island.pausedQuote != nil {
                        Text("行情连接和后台刷新已暂停。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let refreshNotice = island.refreshNotice {
                        Text(refreshNotice).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(island.usesBroadcast
                             ? "可在\(activityLocation)查看实时活动。推送服务每分钟发送一次成交价，送达时间由系统决定。"
                             : "可在\(activityLocation)查看实时活动。系统会择机刷新报价，期间可查看上次成交时间和过期标记。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 32)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("cryptorui灵动岛")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("价格提醒", systemImage: "bell") { showingAlerts = true }
                }
            }
        }
    }
}
