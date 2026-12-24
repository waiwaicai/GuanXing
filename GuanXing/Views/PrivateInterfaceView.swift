import GuanXingCore
import SwiftUI
import WebKit

struct PrivateInterfaceView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("privateInterfaceEnabled") private var enabled = false
    @State private var store = PrivateCatalogStore()
    @State private var snapshot = PrivateCatalogSnapshot()
    @State private var value = ""
    @State private var message: String?
    @State private var loading = false
    @State private var activeURL: String?

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    iconButton("chevron.left") { dismiss() }
                    Spacer()
                    if !snapshot.repositoryURLs.isEmpty {
                        iconButton("arrow.clockwise") { refresh() }
                            .disabled(loading)
                    }
                }
                HStack(spacing: 8) {
                    TextField("", text: $value, prompt: Text("https://").foregroundStyle(GXTheme.secondaryText.opacity(0.5)))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    iconButton("plus", tint: GXTheme.gold) { add() }
                        .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
                }
                HStack {
                    if loading { ProgressView().controlSize(.small).tint(GXTheme.gold) }
                    Spacer()
                    Toggle("", isOn: $enabled).labelsHidden().tint(GXTheme.gold)
                }
                if let message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                List {
                    if !snapshot.sources.isEmpty {
                        Section {
                            ForEach(snapshot.sources) { source in
                                HStack(spacing: 10) {
                                    Image(systemName: "play.rectangle")
                                        .foregroundStyle(GXTheme.secondaryText)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(source.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                                        Text(source.host).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { source.isEnabled },
                                        set: { toggle(source, enabled: $0) }
                                    )).labelsHidden().tint(GXTheme.gold)
                                }
                                .listRowBackground(GXTheme.surface)
                            }
                            .onDelete(perform: deleteSources)
                        }
                    }
                    if !snapshot.liveSources.isEmpty {
                        Section {
                            ForEach(snapshot.liveSources) { source in
                                HStack(spacing: 10) {
                                    Image(systemName: "tv").foregroundStyle(GXTheme.secondaryText)
                                    Text(source.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { source.isEnabled },
                                        set: { toggle(source, enabled: $0) }
                                    )).labelsHidden().tint(GXTheme.gold)
                                }
                                .listRowBackground(GXTheme.surface)
                            }
                            .onDelete(perform: deleteLiveSources)
                        }
                    }
                    Section {
                        ForEach(snapshot.repositoryURLs, id: \.self) { url in
                            HStack(spacing: 10) {
                                Button { activeURL = url } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "link").foregroundStyle(GXTheme.secondaryText)
                                        Text(URL(string: url)?.host ?? url)
                                            .font(.caption).foregroundStyle(.white).lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(GXTheme.secondaryText)
                                    }
                                }.buttonStyle(.plain)
                            }.listRowBackground(GXTheme.surface)
                        }
                        .onDelete(perform: deleteRepositories)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
            }
            .padding(16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(get: { activeURL != nil }, set: { if !$0 { activeURL = nil } })) {
            if let activeURL { PrivateWebView(urlString: activeURL) }
        }
        .onAppear { snapshot = store.load() }
    }

    private func iconButton(_ name: String, tint: Color = GXTheme.secondaryText, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func persist() { store.save(snapshot) }

    private func add() {
        let candidates = RepositoryInputParser.candidates(value)
        guard !candidates.isEmpty else { return }
        value = ""
        loading = true
        message = nil
        Task {
            var total = PrivateImportResult()
            var updated = snapshot
            for candidate in candidates {
                let importer = PrivateRepositoryImporter()
                let imported = await importer.load(root: RepositoryInputParser.address(from: candidate), snapshot: updated)
                updated = imported.0
                total.added += imported.1.added
                total.expanded += imported.1.expanded
                total.duplicates += imported.1.duplicates
                total.skipped += imported.1.skipped
                total.failures.append(contentsOf: imported.1.failures)
            }
            snapshot = updated
            persist()
            enabled = true
            loading = false
            message = summary(total)
        }
    }

    private func refresh() {
        loading = true
        message = nil
        Task {
            var total = PrivateImportResult()
            var updated = snapshot
            for url in snapshot.repositoryURLs {
                let imported = await PrivateRepositoryImporter().load(root: url, snapshot: updated)
                updated = imported.0
                total.added += imported.1.added
                total.expanded += imported.1.expanded
                total.duplicates += imported.1.duplicates
                total.failures.append(contentsOf: imported.1.failures)
            }
            snapshot = updated
            persist()
            loading = false
            message = summary(total)
        }
    }

    private func summary(_ result: PrivateImportResult) -> String {
        var text = "✓ \(result.added)"
        if result.expanded > 0 { text += " · ↗ \(result.expanded)" }
        if result.duplicates > 0 { text += " · = \(result.duplicates)" }
        if result.failures.isEmpty { return text }
        return text + " · ! \(result.failures.count)"
    }

    private func toggle(_ source: VodSource, enabled: Bool) {
        guard let index = snapshot.sources.firstIndex(where: { $0.id == source.id }) else { return }
        snapshot.sources[index].isEnabled = enabled
        persist()
    }

    private func toggle(_ source: LiveSource, enabled: Bool) {
        guard let index = snapshot.liveSources.firstIndex(where: { $0.id == source.id }) else { return }
        snapshot.liveSources[index].isEnabled = enabled
        persist()
    }

    private func deleteSources(at offsets: IndexSet) {
        snapshot.sources.remove(atOffsets: offsets)
        persist()
    }

    private func deleteLiveSources(at offsets: IndexSet) {
        snapshot.liveSources.remove(atOffsets: offsets)
        persist()
    }

    private func deleteRepositories(at offsets: IndexSet) {
        snapshot.repositoryURLs.remove(atOffsets: offsets)
        if snapshot.repositoryURLs.isEmpty { enabled = false }
        persist()
    }
}

private struct PrivateWebView: UIViewRepresentable {
    let urlString: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        if let url = URL(string: urlString) { view.load(URLRequest(url: url)) }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
