import AppKit
import SwiftUI
import YoboCore

struct SearchView: View {
    @ObservedObject var model: YoboModel
    @ObservedObject var search: FileSearch

    var body: some View {
        VStack(spacing: 6) {
            SearchInput(text: $search.text, shouldFocus: model.expanded,
                        onMove: { search.moveSelection($0) }, onSubmit: { reveal in
                if let entry = search.results.first(where: { $0.id == search.selection }) { open(entry, reveal: reveal) }
            })
            .frame(height: 28)
            .accessibilityLabel("파일·폴더 검색")

            HStack(spacing: 8) {
                Picker("종류", selection: $search.kind) {
                    Text("전체").tag(SearchKind.all)
                    Text("파일").tag(SearchKind.files)
                    Text("폴더").tag(SearchKind.folders)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.mini).frame(width: 142)
                Button { search.chooseRoots() } label: {
                    Label(search.scopeLabel, systemImage: "folder")
                        .lineLimit(1).frame(maxWidth: 105, alignment: .leading)
                }
                .buttonStyle(.plain).help(search.roots.map(\.path).joined(separator: "\n") + "\n홈 폴더 검색은 Library·휴지통·패키지 내부 제외")
                Spacer(minLength: 0)
                if search.indexing || search.searching {
                    ProgressView().controlSize(.mini).scaleEffect(0.65).frame(width: 12, height: 12)
                }
                if let error = search.error {
                    Text(error).lineLimit(1).foregroundStyle(.orange).help(error)
                } else if search.waitingForFolder {
                    Text("폴더 접근 대기").foregroundStyle(.orange)
                        .help("폴더 접근 권한 또는 저장장치를 확인하거나, 검색 폴더를 변경하세요.")
                } else if !search.text.isEmpty {
                    Text("\(search.results.count)/\(search.total)개 · \(search.milliseconds == 0 ? "<1" : String(search.milliseconds))ms").monospacedDigit()
                } else {
                    Text("\(search.indexing ? "인덱싱" : "인덱스") \(search.indexedCount.formatted())개").monospacedDigit()
                }
                if !search.watching {
                    Image(systemName: "bolt.slash").foregroundStyle(.orange).help("자동 갱신 중지 · 검색 폴더를 다시 선택하세요")
                }
                if search.skipped > 0 || search.waitingForFolder {
                    Button {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    } label: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    .buttonStyle(.plain).help("접근 불가 \(search.skipped)개 · 전체 디스크 접근 설정")
                }
                Button { search.rebuild() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 18, height: 18)
                }
                .buttonStyle(.plain).disabled(search.indexing).help("다시 인덱싱")
            }
            .font(.system(size: 9)).foregroundStyle(Palette.secondary)
            .frame(height: 20)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(search.results) { entry in
                            resultRow(entry).id(entry.id)
                        }
                    }
                }
                .onChange(of: search.selection) { _, selection in
                    if let selection { proxy.scrollTo(selection, anchor: .center) }
                }
                .overlay {
                    if !search.searching && !search.text.isEmpty && search.results.isEmpty {
                        Text(search.indexing ? "인덱싱 중 · 아직 일치하는 항목 없음" : "검색 결과 없음")
                            .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    }
                }
            }
            .frame(height: 108)
        }
    }

    /**
     * Creates a result row with real file icons, path context, and explicit actions.
     *
     * @param {IndexedEntry} entry - The indexed file or folder reference.
     * @returns {some View} A selectable row supporting drag-out and context actions.
     * @example
     * resultRow(entry)
     */
    private func resultRow(_ entry: IndexedEntry) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                .resizable().frame(width: 23, height: 23)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text(entry.url.deletingLastPathComponent().path)
                    .font(.system(size: 9)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Button { model.add([entry.url]) } label: {
                Image(systemName: "pin").font(.system(size: 11)).frame(width: 25, height: 28)
            }
            .buttonStyle(.plain).help("Dropfile에 고정")
            Button { open(entry) } label: {
                Image(systemName: "arrow.up.forward").font(.system(size: 11)).frame(width: 25, height: 28)
            }
            .buttonStyle(.plain).help("열기 · Return")
        }
        .padding(.horizontal, 8).frame(height: 34)
        .background(.white.opacity(search.selection == entry.id ? 0.07 : 0.02), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(entry) }
        .onTapGesture { search.selection = entry.id }
        .onDrag { NSItemProvider(object: entry.url as NSURL) }
        .contextMenu {
            Button("열기") { open(entry) }
            Button("Finder에서 보기") { open(entry, reveal: true) }
            Button("Dropfile에 고정") { model.add([entry.url]) }
            Button("경로 복사") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.url.path, forType: .string)
            }
        }
        .help(entry.url.path)
    }

    /**
     * Opens or reveals a result and reports stale paths without fabricating success.
     *
     * @param {IndexedEntry} entry - The selected search result.
     * @param {Bool} [reveal=false] - Whether to select the item in Finder instead of opening it.
     * @returns {Void} No value.
     * @example
     * open(entry, reveal: true)
     */
    private func open(_ entry: IndexedEntry, reveal: Bool = false) {
        guard FileManager.default.fileExists(atPath: entry.url.path) else { model.showToast("항목을 찾을 수 없음"); return }
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
        else if !NSWorkspace.shared.open(entry.url) { model.showToast("항목을 열 수 없음") }
    }
}

