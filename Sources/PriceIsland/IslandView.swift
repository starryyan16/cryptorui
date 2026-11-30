import SwiftUI

struct IslandView: View {
    let feed: QuoteFeed
    let display: QuoteDisplay
    let expanded: Bool
    let toggleDetails: () -> Void
    let togglePause: () -> Void
    let close: () -> Void
    let move: (CGSize) -> Void
    let finishMove: () -> Void
    @GestureState private var dragging = false

    private let surface = Color(red: 0.047, green: 0.055, blue: 0.071)
    private let muted = Color(red: 0.68, green: 0.72, blue: 0.77)
    private let gold = Color(red: 1, green: 0.73, blue: 0.31)
    private let green = Color(red: 0.36, green: 0.86, blue: 0.62)

    private var isLive: Bool { !display.isPaused && feed.connection == .live }
    private var statusLabel: String { display.isPaused ? "已暂停" : feed.connection.label }
    private var shownTrade: Trade? { display.trade(latest: feed.trade) }
    private var priceText: String { shownTrade?.priceText() ?? "—" }
    private var priceColor: Color { isLive ? .white : muted }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 22 : 18, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: toggleDetails) {
                    if expanded {
                        expandedHeader
                    } else {
                        compactHeader
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "收起行情" : "展开 BTCUSDT U 本位永续合约行情")
                .accessibilityValue(expanded ? statusLabel : "\(priceText) USDT，\(statusLabel)")

                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(muted)
                    .frame(width: 24, height: expanded ? 49 : 36)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3)
                        .updating($dragging) { _, active, _ in active = true }
                        .onChanged { move($0.translation) })
                    .onChange(of: dragging) { _, active in
                        if !active { finishMove() }
                    }
                    .help("拖动可移动灵动岛")
                    .accessibilityLabel("拖动可移动灵动岛")
                    .padding(.trailing, 3)
            }

            if expanded {
                Rectangle()
                    .fill(.white.opacity(0.11))
                    .frame(height: 1)
                    .padding(.horizontal, 16)
                    .accessibilityHidden(true)

                quoteDetails
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(surface, in: shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false))
        .preferredColorScheme(.dark)
    }

    private var compactHeader: some View {
        HStack(spacing: 8) {
            bitcoinMark(size: 20)
            Text("BTCUSDT 永续")
                .font(.system(size: 11, weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 4)
            Text(priceText)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(priceColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if isLive {
                statusDot
                    .padding(.leading, 3)
            } else {
                Text(statusLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(muted)
                    .fixedSize()
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 12)
        .frame(height: 36)
        .contentShape(Rectangle())
    }

    private var expandedHeader: some View {
        HStack(spacing: 9) {
            bitcoinMark(size: 29)
            VStack(alignment: .leading, spacing: 3) {
                Text("BTCUSDT")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Binance · U 本位永续")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(muted)
            }
            Spacer()
            HStack(spacing: 5) {
                statusDot
                Text(statusLabel)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(isLive ? green : muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(0.07), in: Capsule())
            Image(systemName: "chevron.up")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
        }
        .padding(.leading, 16)
        .frame(height: 49)
        .contentShape(Rectangle())
    }

    private var quoteDetails: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(display.isPaused ? "暂停时成交价" : "最新成交价")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(muted)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(priceText)
                    .font(.system(size: 29, weight: .semibold, design: .monospaced))
                    .foregroundStyle(priceColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("USDT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(gold)
            }
            HStack {
                if let time = shownTrade?.time {
                    Text("成交时间 \(time.formatted(.dateTime.hour().minute().second()))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(muted)
                }
                Spacer()
                Button(action: togglePause) {
                    Label(display.actionTitle, systemImage: display.isPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("关闭", action: close)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("关闭行情并退出 BTC 灵动岛")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 9)
        .accessibilityElement(children: .contain)
    }

    private func bitcoinMark(size: CGFloat) -> some View {
        Text("₿")
            .font(.system(size: size * 0.58, weight: .semibold))
            .foregroundStyle(gold)
            .frame(width: size, height: size)
            .background(gold.opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }

    private var statusDot: some View {
        Circle()
            .fill(isLive ? green : muted)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
    }
}
