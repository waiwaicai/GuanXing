import GuanXingCore
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 三点空间内的唯一配置页面。它由当前隐私会话直接驱动，不嵌入另一个 PrivateInterfaceView。
struct PrivateWorkspaceManager: View {
    @Environment(AppModel.self) private var app
    @Bindable var state: PrivateWorkspaceState
    @State private var snapshot = PrivateCatalogSnapshot()
    @State private var value = ""
    @State private var message: String?
    @State private var loading = false
    @State private var backupItem: PhotosPickerItem?
    @State private var pendingBackup: PrivateLibraryExport?
    @State private var confirmReplace = false
    @State private var notice: String?
    @State private var pendingTransfer: TransferFile?

    private var session: PrivateSessionRun { state.run ?? PrivateSessionRun(files: app.privateLibraryFiles) }

    private var store: PrivateCatalogStore { PrivateCatalogStore(files: app.privateLibraryFiles) }

    var body: some View {
        VStack(spacing: 0) {
            if let message {
                Text(message).font(.caption).foregroundStyle(message.contains("失败") || message.contains("未能") ? GXTheme.danger : GXTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
            }
            healthSummary
            List {
                sourceAccessSection
                installedSourcesSection
                repositorySection
                historySection
                backupSection
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
            .refreshable { refreshInstalled() }
        }
        .gxScreenBackground()
        .task {
            snapshot = state.snapshot
            notice = nil
        }
        .onChange(of: backupItem) { _, selected in
            guard let selected else { return }
            Task {
                defer { backupItem = nil }
                var data = try? await selected.loadTransferable(type: Data.self)
                if data == nil {
                    data = try? await selected.loadTransferable(type: URL.self).flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
                }
                if let data, data.count <= 2_000_000, let decoded = DataLoader.decodeLibrary(data) {
                    pendingBackup = decoded
                    confirmReplace = true
                } else {
                    notice = "未能选择备份文件，或未识别此 HTML。请重新选择本页导出的备份，数据未改变。"
                }
            }
        }
        .sheet(item: $pendingTransfer) { file in
            ActivityShareSheet(activityURL: file.url) { pendingTransfer = nil }
        }
        .confirmationDialog("用备份替换整个隐私库？", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("替换隐私库", role: .destructive) {
                if let pendingBackup { commitBackup(pendingBackup) }
                pendingBackup = nil
            }
            Button("取消", role: .cancel) { pendingBackup = nil }
        } message: { Text("备份不包含视频、收藏或普通观看记录。若备份里有私有源配置，将从下一轮新会话启用。") }
    }

    private var healthSummary: some View {
        HStack(spacing: 12) {
            Image(systemName: state.enabled ? "checkmark.circle.fill" : "eye.slash").foregroundStyle(state.enabled ? GXTheme.success : GXTheme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.enabled ? "本会话可浏览 · \(snapshot.sources.count) 个源 · \(snapshot.installedSources().count) 个已安装条目" : "当前关闭 · \(snapshot.sources.count) 个已保存源 · \(snapshot.installedSources().count) 个已安装条目")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                Text(state.enabled ? "关闭本空间或重启后停用，需要再次打开。" : "打开开关后，去「片源」选择自定义源。")
                    .font(.caption2).foregroundStyle(GXTheme.secondaryText)
            }
            Spacer()
            if loading { ProgressView().tint(GXTheme.gold) }
        }.padding(14).background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private var sourceAccessSection: some View {
        Section("会话") {
            HStack(spacing: 10) {
                Button { state.enable(!state.enabled, app: app); if state.enabled { snapshot = state.snapshot } } label: {
                    Label(state.enabled ? "已启用 · 点此关闭" : "未启用 · 点此启用", systemImage: state.enabled ? "eye.fill" : "eye.slash")
                        .font(.caption.weight(.medium)).foregroundStyle(state.enabled ? GXTheme.gold : GXTheme.secondaryText)
                        .padding(.horizontal, 12).frame(minHeight: 42)
                        .background(GXTheme.surfaceElevated, in: Capsule())
                }.buttonStyle(.plain).disabled(snapshot.sources.isEmpty)
                    .opacity(snapshot.sources.isEmpty ? 0.45 : 1)
                Spacer()
                Button("刷新已安装") { refreshInstalled() }.font(.caption).foregroundStyle(GXTheme.gold).disabled(loading)
            }.listRowBackground(GXTheme.surface)
            if snapshot.sources.isEmpty {
                Text("还没有可用的自定义源。在下方粘贴自己的订阅地址，导入后启用需要的源。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
        }
    }

    private var installedSourcesSection: some View {
        Section("已保存的订阅源 · \(snapshot.sources.count)") {
            ForEach(snapshot.sources) { source in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.name).font(.subheadline).foregroundStyle(.white).lineLimit(1)
                        Text(source.host).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                    Toggle(source.name, isOn: Binding(get: { source.isEnabled }, set: { toggle(source, enabled: $0) })).labelsHidden().tint(GXTheme.gold)
                }.listRowBackground(GXTheme.surface)
            }.onDelete(perform: deleteSources)
        }
    }

    private var repositorySection: some View {
        Section("独立订阅地址") {
            HStack(spacing: 8) {
                TextField("", text: $value, prompt: Text("粘贴自定义订阅地址（支持多仓）").foregroundStyle(GXTheme.secondaryText.opacity(0.6)))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .font(.caption).foregroundStyle(.white).frame(minHeight: 44)
                Button("导入") { add() }.font(.caption.weight(.semibold)).foregroundStyle(GXTheme.gold)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
            }.padding(.horizontal, 8).listRowBackground(GXTheme.surfaceElevated)
            if !snapshot.repositoryURLs.isEmpty {
                Button("刷新全部已添加地址") { refresh() }.foregroundStyle(GXTheme.gold).disabled(loading).listRowBackground(GXTheme.surface)
                ForEach(snapshot.repositoryURLs, id: \.self) { url in
                    Text(url).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(2)
                        .contextMenu { Button("移除这个地址", role: .destructive) { snapshot.repositoryURLs.removeAll { $0 == url }; persist() } }
                        .listRowBackground(GXTheme.surface)
                }
                Button("移除全部地址（保留已安装源）") { snapshot.repositoryURLs = []; persist() }.font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
            if !snapshot.liveSources.isEmpty {
                DisclosureGroup("私有直播列表 · \(snapshot.liveSources.count)") {
                    ForEach(snapshot.liveSources) { live in Text(live.name).font(.caption).foregroundStyle(.white) }
                }.foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
        }
    }

    private var historySection: some View {
        let records = session.coordinator.progress
        return Section("本机隐私续播") {
            if records.isEmpty { Text("当前会话没有续播记录。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface) }
            ForEach(records.prefix(12)) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.item.name).font(.caption).foregroundStyle(.white).lineLimit(1)
                        Text(entry.isWatched ? "已播完，可重播" : "从 \(Int(entry.position)) 秒继续").font(.caption2).foregroundStyle(GXTheme.secondaryText)
                    }
                    Spacer()
                    Button("清除") { session.coordinator.remove(entry) }.font(.caption).foregroundStyle(GXTheme.secondaryText)
                }.listRowBackground(GXTheme.surface)
            }
            if !records.isEmpty { Button("清空本机续播记录") { session.coordinator.clear() }.font(.caption).foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface) }
        }
    }

    private var backupSection: some View {
        Section {
            Button { exportLibrary() } label: { Text("导出隐私库到文件").foregroundStyle(GXTheme.gold) }
                .disabled(loading).listRowBackground(GXTheme.surface)
            PhotosPicker(selection: $backupItem, matching: .images, preferredItemEncoding: .compatible) {
                Text("从「文件」导入隐私库…").font(.subheadline).foregroundStyle(GXTheme.gold)
            }.listRowBackground(GXTheme.surface)
            if let notice { Text(notice).font(.caption2).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface) }
        } header: {
            Text("隐私库备份")
        } footer: {
            Text("下载仅安装接口配置，不保存影片。当前会话的观看记录与普通历史分开保存。")
        }
    }

