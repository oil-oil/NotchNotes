import AppKit
import CoreGraphics

struct NotchLayout: Equatable {
    let notchSize: NSSize
    let compactSize: NSSize
    let expandedSize: NSSize
    let compactTopOffset: CGFloat
    let expandedTopOffset: CGFloat
}

struct DisplayOption: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let name: String
}

struct DisplayMetrics: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let frame: NSRect
    let visibleFrame: NSRect
    let measuredNotchSize: NSSize
    let isBuiltIn: Bool
    let isMain: Bool
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }

        return CGDirectDisplayID(number.uint32Value)
    }

    var isBuiltInDisplay: Bool {
        guard let displayID else { return false }
        return CGDisplayIsBuiltin(displayID) != 0
    }

    var measuredNotchSize: NSSize {
        guard #available(macOS 12.0, *), safeAreaInsets.top > 0 else {
            return .zero
        }

        guard let leftArea = auxiliaryTopLeftArea, let rightArea = auxiliaryTopRightArea else {
            return .zero
        }

        let notchWidth = frame.width - leftArea.width - rightArea.width
        guard notchWidth > 0, notchWidth < frame.width else {
            return .zero
        }

        return NSSize(width: notchWidth, height: safeAreaInsets.top)
    }

    var displayMetrics: DisplayMetrics? {
        guard let displayID else { return nil }
        return DisplayMetrics(
            displayID: displayID,
            frame: frame,
            visibleFrame: visibleFrame,
            measuredNotchSize: measuredNotchSize,
            isBuiltIn: isBuiltInDisplay,
            isMain: self == NSScreen.main
        )
    }
}

@MainActor
enum NotchGeometry {
    static let fileDropTargetExtension: CGFloat = 28

    static func containsPoint(
        _ point: NSPoint,
        in rect: NSRect,
        inclusiveMaxEdge: Bool = true
    ) -> Bool {
        if !inclusiveMaxEdge {
            return rect.contains(point)
        }
        return point.x >= rect.minX
            && point.x <= rect.maxX
            && point.y >= rect.minY
            && point.y <= rect.maxY
    }

    static func screenContaining(
        point: NSPoint,
        in displays: [DisplayMetrics]
    ) -> DisplayMetrics? {
        guard !displays.isEmpty else { return nil }

        if let strictMatch = displays.first(where: { $0.frame.contains(point) }) {
            return strictMatch
        }

        if let edgeMatch = displays.first(where: { containsPoint(point, in: $0.frame, inclusiveMaxEdge: true) }) {
            return edgeMatch
        }

        return displays.min { lhs, rhs in
            squaredDistance(from: point, to: lhs.frame) < squaredDistance(from: point, to: rhs.frame)
        }
    }

    static func resolveDisplay(
        in displays: [DisplayMetrics],
        selection: DisplaySelection,
        pointerLocation: NSPoint? = nil
    ) -> DisplayMetrics? {
        guard !displays.isEmpty else { return nil }

        switch selection {
        case let .fixed(displayID):
            if let matched = displays.first(where: { $0.displayID == displayID }) {
                return matched
            }
            return displays.first(where: \.isBuiltIn)
                ?? displays.first(where: { $0.measuredNotchSize != .zero })
                ?? pointerLocation.flatMap { screenContaining(point: $0, in: displays) }
                ?? displays.first(where: \.isMain)
                ?? displays.first

        case .followPointer:
            if let pointerLocation,
               let pointerDisplay = screenContaining(point: pointerLocation, in: displays) {
                return pointerDisplay
            }
            return displays.first(where: \.isMain)
                ?? displays.first(where: \.isBuiltIn)
                ?? displays.first(where: { $0.measuredNotchSize != .zero })
                ?? displays.first
        }
    }

    static func targetScreen(
        selection: DisplaySelection,
        pointerLocation: NSPoint? = nil
    ) -> NSScreen? {
        let screens = NSScreen.screens
        let metrics = screens.compactMap(\.displayMetrics)
        if let resolved = resolveDisplay(
            in: metrics,
            selection: selection,
            pointerLocation: pointerLocation ?? NSEvent.mouseLocation
        ), let matchedScreen = screens.first(where: { $0.displayID == resolved.displayID }) {
            return matchedScreen
        }

        return NSScreen.main ?? screens.first
    }

    static func targetScreen(
        preferredDisplayID: CGDirectDisplayID? = nil,
        pointerLocation: NSPoint? = nil
    ) -> NSScreen? {
        let selection: DisplaySelection = preferredDisplayID.map(DisplaySelection.fixed) ?? .followPointer
        return targetScreen(selection: selection, pointerLocation: pointerLocation)
    }

