import CoreGraphics

enum IslandLayout {
    static func frame(expanded: Bool, screen: CGRect, visible: CGRect, topInset: CGFloat,
                      anchor: CGPoint? = nil, showsChart: Bool = true, showsContractMetrics: Bool = false,
                      showsNews: Bool = true) -> CGRect {
        let width = min(CGFloat(expanded ? 372 : 286), visible.width)
        let expandedHeight: CGFloat = (showsChart ? 330 : 190) + (showsContractMetrics ? 60 : 0)
        let height = min(expanded ? expandedHeight + (showsNews ? 144 : 0) : 42, visible.height)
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
