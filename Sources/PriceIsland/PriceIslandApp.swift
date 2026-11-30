import AppKit
import SwiftUI

@main
enum PriceIslandApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let quotes = DesktopQuoteSession()
    private var panel: NSPanel?
    private var hostingView: NSHostingView<IslandView>?
    private var statusItem: NSStatusItem?
    private var visibilityItem: NSMenuItem?
    private var detailsItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var expanded = false
    private var visible = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        setupPanel()
        placePanel()
        quotes.start()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        placePanel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        quotes.stop()
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "₿"
        item.button?.font = .systemFont(ofSize: 16, weight: .semibold)
        item.button?.setAccessibilityLabel("BTC 灵动岛")

        let menu = NSMenu()
        let visibility = menu.addItem(withTitle: "隐藏灵动岛", action: #selector(toggleVisibility), keyEquivalent: "")
        visibility.target = self
        let details = menu.addItem(withTitle: "展开行情", action: #selector(toggleDetails), keyEquivalent: "")
        details.target = self
        let pause = menu.addItem(withTitle: quotes.display.actionTitle, action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出 BTC 灵动岛", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu

        statusItem = item
        visibilityItem = visibility
        detailsItem = details
        pauseItem = pause
    }

    private func setupPanel() {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let hostingView = NSHostingView(rootView: islandView)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.title = "BTC 灵动岛"
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        self.panel = panel
        self.hostingView = hostingView
    }

    private var islandView: IslandView {
        IslandView(
            feed: quotes.feed,
            display: quotes.display,
            expanded: expanded,
            toggleDetails: { [weak self] in self?.toggleDetails() },
            togglePause: { [weak self] in self?.togglePause() }
        )
    }

    private func placePanel() {
        guard visible, let panel,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.screens.first else {
            panel?.orderOut(nil)
            return
        }

        let frame = IslandLayout.frame(
            expanded: expanded,
            screen: screen.frame,
            visible: screen.visibleFrame,
            topInset: screen.safeAreaInsets.top
        )
        panel.setFrame(frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    @objc private func togglePause() {
        quotes.togglePause()
        pauseItem?.title = quotes.display.actionTitle
        hostingView?.rootView = islandView
    }

    @objc private func toggleVisibility() {
        visible.toggle()
        visibilityItem?.title = visible ? "隐藏灵动岛" : "显示灵动岛"
        placePanel()
    }

    @objc private func toggleDetails() {
        if !visible { toggleVisibility() }
        expanded.toggle()
        hostingView?.rootView = islandView
        detailsItem?.title = expanded ? "收起行情" : "展开行情"
        placePanel()
    }
}
