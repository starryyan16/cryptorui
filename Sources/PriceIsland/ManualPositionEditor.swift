import SwiftUI

struct ManualPositionEditor: View {
    let instrument: MarketInstrument
    let previous: ManualPosition?
    let save: (ManualPosition?) -> Void
    let dismiss: () -> Void

    @State private var capital: String
    @State private var entryPrice: String
    @State private var side: ManualPosition.Side
    @State private var leverage: String

    init(instrument: MarketInstrument, position: ManualPosition?,
         save: @escaping (ManualPosition?) -> Void, dismiss: @escaping () -> Void) {
        self.instrument = instrument
        self.previous = position
        self.save = save
        self.dismiss = dismiss
        _capital = State(initialValue: position.map { Self.inputText($0.capital) } ?? "")
        _entryPrice = State(initialValue: position.map { Self.inputText($0.entryPrice) } ?? "")
        _side = State(initialValue: position?.side ?? .long)
        _leverage = State(initialValue: position.map { Self.inputText($0.leverage) } ?? "1")
    }

    private static func inputText(_ value: Decimal) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...38)))
    }

    private var draft: ManualPosition? {
        guard let capital = PriceAlert.parseTarget(capital),
              let entry = PriceAlert.parseTarget(entryPrice),
              let multiplier = instrument.market.isContract ? PriceAlert.parseTarget(leverage) : 1 else { return nil }
        let position = ManualPosition(capital: capital, entryPrice: entry, side: side, leverage: multiplier)
        return position.isValid(for: instrument.market) ? position : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("仓位盈亏").font(.title2.weight(.semibold))
                Text("\(instrument.symbol) · \(instrument.market.title)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text(instrument.market.isContract ? "初始保证金" : "投入资金")
                    field("输入金额", unit: instrument.positionCurrency, value: $capital,
                          identifier: "position-capital")
                }
                GridRow {
                    Text("入场均价")
                    field("输入价格", unit: instrument.quote, value: $entryPrice,
                          identifier: "position-entry-price")
                }
                if instrument.market.isContract {
                    GridRow {
                        Text("方向")
                        Picker("方向", selection: $side) {
                            ForEach(ManualPosition.Side.allCases, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                    GridRow {
                        Text("杠杆")
                        field("至少 1", unit: "倍", value: $leverage, identifier: "position-leverage")
                    }
                }
            }

            Text("以最新成交价估算未实现盈亏，未计手续费和资金费。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if previous != nil {
                    Button("移除记录", role: .destructive) { save(nil) }
                }
                Spacer()
                Button("取消", action: dismiss).keyboardShortcut(.cancelAction)
                Button("保存") {
                    if let draft { save(draft) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft == nil)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func field(_ placeholder: String, unit: String, value: Binding<String>, identifier: String) -> some View {
        HStack(spacing: 7) {
            TextField(placeholder, text: value)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(identifier)
            Text(unit).font(.caption).foregroundStyle(.secondary).fixedSize()
        }
    }
}
