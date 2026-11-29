import CoreGraphics

enum IslandLayout {
    static func frame(expanded: Bool, screen: CGRect, visible: CGRect, topInset: CGFloat) -> CGRect {
        let width: CGFloat = expanded ? 304 : 248
        let height: CGFloat = expanded ? 143 : 36
        let top = min(screen.maxY - topInset, visible.maxY) - 6
        return CGRect(x: screen.midX - width / 2, y: top - height, width: width, height: height)
    }
}
