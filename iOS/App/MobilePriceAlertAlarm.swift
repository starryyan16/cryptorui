import AlarmKit
import SwiftUI

@available(iOS 26.0, *)
@MainActor
enum MobilePriceAlertAlarm {
    static let enabledKey = "PriceIsland.mobilePriceAlertAlarm"

    struct Metadata: AlarmMetadata {}

    static func authorize() async throws -> Bool {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized: return true
        case .notDetermined: return try await manager.requestAuthorization() == .authorized
        default: return false
        }
    }

    static func schedule(title: LocalizedStringResource) async throws {
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: title)
        } else {
            alert = .init(title: title, stopButton: .init(text: "停止", textColor: .white, systemImageName: "stop.fill"))
        }
        let attributes = AlarmAttributes<Metadata>(presentation: .init(alert: alert),
                                                    metadata: .init(), tintColor: .orange)
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: .fixed(Date.now.addingTimeInterval(5)), attributes: attributes
        )
        _ = try await AlarmManager.shared.schedule(id: UUID(), configuration: configuration)
    }

    static func ringIfEnabled(for symbol: String) {
        guard UserDefaults.standard.bool(forKey: enabledKey),
              AlarmManager.shared.authorizationState == .authorized else { return }
        Task {
            do {
                try await schedule(title: "\(symbol) 到价提醒")
            } catch {
                NSLog("Price alert system alarm failed: %@", error.localizedDescription)
            }
        }
    }
}

@available(iOS 26.0, *)
struct MobileAlarmControls: View {
    @AppStorage(MobilePriceAlertAlarm.enabledKey) private var enabled = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("到价后 5 秒响铃", isOn: Binding(get: { enabled }, set: { value in
                if value { request(test: false) }
                else { enabled = false; message = nil }
            }))
            .disabled(busy)
            .accessibilityIdentifier("price-alert-system-alarm")
            Button("测试响铃") { request(test: true) }
                .font(.caption)
                .disabled(busy)
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func request(test: Bool) {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                guard try await MobilePriceAlertAlarm.authorize() else {
                    enabled = false
                    message = "请在系统设置中允许 cryptorui 使用闹钟。"
                    return
                }
                if test {
                    try await MobilePriceAlertAlarm.schedule(title: "cryptorui 测试响铃")
                    message = "测试响铃已安排，约 5 秒后响铃。"
                } else {
                    enabled = true
                }
            } catch {
                message = "系统响铃暂时无法使用，请稍后重试。"
            }
        }
    }
}
