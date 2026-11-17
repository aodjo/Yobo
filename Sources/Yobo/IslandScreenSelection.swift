import AppKit
import CoreGraphics

struct IslandDisplayCandidate: Equatable {
    var id: CGDirectDisplayID
    var isBuiltIn: Bool
    var isActive: Bool
}

enum IslandScreenSelection {
    /**
     * Prefers an active built-in display before retaining an external display.
     *
     * Closing the laptop excludes its inactive panel. Reopening it restores the
     * built-in preference even when an external monitor remains the main display.
     * Without a built-in panel, a retained active display avoids focus-driven moves.
     *
     * @param {IslandDisplayCandidate[]} displays - The currently available displays.
     * @param {CGDirectDisplayID?} currentID - The island's previous display identifier.
     * @param {CGDirectDisplayID?} mainID - AppKit's current main display identifier.
     * @returns {CGDirectDisplayID?} The preferred active display, or nil when none exist.
     * @example
     * let selected = IslandScreenSelection.preferredID(in: displays, currentID: 2, mainID: 2)
     */
    static func preferredID(in displays: [IslandDisplayCandidate], currentID: CGDirectDisplayID?, mainID: CGDirectDisplayID?) -> CGDirectDisplayID? {
        let active = displays.filter(\.isActive)
        return active.first(where: \.isBuiltIn)?.id
            ?? active.first(where: { $0.id == currentID })?.id
            ?? active.first(where: { $0.id == mainID })?.id
            ?? active.first?.id
    }

    /**
     * Resolves the preferred display to a fresh AppKit screen instance.
     *
     * Selection uses Core Graphics built-in and active flags rather than names,
     * notch presence, pointer position, or the focused application's monitor.
     * Only screens in the current AppKit inventory can be selected.
     *
     * @param {NSScreen[]} screens - The current AppKit screen inventory.
     * @param {NSScreen?} current - The previously selected screen, if any.
     * @param {NSScreen?} main - AppKit's current main screen, if available.
     * @returns {NSScreen?} The current screen to anchor the island to, or nil.
     * @example
     * let screen = IslandScreenSelection.preferredScreen(in: NSScreen.screens, retaining: current, main: NSScreen.main)
     */
    @MainActor static func preferredScreen(in screens: [NSScreen], retaining current: NSScreen?, main: NSScreen?) -> NSScreen? {
        let candidates = screens.compactMap { screen -> IslandDisplayCandidate? in
            guard let id = displayID(of: screen) else { return nil }
            return IslandDisplayCandidate(id: id, isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                                          isActive: CGDisplayIsActive(id) != 0)
        }
        guard let selected = preferredID(in: candidates, currentID: displayID(of: current), mainID: displayID(of: main)) else { return nil }
        return screens.first(where: { displayID(of: $0) == selected })
    }

    /**
     * Reads the stable Core Graphics identifier associated with an AppKit screen.
     *
     * @param {NSScreen?} screen - A current or previously retained screen instance.
     * @returns {CGDirectDisplayID?} Its identifier, or nil when the screen is unavailable.
     * @example
     * let identifier = displayID(of: NSScreen.main)
     */
    @MainActor private static func displayID(of screen: NSScreen?) -> CGDirectDisplayID? {
        screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
