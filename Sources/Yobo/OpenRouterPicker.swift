import SwiftUI

struct OpenRouterCatalog: Decodable {
    struct Entry: Decodable, Identifiable {
        let id: String
        let name: String
    }
    let data: [Entry]

    /**
     * Filters the public model catalog by display name or exact API ID.
     *
     * Empty queries keep the two general routing options near the top.
     *
     * @param {String} query - Partial model name or provider prefix.
     * @returns {Entry[]} Entries in display order.
     * @example
     * let models = catalog.matches("openrouter/free")
     */
    func matches(_ query: String) -> [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pinned = ["openrouter/auto", "openrouter/free"]
        return data.filter {
            term.isEmpty || $0.id.localizedCaseInsensitiveContains(term) || $0.name.localizedCaseInsensitiveContains(term)
        }.sorted {
            (pinned.firstIndex(of: $0.id) ?? pinned.count) < (pinned.firstIndex(of: $1.id) ?? pinned.count)
        }
    }
}

struct OpenRouterPicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var catalog: OpenRouterCatalog?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 10) {
            TextField("모델 이름 또는 ID 검색", text: $query)
                .textFieldStyle(SettingsFieldStyle())
            if let catalog {
                let matches = catalog.matches(query)
                if matches.isEmpty {
                    Text("검색 결과 없음").foregroundStyle(.secondary).frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(matches) { entry in
                                Button {
                                    selection = entry.id
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.name).fontWeight(.medium)
                                            Text(entry.id).font(.caption).foregroundStyle(.secondary)
                                        }
                                        .lineLimit(1)
                                        Spacer()
                                        if entry.id == selection {
                                            Image(systemName: "checkmark").foregroundStyle(Palette.accent)
                                        }
                                    }
                                    .padding(8).contentShape(Rectangle())
                                    .background(entry.id == selection ? Palette.accent.opacity(0.12) : .clear,
                                                in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(SoftButtonStyle())
                            }
                        }
                    }
                    .id(query)
                }
            } else if failed {
                VStack(spacing: 10) {
                    Text("모델 목록을 불러오지 못했어요.")
                    Button("다시 시도") { attempt += 1 }
                }.frame(maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .frame(width: 348, height: 320)
        .task(id: attempt) {
            failed = false
            do {
                let url = URL(string: "https://openrouter.ai/api/v1/models")!
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let result = try JSONDecoder().decode(OpenRouterCatalog.self, from: data)
                try Task.checkCancellation()
                catalog = result
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
