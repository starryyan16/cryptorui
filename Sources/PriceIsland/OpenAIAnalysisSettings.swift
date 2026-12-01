import SwiftUI

struct OpenAIAnalysisSettings: View {
    let credentialsChanged: (Bool) -> Void
    @State private var key = ""
    @State private var hasKey = false
    @State private var message: String?

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(OpenAINewsAnalysis.modelName).fontWeight(.semibold)
                Spacer()
                Text(hasKey ? "密钥已保存" : "等待连接").foregroundStyle(.secondary)
            }
            Text("异动有匹配新闻时，向 OpenAI 发送公开标题和时间进行分析。API 按用量计费。")
                .font(.caption).foregroundStyle(.secondary)
            SecureField("输入 OpenAI API 密钥", text: $key)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("openai-news-key")
            HStack {
                Button("保存密钥", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmedKey.isEmpty)
                if hasKey {
                    Button("移除密钥", role: .destructive, action: remove)
                }
                Spacer()
                Link("获取 API 密钥", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            do {
                hasKey = try OpenAIKeychain.read() != nil
            } catch {
                message = OpenAINewsError.keychain.title
            }
        }
    }

    private func save() {
        guard trimmedKey.hasPrefix("sk-"), !trimmedKey.contains(where: \.isWhitespace) else {
            message = "请输入完整的 OpenAI API 密钥。"
            return
        }
        do {
            try OpenAIKeychain.save(trimmedKey)
            hasKey = true
            key = ""
            message = nil
            credentialsChanged(true)
        } catch {
            message = "无法将密钥保存到钥匙串。"
        }
    }

    private func remove() {
        do {
            try OpenAIKeychain.remove()
            hasKey = false
            key = ""
            message = nil
            credentialsChanged(false)
        } catch {
            message = "无法从钥匙串移除密钥。"
        }
    }
}