    // MARK: Library

    private func persist() {
        if store.save(snapshot) { state.replaceSnapshot(snapshot) }
        else { message = "隐私库写入失败；请检查设备存储空间后重试。" }
    }

    private func toggle(_ source: VodSource, enabled: Bool) {
        guard let index = snapshot.sources.firstIndex(where: { $0.id == source.id }) else { return }
        snapshot.sources[index].isEnabled = enabled
        persist()
        setEnabledState()
    }

    private func turnOn(_ offer: PrivateSourceOffer, enabled: Bool) {
        for index in snapshot.sources.indices where snapshot.installedOffers[snapshot.sources[index].id] == offer.id { snapshot.sources[index].isEnabled = enabled }
        persist(); setEnabledState()
    }

    private func setEnabledState() {
        let active = snapshot.sources.contains { $0.isEnabled && $0.isAdult }
        state.enable(active, app: app)
    }

    private func deleteSources(at offsets: IndexSet) {
        let removing = Set(offsets.map { snapshot.sources[$0].id })
        for id in removing { session.coordinator.remove(id) }
        snapshot.sources.remove(atOffsets: offsets)
        snapshot.installedOffers = snapshot.installedOffers.filter { !removing.contains($0.key) }
        persist()
        setEnabledState()
    }

    private func refreshInstalled() {
        guard !loading else { return }
        loading = true
        message = nil
        let raw = store.load()
        let selected = Set(raw.installedOffers.values)
        Task { @MainActor in
            defer { loading = false }
            guard !roots.isEmpty else { snapshot = raw; message = "还没有已保存的订阅地址，请先粘贴并导入。"; return }
            var updated = raw
            var total = PrivateImportResult()
            for root in roots {
                let imported = await PrivateRepositoryImporter().load(root: root, snapshot: updated)
                updated = imported.0; total.append(imported.1)
            }
            snapshot = updated; persist(); finish(summary: total)
        }
    }

