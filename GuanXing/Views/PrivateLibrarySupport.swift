import GuanXingCore
import PhotosUI
import SwiftUI
import UIKit

enum PrivateViewError: LocalizedError {
    case unavailable
    var errorDescription: String? { "片单暂时不可用，请稍后重试；当前列表不会改变。" }
}

@MainActor enum DataLoader {
    static func readImportedLibrary(app: AppModel) -> PrivateLibraryExport? {
        guard let data = UserDefaults.standard.data(forKey: "pendingPrivateLibraryImport"),
              data.count <= 2_000_000 else { return nil }
        UserDefaults.standard.removeObject(forKey: "pendingPrivateLibraryImport")
        return decodeLibrary(data)
    }

    static func decodeLibrary(_ body: Data) -> PrivateLibraryExport? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let export = try? decoder.decode(PrivateLibraryExport.self, from: body),
              export.sources.count <= 1_024, export.liveSources.count <= 1_024, export.installedCatalog.count <= 1_024,
              export.sources.allSatisfy({ $0.isAdult && URLNormalizer.normalized($0.api) != nil }),
              export.liveSources.allSatisfy({ URLNormalizer.normalized($0.url) != nil }) else { return nil }
        return export
    }
}

extension PrivateInterfaceView {
    func exportLibrary() {
        do {
            let archive = PrivateLibraryExport(
                sources: snapshot.sources, liveSources: snapshot.liveSources,
                installedCatalog: snapshot.installedOffers.reduce(into: [String: PrivateSourceOffer]()) { offers, pair in
                    guard let found = PrivateSourceCatalog.current.offers.first(where: { $0.id == pair.value }) else { return }
                    offers[pair.key] = found
                }
            )
            let url = try app.privateLibraryFiles.writeBackup(archive)
            let json = try Data(contentsOf: url)
            let encoded = "\u{FEFF}" + json.base64EncodedString()
            let uuid = UUID().uuidString
            let documentID = "private-library-" + uuid
            let pageURL = url.deletingLastPathComponent().appendingPathComponent(documentID + ".html")
            let html = """
            <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
            <title>观星隐私库备份</title>
            <style>body{background:#090c13;color:#f7f9fc;font:17px system-ui;padding:24px}a{color:#f5ba59}small{color:#a3adc1}</style>
            <h1>观星 · 私有索引</h1><p><small>仅包含成人源配置、已安装目录和私有直播列表。不包含视频、收藏、历史或普通片库。文件以本机文件保护保存，不是加密包，请自行保管。</small></p>
            <p><small>分享面板中选择“存储到文件”，保留 HTML 和 TXT 两个文件。回到隐私页点“导入隐私库”，选择 HTML 再确认替换。</small></p>
            """
            guard let bytes = html.data(using: .utf8) else { throw PrivateViewError.unavailable }
            try PrivateFileProtection.write(bytes, to: pageURL)
            let txt = url.deletingLastPathComponent().appendingPathComponent(documentID + ".txt")
            try PrivateFileProtection.write(Data(encoded.utf8), to: txt)
            pendingTransfer = TransferFile(url: pageURL, payload: txt)
        } catch {
            notice = "导出失败：存储空间或文件保护不可用。"
        }
    }

    func commitBackup(_ export: PrivateLibraryExport) {
        var restored = PrivateCatalogSnapshot(sources: export.sources, liveSources: export.liveSources)
        for (id, offer) in export.installedCatalog where restored.sources.contains(where: { $0.id == id }) {
            let catalogID = PrivateSourceCatalog.current.offers.first(where: { $0.id == offer.id })?.id ?? offer.id
            guard catalogID.unicodeScalars.allSatisfy({ $0.value < 128 && $0.value != 32 }) else { continue }
            if let current = PrivateSourceCatalog.current.offers.first(where: { $0.id == catalogID }) {
                restored.installedOffers[id] = current.id
            } else if URLNormalizer.normalized(offer.api) != nil,
                      id.hasPrefix("private_offer_" + catalogID) || catalogID.hasPrefix("private_offer_" + id) {
                restored.installedOffers[id] = catalogID
            }
        }
        snapshot = restored
        persist()
        pendingBackup = nil
    }
}

struct TransferFile: Identifiable, Codable, Transferable, Hashable {
    var id: String { url.path + "|" + payload.path }
    let url: URL
    let payload: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .html) { file in SentTransferredFile(file.url) }
        FileRepresentation(importedContentType: .html) { file in
            TransferFile(url: file.file, payload: file.file)
        }
    }
}

extension VodSource {
    func privateItem(vodID: String, name: String) -> VodItem {
        VodItem(sourceID: id, sourceName: self.name, vodID: vodID, name: name)
    }
}

