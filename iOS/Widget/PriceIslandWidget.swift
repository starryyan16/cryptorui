import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PriceIslandWidget: Widget {
    private let gold = Color(red: 1, green: 0.76, blue: 0.33)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandAttributes.self) { context in
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("BTCUSDT 永续", systemImage: "bitcoinsign.circle.fill")
                        .font(.headline)
                    Spacer()
                    Text("Binance · U 本位").font(.caption)
                }
                Text("\(context.state.formattedPrice()) USDT")
                    .font(.title2.bold()).monospacedDigit()
                quoteTime(context)
            }
            .foregroundStyle(.white)
            .padding(16)
            .activityBackgroundTint(Color(white: 0.08))
            .activitySystemActionForegroundColor(gold)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("BTCUSDT 永续", systemImage: "bitcoinsign.circle.fill")
                        .font(.subheadline.bold()).foregroundStyle(gold)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("Binance · U 本位").font(.caption).foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(context.state.formattedPrice()) USDT")
                            .font(.title2.bold()).monospacedDigit()
                        quoteTime(context)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "clock" : "bitcoinsign.circle.fill")
                    .foregroundStyle(gold)
                    .accessibilityLabel(context.isStale ? "BTC 永续，待更新" : "BTC 永续")
            } compactTrailing: {
                Text(context.state.formattedPrice())
                    .font(.caption2.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(context.isStale ? Color.secondary : .white)
                    .accessibilityLabel("\(context.state.formattedPrice()) USDT")
            } minimal: {
                Image(systemName: context.isStale ? "clock" : "bitcoinsign.circle.fill")
                    .foregroundStyle(gold)
                    .accessibilityLabel("BTC 永续，\(context.state.formattedPrice()) USDT，\(context.isStale ? "待更新" : "最新成交")")
            }
            .keylineTint(gold)
        }
    }

    private func quoteTime(_ context: ActivityViewContext<IslandAttributes>) -> some View {
        HStack(spacing: 6) {
            if context.isStale { Label("待更新", systemImage: "clock").foregroundStyle(gold) }
            Text("成交于 \(context.state.date.formatted(date: .omitted, time: .standard))")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
