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
                Image(systemName: statusIcon(context))
                    .foregroundStyle(gold)
                    .accessibilityLabel("BTC 永续，\(statusText(context))")
            } compactTrailing: {
                Text(context.state.date == nil ? statusText(context) : context.state.formattedPrice())
                    .font(.caption2.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(context.isStale ? Color.secondary : .white)
                    .accessibilityLabel(context.state.date == nil ? statusText(context) : "\(context.state.formattedPrice()) USDT")
            } minimal: {
                Image(systemName: statusIcon(context))
                    .foregroundStyle(gold)
                    .accessibilityLabel("BTC 永续，\(context.state.formattedPrice()) USDT，\(statusText(context))")
            }
            .keylineTint(gold)
        }
    }

    private func statusIcon(_ context: ActivityViewContext<IslandAttributes>) -> String {
        if context.attributes.isPaused { return "pause.fill" }
        if context.state.problem != nil { return "exclamationmark.circle" }
        if context.state.date == nil { return "clock" }
        return context.isStale ? "clock" : "bitcoinsign.circle.fill"
    }

    private func statusText(_ context: ActivityViewContext<IslandAttributes>) -> String {
        if context.attributes.isPaused { return "已暂停" }
        if let problem = context.state.problem { return problem }
        if context.state.date == nil { return context.isStale ? "暂未收到行情" : "连接中" }
        return context.isStale ? "待更新" : "最新成交"
    }

    private func quoteTime(_ context: ActivityViewContext<IslandAttributes>) -> some View {
        HStack(spacing: 6) {
            if context.attributes.isPaused || context.state.date == nil || context.isStale {
                Label(statusText(context), systemImage: statusIcon(context)).foregroundStyle(gold)
            }
            if let date = context.state.date {
                Text("成交于 \(date.formatted(date: .omitted, time: .standard))")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