struct PrivateDetailView: View {
    let item: VodItem
    let snapshot: PrivateCatalogSnapshot
    @State private var detail: VodDetail?
    @State private var error: String?

    private var source: VodSource? { snapshot.sources.first { $0.id == item.sourceID && $0.isEnabled } }

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            Group {
                if let detail {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(detail.item.name).font(.title3.weight(.bold)).foregroundStyle(.white).textSelection(.enabled)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("当前隐私源：\(source?.name ?? detail.item.sourceName)").font(.caption).foregroundStyle(GXTheme.secondaryText)
                                if let synopsis = detail.content, !synopsis.isEmpty {
                                    Text(synopsis).font(.caption).foregroundStyle(GXTheme.secondaryText).lineLimit(12)
                                }
                            }
                            ForEach(detail.lines) { line in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(line.name).font(.caption).foregroundStyle(GXTheme.gold)
                                    ForEach(Array(line.episodes.enumerated()), id: \.element.id) { index, episode in
                                        NavigationLink(value: PrivateEntry.player(detail.item, line, index)) {
                                            HStack {
                                                Text(episode.name).font(.subheadline).foregroundStyle(.white).lineLimit(1)
                                                Spacer()
                                                Image(systemName: "play.circle.fill").foregroundStyle(GXTheme.gold)
                                            }.padding(12).background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }.padding()
                    }
                } else if let error {
                    Text(error).foregroundStyle(GXTheme.secondaryText).font(.caption).padding()
                } else { ProgressView().tint(GXTheme.gold) }
            }
        }
        .navigationTitle("选择播放线路").navigationBarTitleDisplayMode(.inline)
        .task {
            guard detail == nil, error == nil else { return }
            guard let source = snapshot.sources.first(where: { $0.id == item.sourceID && $0.isEnabled }) else {
                self.error = "请先启用此隐私源，再查看片单。"
                return
            }
            do {
                let result = try await PrivateCatalogClient(source: source).detail(id: item.vodID, fallbackName: item.name)
                detail = result
            } catch is CancellationError { }
            catch { self.error = PrivateViewError.unavailable.localizedDescription }
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityURL: URL
    let dismiss: () -> Void
    private var payloadURL: URL { activityURL.deletingPathExtension().appendingPathExtension("txt") }

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> UIActivityViewController {
            let controller = UIActivityViewController(activityItems: [activityURL, payloadURL], applicationActivities: nil)
            controller.popoverPresentationController?.sourceView = controller.view
            controller.completionWithItemsHandler = { _, _, _, _ in context.coordinator.dismiss() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    final class Coordinator {
        let dismiss: () -> Void
        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
    }
}

struct PrivateSectionsView: View {
    let item: VodItem
    let snapshot: PrivateCatalogSnapshot
    @State private var model: PrivateCatalogPageModel
    @State private var query = ""
    @State private var search: PrivateSearchModel?

    init(item: VodItem, snapshot: PrivateCatalogSnapshot) {
        self.item = item
        self.snapshot = snapshot
        _model = State(initialValue: PrivateCatalogPageModel(sourceID: item.sourceID))
    }

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            if let search {
                searchResults(search)
            } else {
                List {
                    HStack(spacing: 6) {
                        TextField("", text: $query, prompt: Text("搜索当前隐私源的片名").foregroundStyle(GXTheme.secondaryText))
                            .foregroundStyle(.white).autocorrectionDisabled().textInputAutocapitalization(.never).onSubmit { beginSearch() }
                        Button("搜索") { beginSearch() }.foregroundStyle(GXTheme.gold)
                            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.loading)
                    }.listRowBackground(GXTheme.surface)
                    if !model.categories.isEmpty {
                        Section("分类") {
                            ForEach(model.categories) { category in
                                Button(category.name) { changeCategory(category.id) }.font(.subheadline)
                                    .foregroundStyle(category.id == model.selectedCategory ? GXTheme.gold : .white)
                                    .listRowBackground(GXTheme.surface)
                            }
                        }
                    }
                    Section("影片") {
                        ForEach(model.items) { entry in
                            NavigationLink(value: PrivateEntry.detail(entry)) { Text(entry.name).foregroundStyle(.white).lineLimit(2) }
                                .listRowBackground(GXTheme.surface)
                        }
                    }
                    if let message = model.failure, model.items.isEmpty {
                        Text(message).font(.subheadline).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
                        Button("重试") { retry() }.foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
                    } else if model.items.isEmpty && model.loading {
                        ProgressView().tint(GXTheme.gold).frame(maxWidth: .infinity).listRowBackground(GXTheme.surface)
                    } else if model.page < model.pageCount {
                        Button("加载更多") { loadMore() }.foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .onDisappear { search?.clear() }
    }

    private func searchResults(_ model: PrivateSearchModel) -> some View {
        List {
            if model.searching { ProgressView("正在查询此成人源…").tint(GXTheme.gold).listRowBackground(GXTheme.surface) }
            if model.items.isEmpty && !model.searching {
                Text("此源没有匹配结果，或搜索接口暂时不可用。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
            ForEach(model.items) { entry in
                NavigationLink(value: PrivateEntry.detail(entry)) { Text(entry.name).foregroundStyle(.white).lineLimit(2) }
                    .listRowBackground(GXTheme.surface)
            }
            if !model.failures.isEmpty {
                Text("请求失败：" + model.failures.joined(separator: "、")).font(.caption).foregroundStyle(GXTheme.danger).listRowBackground(GXTheme.surface)
            }
            Button("清除搜索并返回目录") { search = nil }.foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
        }.scrollContentBackground(.hidden)
    }

    private var source: VodSource? {
        snapshot.sources.first { $0.id == item.sourceID && $0.isEnabled }
    }

    private func beginSearch() {
        guard let source, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let value = query
        let model = PrivateSearchModel()
        model.search(value, sources: [source])
        search = model
    }

    private func refresh() async {
        guard let source, model.items.isEmpty || model.failure != nil else { return }
        await model.load(source: source)
    }

    private func changeCategory(_ id: String) {
        guard let source else { return }
        Task { await model.load(source: source, category: id) }
    }

    private func loadMore() {
        guard let source else { return }
        Task { await model.loadMore(source: source) }
    }

    private func retry() {
        guard let source else { return }
        Task { await model.load(source: source, category: model.selectedCategory) }
    }
}

struct PrivatePlayerView: View {
    let item: VodItem
    let line: PlayLine
    let episodeIndex: Int
    let source: VodSource
    var session: PrivatePlaybackCoordinator?
    var resumePosition: Double = 0
    @State private var model: PlayerModel?
    @State private var failure: String?
    @State private var playbackPrepared = false
    @State private var signedRefreshCount = 0
    @State private var refreshingSignature = false
    @State private var signatureFailed = false
    @State private var invalidate: SignedResumeInvalidation?
    @State private var bufferedStart = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                PlayerSurface(player: model.player, fill: true)
                if model.isBuffering || model.isLoading { ProgressView().tint(.white) }
                if let error = model.errorMessage ?? failure {
                    Text(error).foregroundStyle(.white).font(.caption).padding(24)
                }
                if PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: line.episodes[episodeIndex].url, isPrivate: true, position: model.position, isPlaying: model.isPlaying, buffered: model.isBuffering || refreshingSignature, refreshCount: signedRefreshCount) && !model.reachedEnd {
                    Button(refreshingSignature ? "正在更新播放地址…" : (signatureFailed ? "重试刷新播放地址" : "刷新播放地址")) { refreshPlayback(model) }.font(.caption)
                            .padding(.vertical, 6).padding(.horizontal, 12).foregroundStyle(.white)
                            .background(.black.opacity(0.65)).disabled(refreshingSignature)
                }
            } else if let failure {
                Text(failure).foregroundStyle(.white).font(.caption).padding(24)
            } else { ProgressView().tint(.white) }
            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44) }
                        .accessibilityLabel("关闭隐私播放")
                    Spacer()
                }.padding()
                Spacer()
            }
        }
        .navigationBarBackButtonHidden(true).toolbar(.hidden, for: .navigationBar)
        .task { await prepare() }
        .onChange(of: source.isEnabled) { _, enabled in if !enabled, session?.revoked != true { dismiss() } }
        .onChange(of: model?.duration ?? 0) { _, _ in if let model { applyInitialSeek(model, allowInitiate: false) } }
        .onChange(of: model?.isPlaying ?? false) { _, active in if let model, active { applyInitialSeek(model, allowInitiate: true) } }
        .onDisappear {
            if let model, let episode = model.episode, SignedResumeScope.isSignatureURL(episode.url), episode.url != line.episodes[episodeIndex].url || resumePosition > 3 {
                invalidate = model.reachedEnd ? .watched : .interrupted
            }
            storeProgress()
            model?.teardown()
            model = nil
            playbackPrepared = false
            bufferedStart = false // 重进同一集重新定位；下一次播放时以新的恢复时间为界。
            refreshingSignature = false
            signatureFailed = false
        }
    }

    private func refreshPlayback(_ model: PlayerModel) {
        guard !refreshingSignature, model.isPrivate else { return }
        let before = model.episode?.url ?? ""
        refreshingSignature = true
        Task {
            defer { refreshingSignature = false }
            guard let candidate = await PrivateHentaiCityClient(source: source).playbackRefresh(previousURL: before, rejecting: before) else {
                signatureFailed = true
                return
            }
            var headers = source.headers
            if headers["Referer"] == nil { headers["Referer"] = source.referer + "/" }
            if headers["User-Agent"] == nil { headers["User-Agent"] = "Mozilla/5.0" }
            if await model.applyRefresh(PlaybackRequest(url: candidate, headers: headers), for: source) {
                signedRefreshCount += 1
                signatureFailed = false
                bufferedStart = false
            }
        }
    }

    private func storeProgress() {
        guard let snapshot = model?.progressSnapshot(allowPrivate: true) else { return }
        guard let session else { return }
        let saved = PrivateCatalogStore(files: session.files).load()
        let sourceID = PrivateSourceCatalog.privateSourceID(item.sourceID, in: saved)
        guard let sourceID, saved.sources.contains(where: { $0.id == sourceID || item.sourceID.hasPrefix($0.id + "_") }) else { return }
        let invalidation = SignedResumeScope.isSignatureURL(model?.episode?.url ?? line.episodes[episodeIndex].url) ? (invalidate ?? .playback) : nil
        session.record(item: VodItem(sourceID: sourceID, sourceName: item.sourceName, vodID: item.vodID, name: item.name),
                       line: snapshot.line, episodeIndex: snapshot.episodeIndex,
                       position: snapshot.position, duration: model?.duration ?? snapshot.duration, invalidation: invalidation)
    }

    @MainActor private func prepare() async {
        guard model == nil, failure == nil, line.episodes.indices.contains(episodeIndex) else { return }
        let url = line.episodes[episodeIndex].url
        var headers = source.headers
        if headers["Referer"] == nil { headers["Referer"] = source.referer + "/" }
        if headers["User-Agent"] == nil { headers["User-Agent"] = "Mozilla/5.0" }
        let launch = PlayerLaunch(item: item, detail: VodDetail(item: item, lines: [line]), lineName: line.name, episodeIndex: episodeIndex, startPosition: 0, isPrivate: true)
        guard PrivateCatalogClient.allowsHLS(url, for: source) else { failure = "当前隐私地址不在允许的原生 HLS 范围内。"; return }
        guard let player = PlayerModel.privateLaunch(launch, source: source, request: PlaybackRequest(url: url, headers: headers)) else { failure = "当前隐私播放请求无效。"; return }
        model = player
        await player.prepare()
        if let error = player.errorMessage { self.failure = "当前线路未能播放：" + error; return }
        playbackPrepared = true
        player.play()
    }

    private func applyInitialSeek(_ model: PlayerModel, allowInitiate: Bool) {
        guard playbackPrepared, !bufferedStart, model.duration > 0, model.player.currentItem != nil,
              let position = model.progressSnapshot(allowPrivate: true)?.position, !model.reachedEnd,
              let head = PrivatePlaybackTimeline.usableBuffer(model.bufferedDuration, duration: model.duration),
              let target = PrivatePlaybackTimeline.resumeTarget(position: position, duration: model.duration, resume: resumePosition, isPlaying: allowInitiate && model.isPlaying, bufferedHead: head) else { return }
        bufferedStart = true
        model.seek(to: target)
    }
}

