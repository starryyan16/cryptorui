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
private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let quotes = DesktopQuoteSession()
    private var launcher: NSWindow?
    private var panel: NSPanel?
    private var hostingView: NSHostingView<IslandView>?
    private var statusItem: NSStatusItem?
    private var visibilityItem: NSMenuItem?
    private var detailsItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var expanded = false
    private var visible = true
    private let placementKey = "PriceIsland.panelAnchor"
    private var dragOffset: NSPoint?

    private var savedAnchor: NSPoint? {
        guard let values = UserDefaults.standard.array(forKey: placementKey) as? [Double],
              values.count == 2, values.allSatisfy(\.isFinite) else { return nil }
        return NSPoint(x: values[0], y: values[1])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        showLauncher()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showLauncher()
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        quit()
        return false
    }

    private func showLauncher() {
        let window = launcher ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 150),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "BTC 灵动岛"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 8) {
            Text("BTCUSDT 永续")
                .font(.system(size: 21, weight: .semibold))
            Text("Binance · U 本位合约")
                .foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button("关闭") { [weak self] in self?.quit() }
                    .keyboardShortcut("q")
                Spacer()
                Button(panel == nil ? "开启" : "显示灵动岛") { [weak self] in self?.showQuotes() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 304, height: 150))
        if launcher == nil { window.center() }
        launcher = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func showQuotes() {
        launcher?.orderOut(nil)
        if panel == nil {
            quotes.enable()
            setupMenu()
            setupPanel()
        }
        visible = true
        visibilityItem?.title = "隐藏灵动岛"
        placePanel()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        placePanel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        quotes.stop()
        launcher?.orderOut(nil)
        panel?.orderOut(nil)
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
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
        let close = menu.addItem(withTitle: "关闭并退出", action: #selector(quit), keyEquivalent: "q")
        close.target = self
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
            togglePause: { [weak self] in self?.togglePause() },
            close: { [weak self] in self?.quit() },
            move: { [weak self] in self?.movePanel(translation: $0) },
            finishMove: { [weak self] in self?.finishMovingPanel() }
        )
    }

    private func movePanel(translation: CGSize) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let offset = dragOffset ?? NSPoint(
            x: mouse.x - translation.width - panel.frame.minX,
            y: mouse.y + translation.height - panel.frame.minY
        )
        dragOffset = offset
        // Screen coordinates stay stable while the SwiftUI view moves with the window.
        panel.setFrameOrigin(NSPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
    }

    private func finishMovingPanel() {
        guard dragOffset != nil, let panel else { return }
        dragOffset = nil
        let anchor = NSPoint(x: panel.frame.midX, y: panel.frame.maxY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) })
                ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? panel.screen else { return }
        let bounds = screen.visibleFrame
        let x = max(bounds.minX, min(anchor.x, bounds.maxX - 1))
        let y = max(bounds.minY, min(anchor.y, bounds.maxY - 1))
        UserDefaults.standard.set([Double(x), Double(y)], forKey: placementKey)
        placePanel()
    }

    private func placePanel() {
        let anchor = savedAnchor
        let screens = NSScreen.screens
        let savedScreen = anchor.flatMap { point in screens.first { $0.frame.contains(point) } }
        guard visible, let panel, let screen = savedScreen
                ?? screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else {
            panel?.orderOut(nil)
            return
        }

        let frame = IslandLayout.frame(
            expanded: expanded,
            screen: screen.frame,
            visible: screen.visibleFrame,
            topInset: screen.safeAreaInsets.top,
            anchor: savedScreen == nil ? nil : anchor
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
