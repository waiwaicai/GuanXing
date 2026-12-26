import GuanXingCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PrivateEntry: Hashable {
    case detail(VodItem)
    case sections(VodItem)
    case player(VodItem, PlayLine, Int)
    case privateResume(PrivatePlaybackProgress, Int)
    case privateResumePlayback(PrivatePlaybackProgress, Int, Int, PlayLine)
}

private enum PrivateDownloadState: Equatable { case loading, failed }

struct PrivateInterfaceView: View {
    static func make(snapshot: PrivateCatalogSnapshot, item: VodItem) -> PrivateInterfaceView {
        var page = PrivateInterfaceView()
        page.initialSnapshot = snapshot
        page.initialItem = item
        return page
    }
    fileprivate var initialSnapshot: PrivateCatalogSnapshot?
    fileprivate var initialItem: VodItem?
    @Environment(\.dismiss) var dismiss
    @Environment(AppModel.self) var app
    @AppStorage("privateInterfaceEnabled") var enabled = false
    @State private var path: [PrivateEntry] = []
    @State var snapshot = PrivateCatalogSnapshot()
    @State private var value = ""
    @State private var message: String?
    @State var loading = false
    @State private var activeURL: String?
    @State private var offers: [PrivateSourceOffer] = PrivateSourceCatalog.current.offers
    @State private var downloads: [String: PrivateDownloadState] = [:]
    @State private var showBackupPicker = false
    @State private var backupItem: PhotosPickerItem?
    @State var pendingBackup: PrivateLibraryExport?
    @State private var confirmReplace = false
    @State var notice: String?
    @State var pendingTransfer: TransferFile?
    @State private var scopeGeneration = 0
    @State private var session = PrivatePlaybackCoordinator(files: PrivateLibraryFiles(directory: FileManager.default.temporaryDirectory))

    var body: some View {
        ZStack {
            GXTheme.background.ignoresSafeArea()
            privateContent
        }
        .task {
            snapshot = store().load()
            offers = PrivateSourceCatalog.current.offers
        }
        .onAppear {
            scopeGeneration += 1
            app.pendingPrivateOpen = false
            app.isIsolated = true
            let token = app.privateSessionToken
            if let token, session.token == token {
                session.open()
            } else {
                session = PrivatePlaybackCoordinator(files: app.privateLibraryFiles)
                app.privateSessionToken = session.token
                session.open()
            }
            snapshot = store().load()
            if pendingBackup == nil, let stored = DataLoader.readImportedLibrary(app: app) {
                pendingBackup = stored
                confirmReplace = true
            }
        }
        .onDisappear {
            scopeGeneration += 1
            let generation = scopeGeneration
            let currentScope = app.isIsolated
            Task { @MainActor in
                // 配置面板或系统选择器关闭时，只要仍处于隔离页就不撤销启用。
                await Task.yield()
                guard scopeGeneration == generation, app.isIsolated == currentScope else { return }
                app.privateSessionToken = nil
                session.close()
                app.isIsolated = false
                enabled = false
            }
        }
        .confirmationDialog("用备份替换整个隐私库？", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("替换隐私库", role: .destructive) {
                if let pendingBackup { commitBackup(pendingBackup) }
                pendingBackup = nil
            }
            Button("取消", role: .cancel) { pendingBackup = nil }
        } message: { Text("仅替换隐私源、目录与私有直播列表。普通片库和观看记录不在备份中。") }
    }