    static func displayOptions(language: AppLanguage = .english) -> [DisplayOption] {
        var nameCounts: [String: Int] = [:]
        let builtInName = AppStrings(language: language).builtInDisplay

        return NSScreen.screens.compactMap { screen in
            guard let displayID = screen.displayID else { return nil }

            let baseName = screen.isBuiltInDisplay
                ? builtInName
                : screen.localizedName
            let occurrence = nameCounts[baseName, default: 0] + 1
            nameCounts[baseName] = occurrence
            let name = occurrence == 1 ? baseName : "\(baseName) \(occurrence)"

            return DisplayOption(id: displayID, name: name)
        }
    }

    static func layout(
        for screen: NSScreen?,
        sizePreference: DrawerSizePreference = .defaultPreference
    ) -> NotchLayout {
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        let measured = screen?.measuredNotchSize ?? .zero
        return layout(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            measuredNotchSize: measured,
            sizePreference: sizePreference
        )
    }

    static func layout(
        screenFrame: NSRect,
        visibleFrame: NSRect? = nil,
        measuredNotchSize: NSSize = .zero,
        sizePreference: DrawerSizePreference = .defaultPreference
    ) -> NotchLayout {
        let fallbackNotch = NSSize(width: 210, height: 32)
        let notch = measuredNotchSize == .zero ? fallbackNotch : measuredNotchSize

        let compactWidth = min(max(notch.width - 6, 182), 238)
        // A measured notch is the source of truth for the activation boundary.
        // Only screens without notch metrics use the compact fallback target.
        let compactHeight = measuredNotchSize == .zero
            ? min(max(fallbackNotch.height, 32), 38)
            : min(notch.height, 38)

        let desiredWidth: CGFloat
        let desiredHeight: CGFloat
        switch sizePreference.preset {
        case .small:
            desiredWidth = DrawerSizePreset.small.referenceSize?.width ?? 420
            desiredHeight = DrawerSizePreset.small.referenceSize?.height ?? 340
        case .medium:
            desiredWidth = min(max(notch.width + 220, 480), 540)
            desiredHeight = max(notch.height + 374, 408)
        case .large:
            desiredWidth = DrawerSizePreset.large.referenceSize?.width ?? 620
            desiredHeight = DrawerSizePreset.large.referenceSize?.height ?? 540
        case .custom:
            desiredWidth = DrawerSizeBounds.clampWidth(sizePreference.customSize.width)
            desiredHeight = DrawerSizeBounds.clampHeight(sizePreference.customSize.height)
        }

        let effectiveVisibleFrame = visibleFrame ?? screenFrame
        let maxAvailableWidth = max(screenFrame.width - 36, compactWidth)
        let heightAboveDock = screenFrame.maxY - effectiveVisibleFrame.minY - 16
        // Ensure the clamped floor can fit the tab bar, minimum editor area, and file shelf
        // without exceeding the physical screen height.
        let minimumContentHeight = min(compactHeight + 228, screenFrame.height)
        let maxAvailableHeight = max(
            min(screenFrame.height - 84, heightAboveDock),
            minimumContentHeight
        )

        let expandedWidth = min(desiredWidth, maxAvailableWidth)
        let expandedHeight = min(desiredHeight, maxAvailableHeight)

        return NotchLayout(
            notchSize: notch,
            compactSize: NSSize(width: compactWidth, height: compactHeight),
            expandedSize: NSSize(width: expandedWidth, height: expandedHeight),
            compactTopOffset: 0,
            expandedTopOffset: 0
        )
    }

    private static func squaredDistance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }

    static func activationFrame(for layout: NotchLayout, in screenFrame: NSRect) -> NSRect {
        let activationSize = NSSize(
            width: layout.notchSize.width,
            height: layout.notchSize.height
        )
        // AppKit rounds borderless window origins and sizes to whole points.
        // Give the window and the hit test identical whole-point bounds.
        var frame = topCenteredFrame(
            for: activationSize,
            topY: screenFrame.maxY + layout.compactTopOffset,
            in: screenFrame
        )
        let left = floor(frame.minX)
        let bottom = floor(frame.minY)
        frame.size.width = ceil(frame.maxX) - left
        frame.size.height = ceil(frame.maxY) - bottom
        frame.origin.x = left
        frame.origin.y = bottom
        return frame
    }

    static func fileDropFrame(for layout: NotchLayout, in screenFrame: NSRect) -> NSRect {
        var frame = activationFrame(for: layout, in: screenFrame)
        frame.origin.y -= fileDropTargetExtension
        frame.size.height += fileDropTargetExtension
        return frame
    }

    static func topCenteredFrame(
        for size: NSSize,
        topY: CGFloat,
        in screenFrame: NSRect
    ) -> NSRect {
        NSRect(
            x: screenFrame.midX - size.width / 2,
            y: topY - size.height,
            width: size.width,
            height: size.height
        )
    }
}
