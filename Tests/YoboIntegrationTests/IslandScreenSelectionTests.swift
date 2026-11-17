import AppKit
import CoreGraphics
import XCTest
@testable import Yobo

final class IslandScreenSelectionTests: XCTestCase {
    /**
     * Verifies built-in priority even when the main and retained screens are external.
     *
     * Selection is independent of screen order or notch geometry, so laptops
     * without a physical notch receive the same placement preference.
     *
     * @returns {Void} No value; XCTest reports an external display taking precedence.
     * @example
     * swift test --filter testActiveBuiltInDisplayOverridesExternalSelection
     */
    func testActiveBuiltInDisplayOverridesExternalSelection() {
        let displays = [IslandDisplayCandidate(id: 2, isBuiltIn: false, isActive: true),
                        IslandDisplayCandidate(id: 1, isBuiltIn: true, isActive: true),
                        IslandDisplayCandidate(id: 3, isBuiltIn: false, isActive: true)]
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays, currentID: 3, mainID: 2), 1)
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays.reversed(), currentID: nil, mainID: 2), 1)
    }

    /**
     * Verifies stable external placement while the laptop panel is inactive.
     *
     * Focusing an application on another external monitor must not relocate the
     * island. A missing retained display falls back to the active main display.
     *
     * @returns {Void} No value; XCTest reports unstable or inactive selection.
     * @example
     * swift test --filter testInactiveBuiltInDisplayFallsBackToActiveExternal
     */
    func testInactiveBuiltInDisplayFallsBackToActiveExternal() {
        let displays = [IslandDisplayCandidate(id: 1, isBuiltIn: true, isActive: false),
                        IslandDisplayCandidate(id: 2, isBuiltIn: false, isActive: true),
                        IslandDisplayCandidate(id: 3, isBuiltIn: false, isActive: true)]
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays, currentID: 2, mainID: 3), 2)
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays, currentID: 1, mainID: 3), 3)
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays, currentID: 4, mainID: 4), 2)
    }

    /**
     * Verifies that reopening the laptop restores its screen after external fallback.
     *
     * The sequence covers lid closure, an external disconnect, and built-in
     * reactivation without requiring physical monitor changes during tests.
     *
     * @returns {Void} No value; XCTest reports a stale retained display.
     * @example
     * swift test --filter testBuiltInDisplayReturnsAfterReactivation
     */
    func testBuiltInDisplayReturnsAfterReactivation() {
        var displays = [IslandDisplayCandidate(id: 1, isBuiltIn: true, isActive: true),
                        IslandDisplayCandidate(id: 2, isBuiltIn: false, isActive: true)]
        var current = IslandScreenSelection.preferredID(in: displays, currentID: nil, mainID: 2)
        XCTAssertEqual(current, 1)
        displays[0].isActive = false
        current = IslandScreenSelection.preferredID(in: displays, currentID: current, mainID: 2)
        XCTAssertEqual(current, 2)
        displays[0].isActive = true
        current = IslandScreenSelection.preferredID(in: displays, currentID: current, mainID: 2)
        XCTAssertEqual(current, 1)
        displays.removeLast()
        XCTAssertEqual(IslandScreenSelection.preferredID(in: displays, currentID: 2, mainID: 2), 1)
    }

    /**
     * Verifies safe selection when no usable display remains.
     *
     * Sleeping or disconnected inventories must not return a stale display ID;
     * later screen-change notifications can resolve a fresh active candidate.
     *
     * @returns {Void} No value; XCTest reports a stale or inactive selection.
     * @example
     * swift test --filter testNoActiveDisplayProducesNoSelection
     */
    func testNoActiveDisplayProducesNoSelection() {
        XCTAssertNil(IslandScreenSelection.preferredID(in: [], currentID: 1, mainID: 2))
        let inactive = [IslandDisplayCandidate(id: 1, isBuiltIn: true, isActive: false),
                        IslandDisplayCandidate(id: 2, isBuiltIn: false, isActive: false)]
        XCTAssertNil(IslandScreenSelection.preferredID(in: inactive, currentID: 1, mainID: 2))
    }

    /**
     * Verifies the production adapter against the current native screen inventory.
     *
     * An active built-in screen must win over every proposed retained screen.
     * Machines without one still return a currently active external display.
     *
     * @returns {Void} No value; XCTest reports mismatched Core Graphics selection.
     * @example
     * swift test --filter testNativeScreenAdapterUsesCurrentDisplayFlags
     */
    @MainActor func testNativeScreenAdapterUsesCurrentDisplayFlags() {
        _ = NSApplication.shared
        let screens = NSScreen.screens
        let builtIn = screens.first {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0 && CGDisplayIsActive(id) != 0
        }
        let selected = IslandScreenSelection.preferredScreen(in: screens, retaining: screens.last, main: NSScreen.main)
        if let builtIn { XCTAssertTrue(selected === builtIn) }
        else if let selected {
            let id = selected.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
            XCTAssertNotEqual(CGDisplayIsActive(id), 0)
        }
        XCTAssertNil(IslandScreenSelection.preferredScreen(in: [], retaining: screens.first, main: NSScreen.main))
    }
}
