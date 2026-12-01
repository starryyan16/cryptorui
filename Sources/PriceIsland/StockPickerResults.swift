import SwiftUI
#if os(macOS)
import AppKit
#endif

struct StockPickerResults: View {
    let query: String
    let selected: MarketInstrument
    let select: (MarketInstrument) -> Void

    @State private var result: [MarketInstrument]?
    @State private var failure: HithinkFinanceError?
    @State private var configuringKey = false
    @State private var retry = 0
    @State private var loadedRequest: Request?
    @State private var key = ""
    @State private var keyMessage: String?

    private struct Request: Equatable {
        let text: String
        let revision: Int
    }

    private var request: Request {
        Request(text: query.trimmingCharacters(in: .whitespacesAndNewlines), revision: retry)
    }

    var body: some View {
        VStack(spacing: 8) {
            if configuringKey || failure?.needsKey == true {
                keyForm
            } else {
                HStack {
                    Text("同花顺金融数据").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("更换 API Key") { configuringKey = true }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                results
            }
        }
        .task(id: request) {
            let pending = request
            result = nil
            failure = nil
            do {
                if !pending.text.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
                let items = try await HithinkFinance.instruments(matching: pending.text)
                guard !Task.isCancelled else { return }
                result = items
                loadedRequest = pending
            } catch {
                guard !Task.isCancelled else { return }
                failure = error as? HithinkFinanceError ?? .unavailable
            }
        }
    }

    @ViewBuilder private var results: some View {
        if let failure {
            VStack(spacing: 9) {
                Text(failure.text).foregroundStyle(.secondary)
                Button("重试") { retry += 1 }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if loadedRequest != request || result == nil {
            ProgressView("正在查询 A 股").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let result, !result.isEmpty {
            MarketPickerList(results: result, selected: selected, select: select)
        } else {
            Text("没有匹配的 A 股").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var keyForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("连接同花顺").font(.headline)
            Text(failure?.text ?? "更新同花顺 API Key").font(.caption).foregroundStyle(.secondary)
            HStack {
                SecureField("输入同花顺 API Key", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("hithink-api-key")
                #if os(macOS)
                Button("粘贴密钥") {
                    if let value = HithinkFinance.sanitizedKey(NSPasteboard.general.string(forType: .string)) {
                        key = value
                        keyMessage = nil
                    } else {
                        keyMessage = "剪贴板中没有有效的 API Key。"
                    }
                }
                #else
                PasteButton(payloadType: String.self) { values in
                    if let value = HithinkFinance.sanitizedKey(values.first) {
                        key = value
                        keyMessage = nil
                    } else {
                        keyMessage = "剪贴板中没有有效的 API Key。"
                    }
                }
                .labelStyle(.iconOnly)
                #endif
            }
            HStack {
                Button("保存并连接", action: saveKey)
                    .buttonStyle(.borderedProminent)
                    .disabled(HithinkFinance.sanitizedKey(key) == nil)
                if configuringKey && failure?.needsKey != true {
                    Button("取消", action: cancelKey)
                }
                Spacer()
                Link("获取 API Key", destination: HithinkFinance.managementPage)
            }
            if let keyMessage { Text(keyMessage).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func saveKey() {
        guard let value = HithinkFinance.sanitizedKey(key) else { return }
        do {
            try HithinkFinance.credential.save(value)
            cancelKey()
            failure = nil
            retry += 1
        } catch {
            keyMessage = "无法将 API Key 保存到钥匙串。"
        }
    }

    private func cancelKey() {
        key = ""
        keyMessage = nil
        configuringKey = false
    }
}

struct StockSnapshotView: View {
    let instrument: MarketInstrument
    let snapshot: StockSnapshot?
    let failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("当日行情").font(.caption.weight(.semibold))
                Spacer()
                if let change = snapshot?.changePercent {
                    let percent = (change > 0 ? "+" : "") + change.formatted(.percent.precision(.fractionLength(2)))
                    let delta = snapshot?.change.map { ($0 > 0 ? "+" : "") + instrument.format($0) }
                    Text(delta.map { "\($0) · \(percent)" } ?? percent)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(changeColor(change))
                }
            }
            if let failure { Text(failure).font(.caption2).foregroundStyle(.secondary) }
            HStack(spacing: 8) {
                field("昨收", snapshot?.previousClose)
                field("今开", snapshot?.open)
                field("最高", snapshot?.high)
                field("最低", snapshot?.low)
            }
        }
    }

    private func changeColor(_ change: Decimal) -> Color {
        guard change != 0 else { return .secondary }
        return (instrument.market == .aShares ? change > 0 : change < 0) ? .red : .green
    }

    private func field(_ title: String, _ value: Decimal?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(instrument.format(value)).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
