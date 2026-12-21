import CoreGraphics
import Foundation

/// Computes ColonyDesk's default window size: half the display's width (never
/// narrower than the width that keeps Colonist's desktop navigation sidebar)
/// at a 5:3 aspect ratio, fitted inside the usable screen area.
enum WindowLayoutOptimizer {
    /// Colonist switches from the compact bottom navigation to the desktop
    /// left sidebar at a viewport width of 992 px and up.
    static let desktopSidebarMinWidth: CGFloat = 992
    /// ColonyDesk's default window shape, including the title bar and toolbar.
    static let defaultAspectRatio: CGFloat = 5.0 / 3.0
    static let minimumWindowWidth: CGFloat = 480
    static let minimumWindowHeight: CGFloat = 340

    /// Returns the outer window size (width × height including the title bar and
    /// toolbar) fitted to the available screen budget.
    static func defaultFrameSize(
        monitorWidth: CGFloat,
        monitorHeight: CGFloat,
        maxWindowWidth: CGFloat,
        maxWindowHeight: CGFloat
    ) -> CGSize {
        let safeMonitorWidth = max(monitorWidth, 1)
        let maxWidth = max(maxWindowWidth, 1)
        let maxHeight = max(maxWindowHeight, 1)

        // Half the monitor width, raised to Colonist's desktop sidebar threshold
        // when the screen can fit that width. Height follows the 5:3 shape.
        var width = max(safeMonitorWidth * 0.5, min(desktopSidebarMinWidth, maxWidth))
        var height = width / defaultAspectRatio

        // Fit inside the available screen budget without changing the aspect ratio.
        let fit = min(1.0, maxWidth / width, maxHeight / height)
        width *= fit
        height *= fit

        // Honour the minimum usable window size where the display allows it.
        if width < minimumWindowWidth {
            width = min(minimumWindowWidth, maxWidth)
            height = width / defaultAspectRatio
        }
        if height < minimumWindowHeight {
            height = min(minimumWindowHeight, maxHeight)
            width = height * defaultAspectRatio
        }

        let finalFit = min(1.0, maxWidth / width, maxHeight / height)
        width *= finalFit
        height *= finalFit

        return CGSize(width: width.rounded(), height: height.rounded())
    }
}
