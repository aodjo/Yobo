import AppKit
import SwiftUI

struct UtilitySwitcher: View {
    @ObservedObject var model: YoboModel
    @State private var menuPresented: Bool
    @State private var hoveredUtility: Utility?
    @State private var dismissal: Task<Void, Never>?

    /**
     * Creates an icon-only switcher with a hover-revealed utility list.
     *
     * A fixed transparent layout reserves room above the icon for hit testing;
     * opening the list never resizes the island or moves the anchor icon.
     *
     * @param {YoboModel} model - The current utility and motion preferences.
     * @param {Bool} [menuPresented=false] - The initial presentation state for previews.
     * @example
     * UtilitySwitcher(model: model)
     */
    init(model: YoboModel, menuPresented: Bool = false) {
        self.model = model
        _menuPresented = State(initialValue: menuPresented)
    }

    private var reducedMotion: Bool {
        model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        VStack(spacing: 6) {
            if menuPresented {
                menu
                    .transition(.opacity.combined(with: .scale(scale: reducedMotion ? 1 : 0.96, anchor: .bottom)))
                    .onHover { inside in
                        if inside { presentMenu() } else { scheduleDismissal() }
                    }
            }
            Button {
                if menuPresented { dismissMenu() } else { presentMenu() }
            } label: {
                Image(systemName: model.selected.symbol)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Palette.accent.opacity(menuPresented ? 1 : 0.8))
                    .contentTransition(.opacity)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { presentMenu() } else { scheduleDismissal() }
            }
            .accessibilityLabel("기능 선택 · \(model.selected.title)")
            .accessibilityValue(menuPresented ? "펼쳐짐" : "접힘")
            .accessibilityIdentifier("utility.switcher")
        }
        .frame(width: 136, height: 142, alignment: .bottom)
        .onChange(of: model.expanded) { _, expanded in
            if !expanded { dismissMenu() }
        }
        .onChange(of: model.dragging) { _, dragging in
            if dragging { dismissMenu() }
        }
        .onDisappear { dismissal?.cancel() }
    }

    private var menu: some View {
        VStack(spacing: 2) {
            ForEach(Utility.allCases, id: \.self) { utility in
                Button {
                    model.select(utility)
                    dismissMenu()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: utility.symbol).frame(width: 16)
                        Text(utility.title)
                        Spacer(minLength: 0)
                        if model.selected == utility {
                            Image(systemName: "checkmark").font(.system(size: 9, weight: .medium))
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(model.selected == utility ? Palette.accent : .white.opacity(0.75))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(.white.opacity(hoveredUtility == utility ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
                .onHover { inside in hoveredUtility = inside ? utility : nil }
                .accessibilityLabel(utility.title)
                .accessibilityAddTraits(model.selected == utility ? .isSelected : [])
                .accessibilityIdentifier("utility.\(utility.rawValue)")
            }
        }
        .padding(5)
        .background(Color(red: 0.09, green: 0.09, blue: 0.105), in: RoundedRectangle(cornerRadius: 11))
    }

    /**
     * Reveals the list and cancels a pending exit while the pointer enters it.
     *
     * @returns {Void} No value; closed islands and file drags do not open navigation.
     * @example
     * presentMenu()
     */
    private func presentMenu() {
        dismissal?.cancel()
        guard model.expanded, !model.dragging else { return }
        withAnimation(.easeOut(duration: reducedMotion ? 0.06 : 0.16)) { menuPresented = true }
    }

    /**
     * Hides the menu after selection, collapse, or a completed hover exit.
     *
     * @returns {Void} No value; the selected utility remains available on the icon.
     * @example
     * dismissMenu()
     */
    private func dismissMenu() {
        dismissal?.cancel()
        hoveredUtility = nil
        withAnimation(.easeOut(duration: reducedMotion ? 0.06 : 0.12)) { menuPresented = false }
    }

    /**
     * Bridges the small pointer-travel gap between the icon and the utility list.
     *
     * Entering either surface cancels this delay, avoiding flicker or a menu that
     * disappears before the pointer can reach an item.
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
            dismissMenu()
        }
    }
}
