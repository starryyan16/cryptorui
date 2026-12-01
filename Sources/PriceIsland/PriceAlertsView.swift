import SwiftUI

struct PriceAlertsView: View {
    let instrument: MarketInstrument
    let reference: () -> Decimal?
    let alerts: PriceAlerts
    let dismiss: () -> Void

    @State private var input = ""
    @State private var direction = PriceAlertDirection.automatic
    @State private var errorMessage: String?
    @State private var saving = false

    #if os(macOS)
    @AppStorage(MacPriceAlertTimer.enabledKey) private var clockTimerEnabled = false
    #endif

    private var target: Decimal? { PriceAlert.parseTarget(input) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("价格提醒").font(.title2.weight(.semibold))
                Spacer()
                Button("完成", action: dismiss)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("\(instrument.symbol) · \(instrument.subtitle)")
                    .font(.subheadline.weight(.semibold))
                HStack {
                    TextField("输入目标价", text: $input)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .accessibilityIdentifier("price-alert-target")
                    Text(instrument.quote).font(.caption).foregroundStyle(.secondary)
                }
                Picker("触发方向", selection: $direction) {
                    ForEach(PriceAlertDirection.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                Text("自动根据当前成交价判断涨跌方向。达到或越过目标价后提醒一次。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("添加提醒", action: add)
                        .buttonStyle(.borderedProminent)
                        .disabled(target == nil || saving)
                        .accessibilityIdentifier("price-alert-save")
                    if saving { ProgressView().controlSize(.small) }
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
            }

            #if os(macOS)
            Toggle("到价后启动 5 秒计时器", isOn: $clockTimerEnabled)
                .accessibilityIdentifier("price-alert-clock-timer")
                .help("运行「\(MacPriceAlertTimer.shortcutName)」快捷指令，由 Mac 时钟响铃。")
            #elseif canImport(AlarmKit)
            if #available(iOS 26.0, *) { MobileAlarmControls() }
            #endif
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("我的提醒").font(.headline)
                #if os(iOS)
                Text("后台仅在系统安排刷新时检查价格。")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
                if !alerts.monitoring {
                    Text("开启或恢复行情后开始监控。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if alerts.rules.isEmpty {
                Spacer()
                Text("还没有价格提醒").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(alerts.rules) { alert in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(alert.instrument.symbol).font(.subheadline.weight(.semibold))
                                    Text(alert.instrument.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 6)
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("\(alert.direction.title) \(alert.targetText) \(alert.instrument.quote)")
                                        .font(.subheadline.monospacedDigit())
                                    Text(alert.triggeredAt == nil ? "待触发" : "已触发")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Button(role: .destructive) { alerts.remove(alert.id) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除 \(alert.instrument.symbol) \(alert.targetText) 的提醒")
                            }
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(20)
    }

    private func add() {
        guard let target, !saving else { return }
        let chosenDirection = direction
        let currentPrice = reference()
        saving = true
        errorMessage = nil
        Task {
            defer { saving = false }
            do {
                guard try await PriceAlertNotifications.requestPermission() else {
                    errorMessage = "请在系统的通知设置中允许 cryptorui 灵动岛发送通知，再添加提醒。"
                    return
                }
                alerts.add(for: instrument, target: target, direction: chosenDirection, reference: currentPrice)
                input = ""
            } catch {
                errorMessage = "暂时无法申请通知权限，请再试一次。"
            }
        }
    }
}
