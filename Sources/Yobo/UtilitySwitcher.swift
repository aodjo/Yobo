import AppKit
import SwiftUI

struct UtilitySwitcher: View {
    @ObservedObject var model: YoboModel
    @State private var hoveredUtility: Utility?
    @State private var dismissal: Task<Void, Never>?

    private var reducedMotion: Bool {
        model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach([Utility.dropfile, .focus, .music], id: \.self) { utility in
                        utilityButton(utility)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                utilityButton(.home)
                HStack(spacing: 10) {
                    utilityButton(.notes)
                    Button {
                        model.select(.home)
                        model.aiHistoryPresented = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Palette.secondary)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(SoftButtonStyle()).disabled(model.isAskingAI)
                    .help("이전 대화").accessibilityLabel("이전 대화").accessibilityIdentifier("ai.history.open")
                    Button { model.onOpenSettings?() } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(Palette.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SoftButtonStyle())
                    .help("설정")
                    .accessibilityLabel("설정")
                    .accessibilityIdentifier("settings.open")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 12)
            .opacity(model.navigationRevealed ? 1 : 0)
            .offset(y: !reducedMotion && !model.navigationRevealed ? 6 : 0)
            .animation(.easeOut(duration: reducedMotion ? 0.06 : 0.18)
                .delay(model.navigationRevealed && !reducedMotion ? 0.06 : 0), value: model.navigationRevealed)
            .animation(.easeOut(duration: 0.12), value: hoveredUtility)
            .allowsHitTesting(model.navigationRevealed)
            .accessibilityHidden(!model.navigationRevealed)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32 + (model.navigationRevealed ? YoboModel.navigationRevealHeight : 0))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { revealNavigation() } else { scheduleDismissal() }
        }
        .onChange(of: model.expanded) { _, expanded in
            if !expanded { hideNavigation() }
        }
        .onChange(of: model.dragging) { _, dragging in
            if dragging { hideNavigation() }
        }
        .onChange(of: model.fileDragActive) { _, active in
            if active { hideNavigation() }
        }
        .onDisappear { dismissal?.cancel() }
    }

    /**
     * Builds one utility icon while keeping Home centered between the side groups.
     *
     * @param {Utility} utility - The destination to select.
     * @returns {some View} A compact icon with hover and accessibility feedback.
     * @example
     * utilityButton(.music)
     */
    private func utilityButton(_ utility: Utility) -> some View {
        Button { model.select(utility) } label: {
            Image(systemName: utility.symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(model.selected == utility ? Palette.accent : Palette.secondary)
                .scaleEffect(!reducedMotion && hoveredUtility == utility ? 1.08 : 1)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
        .onHover { inside in hoveredUtility = inside ? utility : nil }
        .help(utility.title)
        .accessibilityLabel(utility.title)
        .accessibilityAddTraits(model.selected == utility ? .isSelected : [])
        .accessibilityIdentifier("utility.\(utility.rawValue)")
    }

    /**
     * Expands the island's bottom region and reveals the horizontal utility icons.
     *
     * The native panel spring owns the size change. Only icon opacity and offset
     * use SwiftUI animation, preserving the island's fixed top attachment.
     *
     * @returns {Void} No value; closed islands and file drags do not reveal navigation.
     * @example
     * revealNavigation()
     */
    private func revealNavigation() {
        dismissal?.cancel()
        guard model.expanded, !model.dragging, !model.fileDragActive, !model.navigationRevealed else { return }
        model.navigationRevealed = true
        model.onResize?()
    }

    /**
     * Hides utility icons and restores the compact height of the expanded panel.
     *
     * @returns {Void} No value; the selected utility and its contents remain active.
     * @example
     * hideNavigation()
     */
    private func hideNavigation() {
        dismissal?.cancel()
        hoveredUtility = nil
        guard model.navigationRevealed else { return }
        model.navigationRevealed = false
        model.onResize?()
    }

    /**
     * Delays concealment briefly so small pointer movements do not flicker the footer.
     *
     * Reentering the bottom region cancels this task and reverses any active spring
     * continuously, without replacing the window or introducing a separate popup.
     *
     * @returns {Void} No value.
     * @example
     * scheduleDismissal()
     */
    private func scheduleDismissal() {
        dismissal?.cancel()
        dismissal = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            hideNavigation()
        }
    }
}