struct PrivateResumePlaybackView: View {
    let entry: PrivatePlaybackProgress
    let lineIndex: Int
    let snapshot: PrivateCatalogSnapshot
    let session: PrivatePlaybackCoordinator
    @Binding var path: [PrivateEntry]
    @State private var ready = false
    @State private var failure: String?

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            VStack(spacing: 12) {
                if failure == nil && !ready { ProgressView().tint(GXTheme.gold) }
                if let failure { Text(failure).font(.caption).foregroundStyle(GXTheme.secondaryText).multilineTextAlignment(.center) }
            }.padding(20)
        }
        .navigationTitle("重新获取播放线路").navigationBarTitleDisplayMode(.inline)
        .task { await restore() }
    }

    @MainActor private func restore() async {
        guard !ready, failure == nil else { return }
        guard let sourceID = PrivateSourceCatalog.privateSourceID(entry.item.sourceID, in: snapshot),
              let source = snapshot.sources.first(where: { $0.id == sourceID && $0.isEnabled }) else {
            failure = "原隐私源已停用或移除。"
            return
        }
        let live = await session.resume(entry, source: source, lineIndex: lineIndex, episodeIndex: entry.episodeIndex, authority: (session.generation, lineIndex))
        guard let launch = live else {
            failure = "原片单线路已变化；未定位到上次观看的分集，未自动改播其他内容。"
            return
        }
        guard !session.revoked else { return }
        ready = true
        // 已解出的地址随本次临时路由；磁盘索引不保存 HLS 签名。
        path.append(.privateResumePlayback(entry, lineIndex, launch.episodeIndex, launch.detail.lines[lineIndex]))
    }
}