struct SearchInput: NSViewRepresentable {
    @Binding var text: String
    let shouldFocus: Bool
    let onMove: (Int) -> Void
    let onSubmit: (Bool) -> Void

    /**
     * Creates a native search-field delegate for typing and keyboard navigation.
     *
     * @returns {Coordinator} The delegate retaining the current callbacks.
     * @example
     * SearchInput(text: $text, shouldFocus: true, onMove: move, onSubmit: open)
     */
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /**
     * Creates a macOS search field with immediate Unicode-aware text notifications.
     *
     * @param {Context} context - The representable context containing the delegate.
     * @returns {NSSearchField} A native editable search input.
     * @example
     * SearchInput(text: $text, shouldFocus: true, onMove: move, onSubmit: open)
     */
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "파일·폴더 이름"
        field.font = .systemFont(ofSize: 12)
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.delegate = context.coordinator
        field.setAccessibilityIdentifier("search.input")
        return field
    }

    /**
     * Restores query text and focuses the field once per visible panel opening.
     *
     * @param {NSSearchField} field - The existing native search field.
     * @param {Context} context - The current bindings and keyboard callbacks.
     * @returns {Void} No value; inactive utility views never request keyboard focus.
     * @example
     * search.text = "report"
     */
    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if !shouldFocus { context.coordinator.didFocus = false }
        if shouldFocus && !context.coordinator.didFocus {
            DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
                guard let field, let window = field.window, coordinator?.parent.shouldFocus == true else { return }
                coordinator?.didFocus = window.makeFirstResponder(field)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchInput
        var didFocus = false

        /**
         * Retains the representable's current text binding and navigation callbacks.
         *
         * @param {SearchInput} parent - The search input owning this delegate.
         * @example
         * let coordinator = Coordinator(input)
         */
        init(_ parent: SearchInput) { self.parent = parent }

        /**
         * Publishes query changes after an input method finishes marked-text composition.
         *
         * @param {Notification} notification - The native text-change notification.
         * @returns {Void} No value.
         * @example
         * field.delegate = context.coordinator
         */
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            parent.text = field.stringValue
        }

        /**
         * Maps arrows to result selection and Return to opening the selected path.
         *
         * @param {NSControl} control - The search field receiving the command.
         * @param {NSTextView} textView - Its native field editor.
         * @param {Selector} commandSelector - The interpreted keyboard command.
         * @returns {Bool} True when the search UI handles this command.
         * @example
         * Return opens a result; Command-Return reveals it in Finder.
         */
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.moveDown(_:)) { parent.onMove(1); return true }
            if commandSelector == #selector(NSResponder.moveUp(_:)) { parent.onMove(-1); return true }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit(NSApp.currentEvent?.modifierFlags.contains(.command) == true)
                return true
            }
            return false
        }
    }
}