    fileprivate var privateContent: some View {
        NavigationStack(path: $path) {
                PrivateSectionsView(item: initialItem ?? VodItem(sourceID: "", sourceName: "", vodID: "", name: "隐私"), snapshot: initialSnapshot ?? snapshot)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }
                            .accessibilityLabel("关闭隐私界面")
                    }
                }
                .sheet(item: $pendingTransfer) { file in
                    ActivityShareSheet(activityURL: file.url) { pendingTransfer = nil }
                }
                .navigationDestination(for: PrivateEntry.self) { destination in
                    switch destination {
                    case .detail(let item): PrivateDetailView(item: item, snapshot: snapshot)
                    case .sections(let item): PrivateSectionsView(item: item, snapshot: snapshot)
                    case .player(let item, let line, let index):
                        if let source = snapshot.sources.first(where: { $0.id == item.sourceID && $0.isEnabled }) {
                            PrivatePlayerView(item: item, line: line, episodeIndex: index, source: source, session: session)
                        } else {
                            Text("请先启用此隐私源再播放。").font(.caption).foregroundStyle(GXTheme.secondaryText)
                        }
                    case .privateResume(let entry, let line):
                        PrivateResumePlaybackView(entry: entry, lineIndex: line, snapshot: snapshot, session: session, path: $path)
                    case .privateResumePlayback(let entry, let line, let episode, let resolved):
                        if !entry.isWatched, let source = snapshot.sources.first(where: { $0.id == entry.item.sourceID && $0.isEnabled }) {
                            PrivatePlayerView(item: entry.item, line: resolved, episodeIndex: episode, source: source, session: session, resumePosition: entry.position)
                        } else {
                            Text("请重新启用此隐私源。").font(.caption).foregroundStyle(GXTheme.secondaryText)
                        }
                    }
                }
                .navigationDestination(isPresented: Binding(get: { activeURL != nil }, set: { if !$0 { activeURL = nil } })) {
                    if let activeURL = activeURL { PrivateWebView(urlString: activeURL) }
                }
        }
    }

    @ViewBuilder fileprivate var managerContent: some View {
        VStack(spacing: 8) {
            controlStrip
            if let message {
                Text(message).font(.caption2).foregroundStyle(GXTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            }
            List { resumeSection; adultSourcesSection; catalogSection; repositoriesSection }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
        }.padding(.top, 5)
    }

    fileprivate func store() -> PrivateCatalogStore { PrivateCatalogStore(files: app.privateLibraryFiles) }

    @ViewBuilder fileprivate var resumeSection: some View {
        let valid = session.progress.filter { entry in snapshot.sources.contains { $0.id == PrivateSourceCatalog.privateSourceID(entry.item.sourceID, in: snapshot) && $0.isEnabled } }
        if !valid.isEmpty {
            Section {
                ForEach(valid.prefix(12)) { entry in
                    HStack(spacing: 8) {
                        Button { if entry.isWatched {
                            if let source = snapshot.sources.first(where: { $0.id == entry.item.sourceID && $0.isEnabled }) {
                                openCatalog(source)
                            }
                        } else { path.append(.privateResume(entry, 0)) } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.item.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                                ProgressView(value: entry.fraction).tint(GXTheme.gold)
                                Text(entry.isWatched ? "已播完 · 可重播" : "从 \(Int(entry.position)) 秒继续").font(.caption2).foregroundStyle(GXTheme.secondaryText)
                            }
                        }.buttonStyle(.plain)
                        Button("清除") { session.remove(entry) }.font(.caption).foregroundStyle(GXTheme.secondaryText)
                    }.listRowBackground(GXTheme.surface)
                }
                Button("清空本机续播记录") { session.clear() }.font(.caption2).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            } header: {
                Text("仅存本机 · 隐私续播").foregroundStyle(GXTheme.gold)
            }
        }
    }

    fileprivate var controlStrip: some View {
        VStack(spacing: 9) {
            HStack {
                Text("私人片库").font(.headline).foregroundStyle(.white)
                if !snapshot.repositoryURLs.isEmpty {
                    Button { refresh() } label: { Image(systemName: "arrow.clockwise") }.disabled(loading)
                }
                Spacer()
                Button { enabled.toggle() } label: {
                    Label(enabled ? "已启用" : "未启用", systemImage: enabled ? "eye.fill" : "eye.slash")
                        .font(.caption.weight(.medium)).foregroundStyle(enabled ? GXTheme.gold : GXTheme.secondaryText)
                }.buttonStyle(.plain)
                .disabled(snapshot.sources.isEmpty)
                .opacity(snapshot.sources.isEmpty ? 0.45 : 1)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold))
                }.buttonStyle(.plain).accessibilityLabel("关闭隐私界面")
            }
            HStack(spacing: 8) {
                TextField("", text: $value, prompt: Text("手动导入订阅地址（支持多仓）").foregroundStyle(GXTheme.secondaryText.opacity(0.6)))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .font(.caption).foregroundStyle(.white)
                Button { add() } label: {
                    Image(systemName: "arrow.down.circle").foregroundStyle(GXTheme.gold)
                }.disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
            }
            .padding(.horizontal, 10).frame(height: 38)
            .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 14) {
                if loading { ProgressView().controlSize(.small).tint(GXTheme.gold) }
                Button("刷新已安装") { refreshInstalled() }.font(.caption)
                Button("导出隐私库") { exportLibrary() }.font(.caption)
                PhotosPicker(selection: $backupItem, matching: .images, preferredItemEncoding: .compatible) {
                    Text("导入隐私库").font(.caption)
                }
                Spacer()
            }.foregroundStyle(GXTheme.gold).disabled(loading)
            Text("隐私观看不进入普通历史与收藏。仅本页可发起播放；下载选项安装接口配置，不保存影片。关闭此页或重启 App 后会停用，重新打开时需确认。")
                .font(.caption2).foregroundStyle(GXTheme.secondaryText)
        }.padding(.horizontal)
        .onChange(of: backupItem) { _, selected in
            guard let selected else { return }
            Task {
                defer { backupItem = nil }
                if let data = try? await selected.loadTransferable(type: Data.self), data.count <= 2_000_000,
                   let decoded = try? DataLoader.decodeLibrary(data) {
                    pendingBackup = decoded
                    confirmReplace = true
                } else { message = "未能识别备份；请在本页导出的 HTML 中选择隐私库备份。当前数据未改变。" }
            }
        }
    }

    @ViewBuilder fileprivate var adultSourcesSection: some View {
        Section {
            ForEach(snapshot.sources) { source in
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle").foregroundStyle(GXTheme.secondaryText)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                        Text(source.host).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Toggle(source.name, isOn: Binding(
                        get: { source.isEnabled }, set: { toggle(source, enabled: $0) }
                    )).labelsHidden().tint(GXTheme.gold)
                    Button(source.name, systemImage: "chevron.right") { openCatalog(source) }
                        .labelStyle(.iconOnly).font(.caption2).foregroundStyle(GXTheme.secondaryText)
                }.listRowBackground(GXTheme.surface)
            }.onDelete(perform: deleteSources)
            if snapshot.sources.isEmpty {
                Text("暂无成人源，可在下方安装。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
        } header: {
            Text("成人源 · \(snapshot.sources.count)").foregroundStyle(GXTheme.gold)
        }
    }

    fileprivate var catalogSection: some View {
        Section {
            ForEach(Array(offers.enumerated()), id: \.element.id) { _, offer in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(offer.name).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                        Text(offer.summary).font(.caption2).foregroundStyle(GXTheme.secondaryText)
                        Text(offer.labels.joined(separator: " · ")).font(.caption2).foregroundStyle(GXTheme.comet)
                    }
                    Spacer()
                    let installed = snapshot.installedSources(offer.id)
                    if !installed.isEmpty {
                        Toggle("启用 \(offer.name)", isOn: Binding(
                            get: { installed.contains(where: \.isEnabled) },
                            set: { turnOn(offer, enabled: $0) }
                        )).labelsHidden().tint(GXTheme.gold)
                        Button("移除", role: .destructive) { uninstall(offer) }.font(.caption)
                    } else {
                        Button(downloads[offer.id] == .loading ? "下载中…" : "下载源") { install(offer) }
                            .font(.caption.weight(.medium)).disabled(downloads[offer.id] == .loading)
                    }
                }.listRowBackground(GXTheme.surface)
                if case .failed = downloads[offer.id] {
                    Text("本次下载失败，没有覆盖已有条目；稍后可重试。")
                        .font(.caption2).foregroundStyle(GXTheme.danger).listRowBackground(GXTheme.surface)
                }
            }
            HStack {
                Text("核对日期 \(PrivateSourceCatalog.current.verifiedAt) · 访问直播服务")
                    .font(.caption2).foregroundStyle(GXTheme.secondaryText)
                Spacer()
                Button("更新目录") { updateOffers() }.font(.caption).disabled(loading)
            }.listRowBackground(GXTheme.surface)
        } header: {
            Text("可选下载 · 仅限 18+").foregroundStyle(GXTheme.gold)
        }
    }

    @ViewBuilder fileprivate var repositoriesSection: some View {
        if !snapshot.liveSources.isEmpty {
            Section("私有直播") {
                ForEach(snapshot.liveSources) { source in
                    Text(source.name).font(.caption).foregroundStyle(.white).listRowBackground(GXTheme.surface)
                }.onDelete(perform: deleteLiveSources)
            }
        }
        Section("已添加地址") {
            ForEach(snapshot.repositoryURLs, id: \.self) { url in
                HStack {
                    Button { activeURL = url } label: {
                        HStack {
                            Image(systemName: "link").foregroundStyle(GXTheme.secondaryText)
                            Text(URL(string: url)?.host ?? url).font(.caption).foregroundStyle(.white).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(GXTheme.secondaryText)
                        }
                    }.buttonStyle(.plain)
                }.listRowBackground(GXTheme.surface)
            }.onDelete(perform: deleteRepositories)
            if snapshot.repositoryURLs.isEmpty {
                Text("多仓、单仓 JSON 与网页目录会分别展开；不展开机器标记为异常的子仓。")
                    .font(.caption2).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
        }
    }

    func persist() {
        if !store().save(snapshot) { message = "隐私库写入失败；请检查设备存储空间后重试。" }
    }

    fileprivate func catalogFile() -> PrivateCatalogSnapshot {
        store().load()
    }

    fileprivate func add() {
        let candidates = RepositoryInputParser.candidates(value)
        guard !candidates.isEmpty else { return }
        value = ""
        loading = true
        message = "正在下载并展开目录…"
        Task {
            var updated = catalogFile()
            var total = PrivateImportResult()
            for candidate in candidates {
                let imported = await PrivateRepositoryImporter().load(root: RepositoryInputParser.address(from: candidate), snapshot: updated)
                updated = imported.0
                total.append(imported.1)
            }
            finish(updated, total)
        }
    }

    fileprivate func refresh() {
        loading = true
        message = nil
        Task {
            var updated = catalogFile()
            var total = PrivateImportResult()
            for url in snapshot.repositoryURLs {
                let imported = await PrivateRepositoryImporter().load(root: url, snapshot: updated)
                updated = imported.0
                total.append(imported.1)
            }
            finish(updated, total)
        }
    }

    @MainActor fileprivate func finish(_ updated: PrivateCatalogSnapshot, _ result: PrivateImportResult) {
        snapshot = updated
        persist()
        loading = false
        var text = "本次新增 \(result.added)"
        if result.duplicates > 0 { text += "，重复 \(result.duplicates)" }
        if result.skipped > 0 { text += "，跳过 \(result.skipped)" }
        if !result.failures.isEmpty { text += "，失败 \(result.failures.count)，保留原副本" }
        message = text
    }

    fileprivate func refreshInstalled() {
        loading = true
        message = nil
        Task {
            let latest = catalogFile()
            let installed = latest.installedSources().compactMap { id in offers.first { $0.id == id } }
            let imported = await PrivateRepositoryImporter().install(installed, in: latest)
            let result = imported.1
            snapshot = imported.0
            persist()
            loading = false
            message = result.failedOffers > 0 ? "已刷新；\(result.failedOffers) 个失败，保留原副本" : "已刷新，新增 \(result.added)"
        }
    }

    fileprivate func install(_ offer: PrivateSourceOffer) {
        downloads[offer.id] = .loading
        loading = true
        Task {
            let imported = await PrivateRepositoryImporter().install([offer], in: catalogFile())
            snapshot = imported.0
            persist()
            loading = false
            downloads[offer.id] = imported.1.failedOffers > 0 ? .failed : nil
            message = imported.1.failedOffers > 0 ? "下载失败，已保留原副本。" : "已添加 \(offer.name)，请按需启用。"
        }
    }

    fileprivate func updateOffers() {
        loading = true
        Task {
            offers = PrivateSourceCatalog.current.offers
            let latest = catalogFile()
            let selected = Set(latest.installedOffers.values)
            let imported = await PrivateRepositoryImporter().install(offers.filter { selected.contains($0.id) }, in: latest)
            snapshot = imported.0
            persist()
            loading = false
            message = imported.1.failedOffers > 0 ? "部分条目下载失败；保留原副本" : "已核对并更新 \(imported.1.added) 个已安装条目。"
        }
    }

    fileprivate func turnOn(_ offer: PrivateSourceOffer, enabled: Bool) {
        for index in snapshot.sources.indices where snapshot.installedOffers[snapshot.sources[index].id] == offer.id {
            snapshot.sources[index].isEnabled = enabled
        }
        persist()
    }

    fileprivate func uninstall(_ offer: PrivateSourceOffer) {
        let removing = Set(snapshot.installedOffers.filter { $0.value == offer.id }.map(\.key))
        for id in removing { session.remove(id) }
        snapshot.installedOffers = snapshot.installedOffers.filter { $0.value != offer.id }
        snapshot.sources.removeAll { removing.contains($0.id) }
        snapshot.failedOfferIDs.removeAll { $0 == offer.id }
        persist()
    }

    fileprivate func toggle(_ source: VodSource, enabled: Bool) {
        guard let index = snapshot.sources.firstIndex(where: { $0.id == source.id }) else { return }
        snapshot.sources[index].isEnabled = enabled
        persist()
    }

    fileprivate func openCatalog(_ source: VodSource) {
        guard source.isEnabled else {
            message = "先在成人源列表启用「\(source.name)」，然后浏览。"
            return
        }
        if let installed = snapshot.installedOffers[source.id],
           let offer = offers.first(where: { $0.id == installed }),
           let id = offer.entryID, PrivateSourceCatalog.startsWithKnownEntry(offer: offer, source: source, id: id),
           let title = offer.entryTitle {
            path.append(.detail(source.privateItem(vodID: id, name: title)))
        } else {
            path.append(.sections(source.privateItem(vodID: "sections", name: source.name)))
        }
    }

    fileprivate func deleteSources(at offsets: IndexSet) {
        let deleting = Set(offsets.map { snapshot.sources[$0].id })
        for id in deleting { session.remove(id) }
        snapshot.sources.remove(atOffsets: offsets)
        snapshot.installedOffers = snapshot.installedOffers.filter { !deleting.contains($0.key) }
        persist()
    }

    fileprivate func deleteLiveSources(at offsets: IndexSet) {
        snapshot.liveSources.remove(atOffsets: offsets)
        persist()
    }

    fileprivate func deleteRepositories(at offsets: IndexSet) {
        snapshot.repositoryURLs.remove(atOffsets: offsets)
        if snapshot.repositoryURLs.isEmpty { enabled = false }
        persist()
    }
}
