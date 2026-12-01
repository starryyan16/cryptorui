import SwiftUI

struct IBKRPickerResults: View {
    @Binding var query: String
    let selected: MarketInstrument
    let select: (MarketInstrument) -> Void

    @AppStorage(IBKRMarket.portKey) private var port = IBKRMarket.defaultPort
    @State private var settings = false
    @State private var input = ""
    @State private var retry = 0
    @State private var results: [MarketInstrument]?
    @State private var error: IBKRMarketError?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validatedPort: Int? { Int(input).flatMap { (1...65_535).contains($0) ? $0 : nil } }

    private var marketDataNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("实时行情和日 K").font(.caption.weight(.semibold))
            Text("在 IBKR 客户门户确认「市场数据 API 声明」，并订阅支持 TWS API 的美股 L1 行情。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("权限不足时，仍可能收到延迟报价。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Link("开通步骤", destination: IBKRMarket.marketDataAPISetupPage)
                Link("套餐和费用", destination: IBKRMarket.marketDataPricingPage)
            }
        }
        .font(.caption)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ibkr-market-data-notice")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Interactive Brokers · USD").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("连接设置") {
                    input = String(port)
                    settings.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            marketDataNotice

            if settings {
                VStack(alignment: .leading, spacing: 8) {
                    Text("登录 TWS 或 IB Gateway，启用本机 API，并保留「只读 API」。")
                    HStack {
                        TextField("API 端口", text: $input)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .accessibilityLabel("IBKR API 端口")
                        Button("保存并连接") {
                            guard let validatedPort else { return }
                            port = validatedPort
                            settings = false
                            retry += 1
                            if term.isEmpty { query = "AAPL" }
                        }
                        .disabled(validatedPort == nil)
                        .buttonStyle(.borderedProminent)
                    }
                    Text("TWS 模拟盘 7497、实盘 7496。IB Gateway 模拟盘 4002、实盘 4001。")
                        .foregroundStyle(.secondary)
                    Link("IBKR 官方连接说明", destination: IBKRMarket.setupPage)
                    HStack {
                        Link("安装 Python API", destination: IBKRMarket.sdkPage)
                        if let guide = Bundle.main.url(forResource: "IBKR", withExtension: "txt") {
                            Link("cryptorui 配置步骤", destination: guide)
                        }
                    }
                }
                .font(.caption)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }

            if term.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("搜索美国上市股票或 ETF").foregroundStyle(.secondary)
                    HStack {
                        ForEach(["AAPL", "NVDA", "MSFT", "SPY"], id: \.self) { symbol in
                            Button(symbol) { query = symbol }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let error {
                VStack(spacing: 9) {
                    Text(error.text).foregroundStyle(.secondary)
                    Button("重试") { retry += 1 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let results {
                if results.isEmpty {
                    Text("没有匹配的美股").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    MarketPickerList(results: results, selected: selected, select: select)
                }
            } else {
                ProgressView("正在查询 IBKR").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(port):\(retry):\(term)") {
            let current = term
            results = nil
            error = nil
            guard !current.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let listings = try await IBKRMarket.instruments(matching: current, port: port)
                guard !Task.isCancelled else { return }
                results = listings
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error as? IBKRMarketError ?? .unavailable
                if self.error == .missingSDK || self.error == .gateway {
                    input = String(port)
                    settings = true
                }
            }
        }
    }
}
