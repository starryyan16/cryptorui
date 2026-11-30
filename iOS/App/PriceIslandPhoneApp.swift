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

    private var shouldStream: Bool { phase == .active && island.isOn && island.pausedQuote == nil }
    private let gold = Color(red: 1, green: 0.76, blue: 0.33)

    private var quote: PerpetualQuote {
        if let paused = island.pausedQuote { return paused }
        guard let trade = feed.trade else { return island.lastQuote }
        let quote = PerpetualQuote(price: trade.price.description,
                                   tradeTime: Int64((trade.time.timeIntervalSince1970 * 1_000).rounded()))
        return island.align(quote)
    }

    private var status: String {
        if island.pausedQuote != nil { return "已暂停" }
        if quote.date == nil, let problem = island.lastQuote.problem { return problem }
        return feed.connection == .live && !quote.isRecent() ? "待更新" : feed.connection.label
    }

    var body: some View {
        ZStack {
            if island.isOn {
                activeView
            } else {
                Button {
                    feed = QuoteFeed()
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
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .task(id: phase) {
            if phase == .active { await island.reconcileOnOpen() }
            if phase == .background { island.enterBackground() }
        }
        .task(id: shouldStream) {
            guard shouldStream else { return }
            let session = QuoteFeed()
            feed = session
            await session.follow()
        }
        .onChange(of: feed.connection) { _, connection in
            let session = feed
            let first = quote
            Task {
                guard shouldStream, feed === session else { return }
                if connection == .live { await island.update(first) }
                if connection == .reconnecting { await island.streamDisconnected() }
            }
        }
        .task(id: shouldStream) {
            guard shouldStream else { return }
            while !Task.isCancelled, island.isOn, island.pausedQuote == nil {
                island.renewClockIfNeeded()
                if feed.connection == .live { await island.update(quote) }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private var activeView: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Binance · U 本位永续", systemImage: "bitcoinsign.circle.fill")
                            .foregroundStyle(gold)
                            .font(.subheadline.weight(.medium))
                        Text("BTCUSDT").font(.largeTitle.bold())
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("最新成交价")
                            Spacer()
                            Text(status)
                                .accessibilityIdentifier("quote-status")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        Text(quote.formattedPrice())
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .accessibilityIdentifier("quote-price")
                        HStack {
                            Text("USDT").fontWeight(.semibold)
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

                    Button {
                        let snapshot = quote
                        if island.pausedQuote != nil { feed = QuoteFeed() }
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
                             ? "回到主屏幕或锁屏即可查看实时活动。推送服务每分钟发送一次成交价，送达时间由 iOS 决定。"
                             : "回到主屏幕或锁屏后，iOS 会择机刷新报价。两次刷新之间可查看上次成交时间和过期标记。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 32)
            }
            .navigationTitle("BTC 灵动岛")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
