import SwiftUI

@MainActor @Observable
final class BloombergBriefing {
    private(set) var headlines: [BloombergHeadline] = []
    private(set) var error = false
    private(set) var updatedAt: ContinuousClock.Instant?

    func refresh() async {
        if let updatedAt, updatedAt.duration(to: .now) < .seconds(300), !error { return }
        do {
            let items = try await BloombergNews.fetch()
            guard !Task.isCancelled else { return }
            headlines = items
            updatedAt = .now
            error = false
        } catch {
            guard !Task.isCancelled else { return }
            self.error = true
        }
    }
}

struct BloombergNewsView: View {
    let briefing: BloombergBriefing
    let active: Bool
    let colors: IslandColors

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("彭博快讯", systemImage: "newspaper")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if briefing.error && !briefing.headlines.isEmpty {
                    Text("待更新").font(.caption2).foregroundStyle(.secondary)
                }
                Link(destination: BloombergNews.page) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help("打开彭博加密新闻")
                .accessibilityLabel("打开彭博加密新闻")
            }
            if briefing.headlines.isEmpty {
                Text(emptyMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            } else {
                VStack(spacing: 0) {
                    ForEach(briefing.headlines) { headline in
                        Link(destination: headline.url) {
                            HStack(spacing: 12) {
                                Text(headline.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(headline.publishedAt.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()))
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                            .frame(minHeight: 31)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(headline.title)
                        if headline.id != briefing.headlines.last?.id { Divider() }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(colors.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(colors.line).allowsHitTesting(false) }
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                await briefing.refresh()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            }
        }
    }

    private var emptyMessage: String {
        if !active { return "已暂停刷新" }
        if briefing.error { return "暂时无法加载彭博快讯" }
        return briefing.updatedAt == nil ? "正在加载…" : "暂无快讯"
    }
}
