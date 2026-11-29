import SwiftUI

@main
struct PriceIslandPhoneApp: App {
    var body: some Scene {
        WindowGroup { ContractView() }
    }
}

@MainActor
private struct ContractView: View {
    @Environment(\.scenePhase) private var phase
    @State private var feed = QuoteFeed()
    @State private var island = LiveActivityController()

    private var quote: PerpetualQuote? {
        feed.trade.map {
            PerpetualQuote(price: $0.price.description,
                           tradeTime: Int64(($0.time.timeIntervalSince1970 * 1_000).rounded()))
        }
    }

    private var canStart: Bool { feed.connection == .live && quote?.isRecent() == true }
    private let gold = Color(red: 1, green: 0.76, blue: 0.33)

    var body: some View {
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
                            Text("最新成交价").font(.subheadline)
                            Spacer()
                            Label(feed.connection == .live && !canStart ? "待更新" : feed.connection.label,
                                  systemImage: canStart ? "waveform.path.ecg" : "clock")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(canStart ? .green : .secondary)
                        }
                        .foregroundStyle(.secondary)
                        Text(feed.trade?.priceText() ?? "—")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .minimumScaleFactor(0.6)
                            .lineLimit(1)
                        HStack {
                            Text("USDT").fontWeight(.semibold)
                            Spacer()
                            if let quote {
                                Text("成交于 \(quote.date.formatted(date: .omitted, time: .standard))")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))

                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            if island.activity != nil {
                                Task { await island.stop() }
                            } else if let quote {
                                island.start(quote)
                            }
                        } label: {
                            Text(island.activity == nil ? "开启实时活动" : "结束实时活动")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(gold)
                        .foregroundStyle(.black)
                        .disabled(island.isStopping || (island.activity == nil && !canStart))

                        Text(island.usesBroadcast
                             ? "在灵动岛和锁屏查看报价。后台更新由 Apple 推送送达。"
                             : "在灵动岛和锁屏查看报价。当前仅在 App 打开时刷新，切到后台后，过期报价会标记为“待更新”。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let message = island.message {
                            Text(message).font(.footnote).foregroundStyle(gold)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 32)
            }
            .navigationTitle("BTC 灵动岛")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .task(id: phase) {
            guard phase == .active else { return }
            let session = QuoteFeed()
            feed = session
            await session.follow()
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                island.restore()
                if canStart, let quote { await island.update(from: quote) }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }
}
