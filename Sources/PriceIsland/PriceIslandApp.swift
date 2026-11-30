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
    private let preferences = IslandPreferences()
    private var launcher: NSWindow?
    private var settings: NSWindow?
    private var panel: NSPanel?
    private var hostingView: NSHostingView<IslandView>?
    private var statusItem: NSStatusItem?
    private var visibilityItem: NSMenuItem?
    private var detailsItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var expanded = false
    private var expansion = IslandExpansion()
    private var hoverTask: Task<Void, Never>?
    private var visible = true
    private let placementKey = "PriceIsland.panelAnchor"
    private var dragOffset: NSPoint?

    private var savedAnchor: NSPoint? {
        guard let values = UserDefaults.standard.array(forKey: placementKey) as? [Double],
              values.count == 2, values.allSatisfy(\.isFinite) else { return nil }
        return NSPoint(x: values[0], y: values[1])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        preferences.onChange = { [weak self] oldOptions in
            guard let self else { return }
            if oldOptions.appearance != preferences.options.appearance { applyAppearance() }
            if oldOptions.expandsOnHover != preferences.options.expandsOnHover {
                pointerChanged()
                updateExpansion()
            }
            if oldOptions.showsChart != preferences.options.showsChart { placePanel() }
        }
        showLauncher()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showLauncher()
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === launcher else { return true }
        quit()
        return false
    }

    private func showLauncher() {
        let window = launcher ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 150),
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
                Button("偏好设置") { [weak self] in self?.openSettings() }
                Spacer()
                Button(panel == nil ? "开启" : "显示灵动岛") { [weak self] in self?.showQuotes() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 340, height: 150))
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
        pointerChanged()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        placePanel()
    }

    func applicationWillTerminate(_ notification: Notification) {
        quotes.stop()
        hoverTask?.cancel()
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
        let details = menu.addItem(withTitle: "固定展开", action: #selector(toggleDetails), keyEquivalent: "")
        details.target = self
        let pause = menu.addItem(withTitle: quotes.display.actionTitle, action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        let settings = menu.addItem(withTitle: "偏好设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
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
        let hostingView = IslandHostingView(rootView: islandView)
        hostingView.pointerChanged = { [weak self] in self?.pointerChanged() }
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
        applyAppearance()
    }

    private var islandView: IslandView {
        IslandView(
            feed: quotes.feed,
            display: quotes.display,
            preferences: preferences,
            expanded: expanded,
            pinned: expansion.pinned,
            toggleDetails: { [weak self] in self?.toggleDetails() },
            togglePause: { [weak self] in self?.togglePause() },
            openSettings: { [weak self] in self?.openSettings() },
            close: { [weak self] in self?.quit() },
            move: { [weak self] in self?.movePanel(translation: $0) },
            finishMove: { [weak self] in self?.finishMovingPanel() }
        )
    }

    private func movePanel(translation: CGSize) {
        guard let panel else { return }
        hoverTask?.cancel()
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
        pointerChanged()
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
            anchor: savedScreen == nil ? nil : anchor,
            showsChart: preferences.options.showsChart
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
        if !visible {
            hoverTask?.cancel()
            expansion.hovering = false
            updateExpansion()
        }
        visibilityItem?.title = visible ? "隐藏灵动岛" : "显示灵动岛"
        placePanel()
        if visible { pointerChanged() }
    }

    @objc private func toggleDetails() {
        if !visible { toggleVisibility() }
        expansion.pinned.toggle()
        detailsItem?.title = expansion.pinned ? "取消固定展开" : "固定展开"
        updateExpansion(forceRedraw: true)
    }

    private func pointerChanged() {
        hoverTask?.cancel()
        guard let panel, panel.isVisible, dragOffset == nil else { return }
        let inside = panel.frame.contains(NSEvent.mouseLocation)
        guard inside != expansion.hovering else { return }
        hoverTask = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: inside ? .milliseconds(110) : .milliseconds(190)) }
            catch { return }
            guard let self, let panel, panel.isVisible, dragOffset == nil,
                  panel.frame.contains(NSEvent.mouseLocation) == inside else { return }
            expansion.hovering = inside
            updateExpansion()
        }
    }

    private func updateExpansion(forceRedraw: Bool = false) {
        let next = expansion.isExpanded(automatically: preferences.options.expandsOnHover)
        let needsResize = next != expanded
        guard needsResize || forceRedraw else { return }
        expanded = next
        hostingView?.rootView = islandView
        if needsResize { placePanel() }
    }

    @objc private func openSettings() {
        if settings == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 618, height: 278),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "BTC 灵动岛偏好设置"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: IslandSettingsView(
                preferences: preferences,
                resetPosition: { [weak self] in self?.resetPanelPosition() },
                dismiss: { [weak window] in window?.close() }
            ))
            window.center()
            settings = window
        }
        applyAppearance()
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    private func resetPanelPosition() {
        UserDefaults.standard.removeObject(forKey: placementKey)
        placePanel()
        pointerChanged()
    }

    private func applyAppearance() {
        let appearance: NSAppearance?
        switch preferences.options.appearance {
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .system: appearance = nil
        }
        panel?.appearance = appearance
        settings?.appearance = appearance
    }
}

private final class IslandHostingView: NSHostingView<IslandView> {
    var pointerChanged: (() -> Void)?
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways],
                                  owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === pointerArea { pointerChanged?() }
        else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === pointerArea { pointerChanged?() }
        else { super.mouseExited(with: event) }
    }
}
