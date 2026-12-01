import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PriceIslandWidget: Widget {
    private let gold = Color(red: 1, green: 0.76, blue: 0.33)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IslandAttributes.self) { context in
            let market = context.attributes.marketInstrument
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(market.symbol, systemImage: assetIcon(market))
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(market.subtitle).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                }
                Text("\(context.state.formattedPrice(for: market)) \(market.quote)")
                    .font(.title2.bold()).monospacedDigit()
                quoteTime(context)
            }
            .foregroundStyle(.white)
            .padding(16)
            .activityBackgroundTint(Color(white: 0.08))
            .activitySystemActionForegroundColor(gold)
        } dynamicIsland: { context in
            let market = context.attributes.marketInstrument
            let price = context.state.formattedPrice(for: market)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(market.symbol, systemImage: assetIcon(market))
                        .font(.subheadline.bold()).foregroundStyle(gold)
                        .lineLimit(1).minimumScaleFactor(0.65)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(market.market.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(price) \(market.quote)")
                            .font(.title2.bold()).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.55)
                        quoteTime(context)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Image(systemName: statusIcon(context))
                    Text(market.base).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                }
                .foregroundStyle(gold)
                .accessibilityLabel("\(market.symbol) \(market.shortLabel)，\(statusText(context))")
            } compactTrailing: {
                Text(context.state.date == nil ? statusText(context) : price)
                    .font(.caption2.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(context.isStale ? Color.secondary : .white)
                    .accessibilityLabel(context.state.date == nil ? statusText(context) : "\(price) \(market.quote)")
            } minimal: {
                Image(systemName: statusIcon(context))
                    .foregroundStyle(gold)
                    .accessibilityLabel("\(market.symbol) \(market.shortLabel)，\(price) \(market.quote)，\(statusText(context))")
            }
            .keylineTint(gold)
        }
    }

    private func assetIcon(_ market: MarketInstrument) -> String {
        market.base == "BTC" ? "bitcoinsign.circle.fill" : "chart.line.uptrend.xyaxis"
    }

    private func statusIcon(_ context: ActivityViewContext<IslandAttributes>) -> String {
        if context.attributes.isPaused { return "pause.fill" }
        if context.state.problem != nil { return "exclamationmark.circle" }
        if context.state.date == nil { return "clock" }
        return context.isStale ? "clock" : assetIcon(context.attributes.marketInstrument)
    }

    private func statusText(_ context: ActivityViewContext<IslandAttributes>) -> String {
        if context.attributes.isPaused { return "已暂停" }
        if let problem = context.state.problem { return problem }
        if let stockStatus = context.state.stockStatus {
            return context.isStale && stockStatus == "实时" ? "待更新" : stockStatus
        }
        if context.state.date == nil { return context.isStale ? "暂未收到行情" : "连接中" }
        return context.isStale ? "待更新" : "最新成交"
    }

    private func quoteTime(_ context: ActivityViewContext<IslandAttributes>) -> some View {
        HStack(spacing: 6) {
            if context.attributes.isPaused || context.state.date == nil || context.isStale || context.state.stockStatus != nil {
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
