import CoreGraphics

enum IslandLayout {
    static func frame(expanded: Bool, screen: CGRect, visible: CGRect, topInset: CGFloat,
                      anchor: CGPoint? = nil) -> CGRect {
        let width: CGFloat = expanded ? 304 : 264
        let height: CGFloat = expanded ? 143 : 36
        let availableTop = min(screen.maxY - topInset, visible.maxY)
        let x = (anchor?.x ?? screen.midX) - width / 2
        let top = anchor?.y ?? availableTop - 6
        return CGRect(
            x: max(visible.minX, min(x, visible.maxX - width)),
            y: max(visible.minY, min(top, availableTop) - height),
            width: width,
            height: height
        )
    }
}
