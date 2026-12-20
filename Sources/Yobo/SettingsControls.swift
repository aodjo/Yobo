import SwiftUI

struct SettingsButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.settingsReduceMotion) private var reduced

    /**
     * Gives actions consistent hit areas and immediate press feedback.
     *
     * @param {Configuration} configuration - SwiftUI label, role and press state.
     * @returns {some View} The styled button preserving its native action.
     * @example
     * Button("저장") {}.buttonStyle(SettingsButtonStyle(primary: true))
     */
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(primary ? Color.black : configuration.role == .destructive ? Color.red : Color.white.opacity(0.9))
            .padding(.horizontal, 12)
            .frame(minWidth: 56, minHeight: 30)
            .background(primary ? Palette.accent : .white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct SettingsMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let title: String
    let options: [Value]
    let width: CGFloat
    var symbol: String? = nil
    var tint: Color = Palette.accent
    let label: (Value) -> String
    @State private var hovered = false

    @State private var showing = false
    @State private var pointed: Value?
    @State private var query = ""
    @FocusState private var listFocused: Bool
    @Environment(\.settingsReduceMotion) private var reduced

    private var results: [Value] {
        options.filter { query.isEmpty || label($0).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Button {
            query = ""
            pointed = selection
            showing.toggle()
        } label: {
            HStack(spacing: 7) {
                if let symbol {
                    Image(systemName: symbol).foregroundStyle(tint).frame(width: 14)
                }
                Text(label(selection)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(hovered || showing ? 0.88 : 0.55))
                    .rotationEffect(.degrees(showing ? 180 : 0))
                    .animation(reduced ? nil : .smooth(duration: 0.2), value: showing)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11)
            .frame(width: width, height: 30)
            .background(.white.opacity(hovered || showing ? 0.115 : 0.065), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showing) { optionsView }
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }

    private var optionsView: some View {
        ScrollViewReader { reader in
            VStack(spacing: 6) {
                if options.count > 8 {
                    TextField("검색", text: $query)
                        .textFieldStyle(SettingsFieldStyle())
                        .onChange(of: query) { _, _ in
                            pointed = results.first
                            if let pointed { reader.scrollTo(pointed, anchor: .top) }
                        }
                        .onSubmit {
                            guard let pointed, results.contains(pointed) else { return }
                            selection = pointed
                            showing = false
                        }
                }
                ScrollView {
                    VStack(spacing: 2) {
                        if results.isEmpty {
                            Text("검색 결과 없음").font(.caption).foregroundStyle(.secondary).frame(height: 30)
                        }
                        ForEach(results, id: \.self) { option in
                            Button {
                                selection = option
                                showing = false
                            } label: {
                                HStack {
                                    Text(label(option)).lineLimit(1)
                                    Spacer()
                                    if selection == option {
                                        Image(systemName: "checkmark").fontWeight(.semibold)
                                    }
                                }
                                .foregroundStyle(selection == option ? Palette.accent : .white.opacity(0.9))
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(.white.opacity(pointed == option ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection == option ? .isSelected : [])
                            .onHover { if $0 { pointed = option } }
                            .id(option)
                        }
                    }
                }
                .frame(height: CGFloat(min(8, max(1, results.count))) * 32)
                .scrollBounceBehavior(.basedOnSize)
                .focusable(options.count <= 8)
                .focused($listFocused)
                .focusEffectDisabled()
                .onAppear {
                    listFocused = options.count <= 8
                    reader.scrollTo(selection, anchor: .center)
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .escape]) { key in
                if key.key == .escape { showing = false; return .handled }
                let values = results
                guard !values.isEmpty else { return .handled }
                let index = pointed.flatMap { values.firstIndex(of: $0) } ?? 0
                if key.key == .return {
                    selection = values[index]
                    showing = false
                } else {
                    let next = values[max(0, min(values.count - 1, index + (key.key == .upArrow ? -1 : 1)))]
                    pointed = next
                    reader.scrollTo(next)
                }
                return .handled
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(8)
        .frame(width: options.count > 8 ? 250 : 152)
        .environment(\.colorScheme, .dark)
    }
}

struct SettingsSwitch: View {
    @Binding var isOn: Bool
    let title: String
    @Environment(\.settingsReduceMotion) private var reduced
    @State private var hovered = false

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(isOn ? Palette.accent : .white.opacity(hovered ? 0.26 : 0.18))
                .frame(width: 38, height: 22)
                .overlay {
                    Circle()
                        .fill(isOn ? Color(red: 0.15, green: 0.13, blue: 0.23) : .white.opacity(0.9))
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        .frame(width: 16, height: 16)
                        .offset(x: isOn ? 8 : -8)
                }
                .frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduced ? nil : .smooth(duration: 0.23), value: isOn)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn).toggleStyle(.switch) }
    }
}

struct SettingsSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let title: String
    @State private var hovered = false
    @GestureState private var dragging = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.settingsReduceMotion) private var reduced
    private let radius: CGFloat = 9 /** Reserves space for the expanded thumb at both endpoints. */

    var body: some View {
        GeometryReader { proxy in
            let length = max(1, proxy.size.width - radius * 2)
            let progress = min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
            let position = CGFloat(progress) * length
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14)).frame(height: 5)
                Capsule().fill(Palette.accent).frame(width: position + radius, height: 5)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .frame(width: 16, height: 16)
                    .scaleEffect(enabled && (hovered || dragging) ? 1.12 : 1)
                    .animation(reduced ? nil : .smooth(duration: 0.16), value: hovered || dragging)
                    .offset(x: position + radius - 8)
            }
            .frame(height: 5)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { event in
                    guard enabled else { return }
                    let fraction = min(1, max(0, (event.location.x - radius) / length))
                    value = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
                })
        }
        .frame(height: 24)
        .opacity(enabled ? 1 : 0.35)
        .onHover { hovered = $0 }
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard enabled else { return .ignored }
            value = min(range.upperBound, max(range.lowerBound, value + (key.key == .leftArrow ? -0.01 : 0.01)))
            return .handled
        }
        .accessibilityRepresentation { Slider(value: $value, in: range) { Text(title) } }
    }
}

struct SettingsFieldStyle: TextFieldStyle {
    @FocusState private var focused: Bool

    /**
     * Provides a shared focus ring and padding for plain and secure inputs.
     *
     * @param {TextField} configuration - Native text field, including its bindings.
     * @returns {some View} The field with visible keyboard focus.
     * @example
     * TextField("모델", text: $model).textFieldStyle(SettingsFieldStyle())
     */
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(focused ? Palette.accent.opacity(0.8) : .white.opacity(0.07)))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

extension EnvironmentValues {
    @Entry var settingsReduceMotion = false
}
