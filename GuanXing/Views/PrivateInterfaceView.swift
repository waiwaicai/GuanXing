import WebKit

import SwiftUI

struct PrivateInterfaceView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("privateInterfaceEnabled") private var enabled = false
    @AppStorage("privateInterfaceURLs") private var urlsData = Data()
    @State private var value = ""
    @State private var message: String?
    @State private var loading = false
    @State private var activeURL: String?

    private var urls: [String] {
        (try? JSONDecoder().decode([String].self, from: urlsData)) ?? []
    }

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.medium))
                            .foregroundStyle(GXTheme.secondaryText)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                    Spacer()
                    if !urls.isEmpty {
                        Button(action: updateAll) {
                            Image(systemName: loading ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                                .font(.caption)
                                .foregroundStyle(GXTheme.secondaryText)
                                .frame(width: 28, height: 28)
                                .rotationEffect(.degrees(loading ? 360 : 0))
                                .animation(loading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: loading)
                        }
                        .buttonStyle(.plain)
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
                    Button(action: add) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(GXTheme.gold)
                            .frame(width: 38, height: 38)
                            .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .tint(GXTheme.gold)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                if let message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(GXTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(urls, id: \.self) { url in
                            HStack(spacing: 10) {
                                Button {
                                    enabled = true
                                    activeURL = url
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "link")
                                            .foregroundStyle(GXTheme.secondaryText)
                                        Text(URL(string: url)?.host ?? url)
                                            .font(.caption)
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(GXTheme.secondaryText)
                                    }
                                }
                                .buttonStyle(.plain)
                                Button { remove(url) } label: {
                                    Image(systemName: "minus")
                                        .foregroundStyle(GXTheme.danger.opacity(0.65))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(12)
                            .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .padding(16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: Binding(get: { activeURL != nil }, set: { if !$0 { activeURL = nil } })) {
            if let activeURL {
                PrivateWebView(urlString: activeURL)
            }
        }
    }

    private func persist(_ values: [String]) {
        if let data = try? JSONEncoder().encode(values) { urlsData = data }
    }

    private func add() {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else {
            message = "无效链接"
            return
        }
        var values = urls
        if !values.contains(trimmed) { values.append(trimmed) }
        persist(values)
        value = ""
        message = "✓"
    }

    private func remove(_ url: String) {
        persist(urls.filter { $0 != url })
        if urls.isEmpty { enabled = false }
    }

    private func updateAll() {
        loading = true
        message = nil
        Task {
            var working = 0
            for url in urls {
                guard let target = URL(string: url) else { continue }
                var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
                request.timeoutInterval = 12
                if let (_, response) = try? await URLSession.shared.data(for: request),
                   let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    working += 1
                }
            }
            loading = false
            message = "✓ \(working)/\(urls.count)"
        }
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
