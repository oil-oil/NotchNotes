import AppKit
import XCTest
@testable import NotchNotes

@MainActor
final class NotchGeometryTests: XCTestCase {
    func testFallbackActivationHeightDoesNotExtendBelowFallbackNotch() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let layout = NotchGeometry.layout(for: nil)

        let activationFrame = NotchGeometry.activationFrame(for: layout, in: screenFrame)

        XCTAssertEqual(layout.notchSize.height, 32)
        XCTAssertEqual(layout.compactSize.height, 32)
        XCTAssertEqual(activationFrame.height, layout.notchSize.height)
    }

    func testActivationFrameMatchesNotchInsteadOfExtendedDropTarget() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let layout = NotchLayout(
            notchSize: NSSize(width: 210, height: 32),
            compactSize: NSSize(width: 204, height: 34),
            expandedSize: NSSize(width: 480, height: 408),
            compactTopOffset: 0,
            expandedTopOffset: 0
        )

        let activationFrame = NotchGeometry.activationFrame(for: layout, in: screenFrame)
        let dropFrame = NotchGeometry.fileDropFrame(for: layout, in: screenFrame)

        XCTAssertEqual(activationFrame.width, 210)
        XCTAssertEqual(activationFrame.height, 32)
        XCTAssertEqual(activationFrame.midX, screenFrame.midX)
        XCTAssertEqual(activationFrame.maxY, screenFrame.maxY)
        XCTAssertEqual(dropFrame.maxY, activationFrame.maxY)
        XCTAssertEqual(
            dropFrame.height - activationFrame.height,
            NotchGeometry.fileDropTargetExtension
        )
    }

    func testWindowSizePresetsAndCustomDimensions() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let notch = NSSize(width: 210, height: 32)

        let smallLayout = NotchGeometry.layout(
            screenFrame: screenFrame,
            measuredNotchSize: notch,
            sizePreference: DrawerSizePreference(preset: .small, customSize: NSSize(width: 480, height: 408))
        )
        XCTAssertEqual(smallLayout.expandedSize, NSSize(width: 420, height: 340))

        let mediumLayout = NotchGeometry.layout(
            screenFrame: screenFrame,
            measuredNotchSize: notch,
            sizePreference: DrawerSizePreference(preset: .medium, customSize: NSSize(width: 480, height: 408))
        )
        XCTAssertEqual(mediumLayout.expandedSize, NSSize(width: 480, height: 408))

        let largeLayout = NotchGeometry.layout(
            screenFrame: screenFrame,
            measuredNotchSize: notch,
            sizePreference: DrawerSizePreference(preset: .large, customSize: NSSize(width: 480, height: 408))
        )
        XCTAssertEqual(largeLayout.expandedSize, NSSize(width: 620, height: 540))

        let customLayout = NotchGeometry.layout(
            screenFrame: screenFrame,
            measuredNotchSize: notch,
            sizePreference: DrawerSizePreference(preset: .custom, customSize: NSSize(width: 720, height: 520))
        )
        XCTAssertEqual(customLayout.expandedSize, NSSize(width: 720, height: 520))
    }

    func testDrawerSizeClampsSafelyToSmallScreensAndVisibleDockFrame() {
        let smallScreenFrame = NSRect(x: 0, y: 0, width: 800, height: 520)
        // Simulate a 60pt Dock along the bottom edge.
        let visibleFrame = NSRect(x: 0, y: 60, width: 800, height: 436)

        let hugeCustom = DrawerSizePreference(
            preset: .custom,
            customSize: NSSize(width: 1180, height: 860)
        )
        let layout = NotchGeometry.layout(
            screenFrame: smallScreenFrame,
            visibleFrame: visibleFrame,
            measuredNotchSize: .zero,
            sizePreference: hugeCustom
        )

        XCTAssertLessThanOrEqual(layout.expandedSize.width, smallScreenFrame.width - 36)
        XCTAssertLessThanOrEqual(layout.expandedSize.height, smallScreenFrame.height - 84)
        XCTAssertLessThanOrEqual(layout.expandedSize.height, smallScreenFrame.maxY - visibleFrame.minY - 16)
        XCTAssertEqual(layout.expandedSize.width, 764)
        XCTAssertEqual(layout.expandedSize.height, 436)

        // Centered frame stays completely within the screen horizontally and top-anchored vertically.
        let frame = NotchGeometry.topCenteredFrame(
            for: layout.expandedSize,
            topY: smallScreenFrame.maxY,
            in: smallScreenFrame
        )
        XCTAssertGreaterThanOrEqual(frame.minX, smallScreenFrame.minX)
        XCTAssertLessThanOrEqual(frame.maxX, smallScreenFrame.maxX)
        XCTAssertGreaterThanOrEqual(frame.minY, visibleFrame.minY)
        XCTAssertEqual(frame.maxY, smallScreenFrame.maxY)
    }

    func testMultiDisplayAutoFollowResolvesPointerScreenIncludingTopEdge() {
        let builtIn = DisplayMetrics(
            displayID: 1,
            frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 40, width: 1512, height: 910),
            measuredNotchSize: NSSize(width: 210, height: 32),
            isBuiltIn: true,
            isMain: true
        )
        let externalRight = DisplayMetrics(
            displayID: 2,
            frame: NSRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: NSRect(x: 1512, y: 0, width: 2560, height: 1415),
            measuredNotchSize: .zero,
            isBuiltIn: false,
            isMain: false
        )
        let displays = [builtIn, externalRight]

        // Pointer inside external display -> selects external display.
        let resolvedExternal = NotchGeometry.resolveDisplay(
            in: displays,
            selection: .followPointer,
            pointerLocation: NSPoint(x: 2800, y: 1420)
        )
        XCTAssertEqual(resolvedExternal?.displayID, 2)

        // Pointer pushed all the way to the exact top edge (y == frame.maxY) -> still selects external display.
        let resolvedTopEdge = NotchGeometry.resolveDisplay(
            in: displays,
            selection: .followPointer,
            pointerLocation: NSPoint(x: 2792, y: 1440)
        )
        XCTAssertEqual(resolvedTopEdge?.displayID, 2)

        // Activation frame top edge check accepts exact maxY pointer coordinates.
        let externalLayout = NotchGeometry.layout(screenFrame: externalRight.frame)
        let activation = NotchGeometry.activationFrame(for: externalLayout, in: externalRight.frame)
        XCTAssertTrue(NotchGeometry.containsPoint(NSPoint(x: activation.midX, y: externalRight.frame.maxY), in: activation))

        // Pointer on built-in display -> selects built-in display.
        let resolvedBuiltIn = NotchGeometry.resolveDisplay(
            in: displays,
            selection: .followPointer,
            pointerLocation: NSPoint(x: 756, y: 982)
        )
        XCTAssertEqual(resolvedBuiltIn?.displayID, 1)

        // Pointer in a coordinate gap outside both displays -> falls back to nearest display.
        let resolvedNearest = NotchGeometry.resolveDisplay(
            in: displays,
            selection: .followPointer,
            pointerLocation: NSPoint(x: 4200, y: 1500)
        )
        XCTAssertEqual(resolvedNearest?.displayID, 2)
    }

    func testPinnedDisplayIgnoresPointerAndFallsBackWhenDisconnected() {
        let builtIn = DisplayMetrics(
            displayID: 10,
            frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 950),
            measuredNotchSize: NSSize(width: 210, height: 32),
            isBuiltIn: true,
            isMain: false
        )
        let external = DisplayMetrics(
            displayID: 20,
            frame: NSRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: NSRect(x: 1512, y: 0, width: 2560, height: 1415),
            measuredNotchSize: .zero,
            isBuiltIn: false,
            isMain: true
        )

        // Pinned to built-in display stays pinned even when pointer is on external display.
        let pinned = NotchGeometry.resolveDisplay(
            in: [builtIn, external],
            selection: .fixed(10),
            pointerLocation: NSPoint(x: 2500, y: 1200)
        )
        XCTAssertEqual(pinned?.displayID, 10)

        // Pinned to disconnected display ID 99 falls back cleanly to built-in display.
        let disconnectedFallback = NotchGeometry.resolveDisplay(
            in: [builtIn, external],
            selection: .fixed(99),
            pointerLocation: NSPoint(x: 2500, y: 1200)
        )
        XCTAssertEqual(disconnectedFallback?.displayID, 10)
    }

    func testSmallAndMinimumCustomHeightsFitWithFileShelfVisible() {
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let notchVariants = [
            NSSize.zero,                  // 32pt fallback compact height
            NSSize(width: 210, height: 38) // 38pt maximum compact height
        ]
        let sizePreferences = [
            DrawerSizePreference(preset: .small, customSize: NSSize(width: 480, height: 408)),
            DrawerSizePreference(
                preset: .custom,
                customSize: NSSize(width: DrawerSizeBounds.minWidth, height: DrawerSizeBounds.minHeight)
            )
        ]

        for notch in notchVariants {
            for preference in sizePreferences {
                let layout = NotchGeometry.layout(
                    screenFrame: screenFrame,
                    measuredNotchSize: notch,
                    sizePreference: preference
                )
                let metrics = NotebookContentLayoutMetrics(layout: layout, isFileShelfVisible: true)
                XCTAssertLessThanOrEqual(
                    metrics.totalRequiredHeight,
                    layout.expandedSize.height,
                    "Content overflowed drawer height for preset=\(preference.preset) notch=\(notch)"
                )
                XCTAssertGreaterThanOrEqual(
                    metrics.textEditorHeight,
                    NotebookContentLayoutMetrics.minimumTextEditorHeight
                )
            }
        }
    }
}
