import SwiftUI

struct IslandSettingsView: View {
    @Bindable var preferences: IslandPreferences
    let resetPosition: () -> Void
    let analysisCredentialsChanged: (Bool) -> Void
    let dismiss: () -> Void
    @State private var page: Page = .appearance
    @Environment(\.colorScheme) private var systemScheme

    private enum Page: String, CaseIterable {
        case appearance = "外观"
        case compact = "折叠栏"
        case expanded = "展开面板"
        case general = "通用"
        case analysis = "GPT 分析"

        var icon: String {
            switch self {
            case .appearance: "circle.lefthalf.filled"
            case .compact: "rectangle.topthird.inset.filled"
            case .expanded: "rectangle.expand.vertical"
            case .general: "gearshape"
            case .analysis: "sparkles"
            }
        }
    }

    private var scheme: ColorScheme { preferences.options.appearance.colorScheme ?? systemScheme }
    private var colors: IslandColors { IslandColors(scheme: scheme) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                Text(page.rawValue)
                    .font(.system(size: 25, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                controls
                Spacer(minLength: 0)
            }
            .padding(26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(colors.background)
        }
        .frame(width: 618, height: 278)
        .environment(\.colorScheme, scheme)
        .tint(colors.teal)
        .onExitCommand(perform: dismiss)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colors.teal)
                    .frame(width: 32, height: 32)
                    .background(colors.teal.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("cryptorui灵动岛").font(.system(size: 12, weight: .semibold))
                    Text("偏好设置").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 8)
            .padding(.bottom, 13)
            ForEach(Page.allCases, id: \.self) { item in
                Button {
                    page = item
                } label: {
                    Label(item.rawValue, systemImage: item.icon)
                        .font(.system(size: 12, weight: page == item ? .semibold : .regular))
                        .foregroundStyle(page == item ? colors.teal : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .background(page == item ? colors.teal.opacity(0.11) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(14)
        .padding(.top, 9)
        .frame(width: 156)
        .background(colors.surface.opacity(0.93))
    }

    @ViewBuilder
    private var controls: some View {
        switch page {
        case .appearance:
            group {
                Picker("色彩模式", selection: $preferences.options.appearance) {
                    ForEach(IslandAppearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
        case .compact:
            group {
                Toggle("显示市场标记", isOn: $preferences.options.showsContract)
                Divider()
                Toggle("显示行情连接状态", isOn: $preferences.options.showsCompactStatus)
            }
        case .expanded:
            group {
                Toggle("鼠标悬停时展开", isOn: $preferences.options.expandsOnHover)
                Divider()
                Toggle("显示行情图表", isOn: $preferences.options.showsChart)
                Divider()
                Toggle("显示彭博快讯", isOn: $preferences.options.showsNews)
            }
        case .analysis:
            group {
                OpenAIAnalysisSettings(credentialsChanged: analysisCredentialsChanged)
            }
        case .general:
            group {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("浮窗位置")
                        Text("可拖动浮窗右侧的三条横线。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("恢复默认位置", action: resetPosition)
                }
            }
        }
    }

    private func group(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .font(.system(size: 12))
            .toggleStyle(.switch)
            .controlSize(.small)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colors.line).allowsHitTesting(false) }
    }
}