    private func add() {
        let candidates = RepositoryInputParser.candidates(value)
        guard !candidates.isEmpty else { return }
        loading = true; message = "正在下载并展开目录…"; value = ""
        Task { @MainActor in
            defer { loading = false }
            var updated = store.load()
            var total = PrivateImportResult()
            for candidate in candidates {
                let imported = await PrivateRepositoryImporter().load(root: RepositoryInputParser.address(from: candidate), snapshot: updated)
                updated = imported.0; total.append(imported.1)
            }
            snapshot = updated; persist()
            finish(summary: total)
        }
    }

    private func refresh() {
        loading = true; message = nil
        let roots = snapshot.repositoryURLs
        Task { @MainActor in
            defer { loading = false }
            var updated = store.load()
            var total = PrivateImportResult()
            for root in roots {
                let imported = await PrivateRepositoryImporter().load(root: root, snapshot: updated)
                updated = imported.0; total.append(imported.1)
            }
            snapshot = updated; persist(); finish(summary: total)
        }
    }

    private func finish(summary result: PrivateImportResult) {
        var text = "新增 \(result.added) 个源"
        if result.duplicates > 0 { text += "，重复 \(result.duplicates)" }
        if result.skipped > 0 { text += "，跳过 \(result.skipped)" }
        if !result.failures.isEmpty { text += "，失败 \(result.failures.count)，保留原副本" }
        message = text
    }

    private func exportLibrary() {
        do {
            let archive = PrivateLibraryExport(
                sources: snapshot.sources, liveSources: snapshot.liveSources,
                installedCatalog: snapshot.installedOffers.reduce(into: [String: PrivateSourceOffer]()) { items, pair in
                    if let found = PrivateSourceCatalog.current.offers.first(where: { $0.id == pair.value }) { items[pair.key] = found }
                })
            let url = try app.privateLibraryFiles.writeBackup(archive)
            let payload = try Data(contentsOf: url)
            let encoded = "\u{FEFF}" + payload.base64EncodedString()
            let uuid = UUID().uuidString
            let documentID = "private-library-" + uuid
            let pageURL = url.deletingLastPathComponent().appendingPathComponent(documentID + ".html")
            let html = """
            <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">
            <title>观星隐私库备份</title>
            <body style="background:#090c13;color:#f7f9fc;font:17px system-ui;padding:24px">
            <h1>观星 · 隐私配置备份</h1><p>仅包含已保存的订阅源和私有直播列表。不包含视频、收藏或普通片库。</p>
            <p>这是本机文件保护保存的备份，不是加密包。导出后请在分享面板选择「存储到文件」，保留同名 HTML 和 TXT。</p>
            <p>回到本空间「管理 → 隐私库备份 → 从『文件』导入隐私库」，选择 HTML 再确认替换。</p></body>
            """
            guard let bytes = html.data(using: .utf8) else { throw PrivateViewError.unavailable }
            try PrivateFileProtection.write(bytes, to: pageURL)
            let txt = url.deletingLastPathComponent().appendingPathComponent(documentID + ".txt")
            try PrivateFileProtection.write(Data(encoded.utf8), to: txt)
            pendingTransfer = TransferFile(url: pageURL, payload: txt)
        } catch { notice = "导出失败：存储空间或文件保护不可用。" }
    }

    private func commitBackup(_ export: PrivateLibraryExport) {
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
        snapshot = restored; persist(); pendingBackup = nil
        notice = "配置已导入。请在本会话中启用需要的源。"
    }
}
