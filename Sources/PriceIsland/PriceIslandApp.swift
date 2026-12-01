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
        app.mainMenu = makeMainMenu()
        withExtendedLifetime(delegate) { app.run() }
    }

    @MainActor
    static func makeMainMenu() -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: item.title)
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        menu.addItem(item)
        return menu
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let quotes = DesktopQuoteSession()
    private let preferences = IslandPreferences()
    private var settings: NSWindow?
    private var marketPicker: NSWindow?
    private var alertWindow: NSWindow?
    private var positionWindow: NSWindow?
    private let positions = ManualPositions()
    private let alerts = PriceAlerts.shared
    private let watch = MarketNewsWatch()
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
        PriceAlertNotifications.register()
        updateNewsWatch()
        alerts.setMonitoring(!quotes.display.isPaused)
        preferences.onChange = { [weak self] oldOptions in
            guard let self else { return }
            if oldOptions.showsNews != preferences.options.showsNews { updateNewsWatch() }
            if oldOptions.appearance != preferences.options.appearance { applyAppearance() }
            if oldOptions.expandsOnHover != preferences.options.expandsOnHover {
                pointerChanged()
                updateExpansion()
            }
            if oldOptions.showsChart != preferences.options.showsChart
                || oldOptions.showsNews != preferences.options.showsNews { placePanel() }
        }
        showQuotes()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showQuotes()
        return false
    }

    private func showQuotes() {
        if panel == nil {
            quotes.start()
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
        alerts.setMonitoring(false)
        watch.setActive(false)
        quotes.stop()
        IBKRRelayServer.shared.stop()
        hoverTask?.cancel()
        panel?.orderOut(nil)
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: nil)
        item.button?.setAccessibilityLabel("cryptorui灵动岛")

        let menu = NSMenu()
        let visibility = menu.addItem(withTitle: "隐藏灵动岛", action: #selector(toggleVisibility), keyEquivalent: "")
        visibility.target = self
        let details = menu.addItem(withTitle: "固定展开", action: #selector(toggleDetails), keyEquivalent: "")
        details.target = self
        let pause = menu.addItem(withTitle: quotes.display.actionTitle, action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        let market = menu.addItem(withTitle: "选择交易对…", action: #selector(openMarketPicker), keyEquivalent: "")
        market.target = self
        let priceAlerts = menu.addItem(withTitle: "价格提醒…", action: #selector(openAlerts), keyEquivalent: "")
        priceAlerts.target = self
        let position = menu.addItem(withTitle: "仓位盈亏…", action: #selector(openPosition), keyEquivalent: "")
        position.target = self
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
        panel.title = "cryptorui灵动岛"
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
            watch: watch,
            positions: positions,
            expanded: expanded && visible,
            pinned: expansion.pinned,
            toggleDetails: { [weak self] in self?.toggleDetails() },
            togglePause: { [weak self] in self?.togglePause() },
            openMarketPicker: { [weak self] in self?.openMarketPicker() },
            openAlerts: { [weak self] in self?.openAlerts() },
            openPosition: { [weak self] in self?.openPosition() },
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
            showsChart: preferences.options.showsChart,
            showsMarketDetails: quotes.feed.instrument.market != .spot,
            showsNews: preferences.options.showsNews && !quotes.feed.instrument.market.isStock,
            showsPosition: positions.position(for: quotes.feed.instrument) != nil,
            showsCandleSummary: !quotes.feed.instrument.market.isStock
        )
        panel.setFrame(frame, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    @objc private func togglePause() {
        quotes.togglePause()
        updateNewsWatch()
        alerts.setMonitoring(!quotes.display.isPaused)
        pauseItem?.title = quotes.display.actionTitle
        hostingView?.rootView = islandView
    }

    private func updateNewsWatch() {
        watch.setActive(!quotes.display.isPaused && preferences.options.showsNews)
    }

    @objc private func toggleVisibility() {
        visible.toggle()
        if !visible {
            hoverTask?.cancel()
            expansion.hovering = false
            updateExpansion()
        }
        visibilityItem?.title = visible ? "隐藏灵动岛" : "显示灵动岛"
        hostingView?.rootView = islandView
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
            window.title = "cryptorui灵动岛偏好设置"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: IslandSettingsView(
                preferences: preferences,
                resetPosition: { [weak self] in self?.resetPanelPosition() },
                analysisCredentialsChanged: { [weak self] in self?.watch.analysisCredentialsChanged(configured: $0) },
                dismiss: { [weak window] in window?.close() }
            ))
            window.center()
            settings = window
        }
        applyAppearance()
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func openAlerts() {
        if let alertWindow, alertWindow.isVisible {
            NSApp.activate()
            alertWindow.makeKeyAndOrderFront(nil)
            return
        }
        let instrument = quotes.feed.instrument
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 435, height: 425),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "cryptorui 灵动岛"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PriceAlertsView(
            instrument: instrument,
            reference: { [weak self] in
                guard let self, !quotes.display.isPaused, quotes.feed.instrument.id == instrument.id,
                      quotes.feed.connection == .live else { return nil }
                return quotes.feed.trade?.price
            },
            alerts: alerts,
            dismiss: { [weak window] in window?.close() }
        ))
        window.center()
        alertWindow = window
        applyAppearance()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openPosition() {
        if let positionWindow, positionWindow.isVisible {
            NSApp.activate()
            positionWindow.makeKeyAndOrderFront(nil)
            return
        }
        let instrument = quotes.feed.instrument
        let height: CGFloat = instrument.market.isContract ? 315 : 235
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "cryptorui 灵动岛"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ManualPositionEditor(
            instrument: instrument,
            position: positions.position(for: instrument),
            save: { [weak self, weak window] position in
                self?.positions.save(position, for: instrument)
                self?.placePanel()
                window?.close()
            },
            dismiss: { [weak window] in window?.close() }
        ))
        window.center()
        positionWindow = window
        applyAppearance()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openMarketPicker() {
        if let window = marketPicker, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 495),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "cryptorui灵动岛"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MarketPicker(selected: quotes.feed.instrument) { [weak self, weak window] instrument in
            guard let self else { return }
            alertWindow?.close()
            positionWindow?.close()
            quotes.select(instrument)
            hostingView?.rootView = islandView
            placePanel()
            window?.close()
        } dismiss: { [weak window] in window?.close() })
        window.center()
        marketPicker = window
        applyAppearance()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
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
        marketPicker?.appearance = appearance
        alertWindow?.appearance = appearance
        positionWindow?.appearance = appearance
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
