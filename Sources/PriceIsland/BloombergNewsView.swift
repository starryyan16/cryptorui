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
    let watch: MarketNewsWatch
    let instrument: MarketInstrument
    let active: Bool
    let colors: IslandColors

    @State private var selectedInstrumentID: String?
    @State private var showGeneral = false

    private var incident: MarketNewsIncident? {
        guard !showGeneral else { return nil }
        return watch.incidents.first { $0.instrument.id == selectedInstrumentID } ?? watch.incidents.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(incident == nil ? "彭博快讯" : "关注异动 · 彭博快讯", systemImage: "newspaper")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if incident == nil && briefing.error && !briefing.headlines.isEmpty {
                    Text("待更新").font(.caption2).foregroundStyle(.secondary)
                }
                Button {
                    watch.toggle(instrument)
                    showGeneral = false
                } label: {
                    Image(systemName: watch.follows(instrument) ? "star.fill" : "star")
                        .foregroundStyle(watch.follows(instrument) ? colors.copper : .secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(followTitle)
                .accessibilityLabel(followTitle)
                .accessibilityIdentifier("follow-market-news")

                if !watch.following.isEmpty {
                    watchMenu
                }

                Link(destination: incident.map { BloombergNews.searchURL(for: $0.instrument) } ?? BloombergNews.page) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(incident == nil ? "打开彭博加密新闻" : "在彭博搜索相关报道")
                .accessibilityLabel(incident == nil ? "打开彭博加密新闻" : "在彭博搜索相关报道")
            }
            if let incident {
                let change = incident.change.formatted(.percent.precision(.fractionLength(2)))
                HStack {
                    Text("\(incident.instrument.symbol) · 1 小时 \(incident.change > 0 ? "+" : "")\(change)")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(incident.change > 0 ? colors.teal : colors.copper)
                    Spacer(minLength: 5)
                    Text("\(incident.instrument.format(incident.price)) \(incident.instrument.quote)")
                        .font(.caption2.monospacedDigit())
                }
                .help(incident.instrument.subtitle)
                switch incident.news {
                case .loading:
                    message(active ? "正在查询彭博报道…" : "已暂停查询")
                case .results(let headlines):
                    if headlines.isEmpty {
                        message("公开新闻源暂无该币种的相关标题")
                    } else {
                        assessment(incident)
                        headlineRows(headlines)
                    }
                case .unavailable:
                    message("暂时无法加载相关报道")
                }
            } else if briefing.headlines.isEmpty {
                message(emptyMessage)
            } else {
                headlineRows(briefing.headlines)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(colors.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(colors.line).allowsHitTesting(false) }
        .onChange(of: watch.incidents.first?.id) { _, newest in
            if newest != nil {
                showGeneral = false
                selectedInstrumentID = nil
            }
        }
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                await briefing.refresh()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
            }
        }
    }

    private var followTitle: String {
        "\(watch.follows(instrument) ? "取消关注" : "关注") \(instrument.symbol) \(instrument.subtitle)"
    }

    private var watchMenu: some View {
        Menu {
            Button("显示最新异动") {
                selectedInstrumentID = nil
                showGeneral = false
            }
            Button("显示全部彭博快讯") { showGeneral = true }
            Divider()
            ForEach(watch.following) { followed in
                Menu("\(followed.symbol) · \(followed.subtitle)") {
                    if watch.incidents.contains(where: { $0.instrument.id == followed.id }) {
                        Button("查看异动") {
                            selectedInstrumentID = followed.id
                            showGeneral = false
                        }
                    } else {
                        Text("暂无超过 3% 的 1 小时波动")
                    }
                    Button("取消关注") { watch.toggle(followed) }
                }
            }
        } label: {
            Image(systemName: "list.star").font(.system(size: 10, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("管理关注和查看异动")
        .accessibilityLabel("我的关注")
    }

    @ViewBuilder
    private func assessment(_ incident: MarketNewsIncident) -> some View {
        switch incident.analysis {
        case .waiting, .loading:
            Text(active ? "GPT 正在分析…" : "GPT 分析已暂停")
                .font(.caption2).foregroundStyle(.secondary)
        case .failed(let error):
            HStack(spacing: 5) {
                Text(error.title).font(.caption2).foregroundStyle(.secondary)
                if error != .missingKey && active {
                    Button("重试") { watch.analyzeNews(incident.id) }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                }
            }
        case .result(let report):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("GPT · \(report.impact.title)").font(.caption.weight(.semibold))
                        .foregroundStyle(impactColor(report.impact))
                    Spacer()
                    if !report.sourceIDs.isEmpty {
                        Text("依据 " + Array(Set(report.sourceIDs)).sorted().map { "#\($0)" }.joined(separator: " "))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(report.rationale).font(.caption)
                Text("不确定性 · \(report.uncertainty)").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(7)
            .background(colors.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private func impactColor(_ impact: NewsAssessment.Impact) -> Color {
        switch impact {
        case .bullish: colors.teal
        case .bearish: colors.copper
        default: .primary
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
    }

    private func headlineRows(_ headlines: [BloombergHeadline]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(headlines.enumerated()), id: \.element.id) { index, headline in
                Link(destination: headline.url) {
                    HStack(spacing: 12) {
                        Text(incident == nil ? headline.title : "\(index + 1). \(headline.title)")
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
                if headline.id != headlines.last?.id { Divider() }
            }
        }
    }

    private var emptyMessage: String {
        if !active { return "已暂停刷新" }
        if briefing.error { return "暂时无法加载彭博快讯" }
        return briefing.updatedAt == nil ? "正在加载…" : "暂无快讯"
    }
}
