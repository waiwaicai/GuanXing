import Foundation
import Observation
import GuanXingCore

@MainActor
@Observable
final class AppModel {
    var sources: [VodSource]
    var liveSources: [LiveSource]
    var parsers: [ParseEndpoint]
    var favorites: [FavoriteItem]
    var history: [HistoryEntry]
    var favoriteChannels: [FavoriteChannel]
    var settings: AppSettings
    var health: [String: SourceHealth]
    var repositoryURLs: [String]

    var isReady = false
    var isIsolated = false
    var privateSessionToken: UUID?
    var pendingPrivateOpen = false
    var importMessage: ImportAlert?
    var isRefreshingHealth = false
    var isRefreshingSubscriptions = false

    private let store: PersistenceStore
    var privateLibraryFiles: PrivateLibraryFiles { store.privateFiles }

    init(store: PersistenceStore = PersistenceStore()) {
        self.store = store
        let snapshot = store.load()
        self.sources = snapshot.sources
        self.liveSources = snapshot.liveSources
        self.parsers = snapshot.parsers
        self.favorites = snapshot.favorites
        self.history = snapshot.history
        self.favoriteChannels = snapshot.favoriteChannels
        self.settings = snapshot.settings
        self.health = snapshot.health
        self.repositoryURLs = snapshot.repositoryURLs
        self.isReady = true
    }

    var enabledSources: [VodSource] {
        sources.filter { $0.isEnabled && !$0.isAdult }
    }

    var enabledLiveSources: [LiveSource] {
        liveSources.filter(\.isEnabled)
    }

    func save() {
        guard !isIsolated else { return }
        store.save(PersistenceStore.Snapshot(
            sources: sources,
            liveSources: liveSources,
            parsers: parsers,
            favorites: favorites,
            history: history,
            favoriteChannels: favoriteChannels,
            settings: settings,
            health: health,
            repositoryURLs: repositoryURLs
        ))
    }

    func toggleSource(_ source: VodSource) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index].isEnabled.toggle()
        save()
    }

    func toggleLiveSource(_ source: LiveSource) {
        guard let index = liveSources.firstIndex(where: { $0.id == source.id }) else { return }
        liveSources[index].isEnabled.toggle()
        save()
    }

    func addSource(name: String, api: String, detail: String? = nil) throws {
        guard let normalized = URLNormalizer.normalized(api) else {
            throw ImportError.invalidURL
        }
        if sources.contains(where: { $0.api == normalized }) {
            throw ImportError.duplicate
        }
        sources.append(VodSource(
            id: StableID.make("manual", normalized),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? URLNormalizer.host(of: normalized) : name,
            api: normalized,
            detailURL: URLNormalizer.normalized(detail),
            origin: .manual
        ))
        save()
    }

    func addLiveSource(name: String, url: String, epg: String? = nil) throws {
        guard let normalized = URLNormalizer.normalized(url, trimTrailingSlash: false) else {
            throw ImportError.invalidURL
        }
        if liveSources.contains(where: { $0.url == normalized }) {
            throw ImportError.duplicate
        }
        liveSources.append(LiveSource(
            id: StableID.make("live", normalized),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? URLNormalizer.host(of: normalized) : name,
            url: normalized,
            epg: URLNormalizer.normalized(epg, trimTrailingSlash: false),
            origin: .manual
        ))
        save()
    }

    func importLocalPlaylist(text: String, name: String) throws {
        guard let format = LivePlaylist.detect(text) else {
            throw GuanXingError.decode("文件不是 M3U / TXT / JSON 直播列表")
        }
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = root.appendingPathComponent("GuanXing/Playlists", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileStem = StableID.make("playlist", text)
        let fileURL = folder.appendingPathComponent(fileStem + "." + format.fileExtension)
        if liveSources.contains(where: { $0.url == fileURL.absoluteString }) {
            throw ImportError.duplicate
        }
        let sourceID = StableID.make("live", fileURL.absoluteString)
        let sourceTitle = displayName.isEmpty ? "本地列表" : displayName
        let result = LivePlaylist.parse(
            text,
            sourceID: sourceID,
            sourceName: sourceTitle
        )
        guard let channels = result?.channels, !channels.isEmpty else {
            throw ImportError.noUsableSource
        }
        try text.write(to: fileURL, atomically: true, encoding: .utf8)

        let source = LiveSource(
            id: sourceID,
            name: sourceTitle,
            url: fileURL.absoluteString,
            origin: .manual
        )
        liveSources.append(source)
        save()
        var detail = [format.title]
        if let alternates = result?.alternateURLCount, alternates > 0 {
            detail.append("忽略 \(alternates) 个备用地址")
        }
        if let skipped = result?.skippedLineCount, skipped > 0 {
            detail.append("跳过 \(skipped) 行")
        }
        importMessage = ImportAlert(
            title: "已导入",
            message: "本地直播列表已加入源管理，共 \(channels.count) 个频道。",
            detail: detail.joined(separator: " · ")
        )
    }

    func deleteSource(_ source: VodSource) {
        sources.removeAll { $0.id == source.id }
        health[source.id] = nil
        if BuiltinSources.vod.contains(where: { $0.id == source.id }),
           !settings.removedBuiltinSourceIDs.contains(source.id) {
            settings.removedBuiltinSourceIDs.append(source.id)
        }
        save()
    }

    /// 修改已有源的名字与接口地址。内置源也能改成其他可用接口，
    /// 改完后仍显示为内置来源，但不会被“更新内置源”覆盖。
    func updateSource(
        id: String,
        name: String,
        api: String,
        detail: String? = nil
    ) throws {
        guard let index = sources.firstIndex(where: { $0.id == id }) else {
            throw ImportError.noUsableSource
        }
        guard let normalized = URLNormalizer.normalized(api) else {
            throw ImportError.invalidURL
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        sources[index].name = trimmedName.isEmpty ? URLNormalizer.host(of: normalized) : trimmedName
        sources[index].api = normalized
        sources[index].detailURL = URLNormalizer.normalized(detail)
        // 手动改成别的地址后，原来的私有协议绑定就不再适用
        sources[index].spider = nil
        save()
    }

    /// 把内置源恢复成目录里的官方名字与地址。
    @discardableResult
    func restoreBuiltinSource(id: String) -> Bool {
        guard let canonical = BuiltinSources.canonical(id: id) else { return false }
        guard let index = sources.firstIndex(where: { $0.id == id }) else {
            sources.append(canonical)
            save()
            return true
        }
        sources[index].name = canonical.name
        sources[index].api = canonical.api
        sources[index].detailURL = canonical.detailURL
        sources[index].isAdult = canonical.isAdult
        sources[index].spider = canonical.spider
        save()
        return true
    }

    /// 内置源是否被改过名字或地址。
    func isBuiltinSourceModified(_ source: VodSource) -> Bool {
        guard let canonical = BuiltinSources.canonical(id: source.id) else { return false }
        return source.api.lowercased() != canonical.api.lowercased() || source.name != canonical.name
    }

    func deleteLiveSource(_ source: LiveSource) {
        liveSources.removeAll { $0.id == source.id }
        if source.url.hasPrefix("file://"), let url = URL(string: source.url) {
            try? FileManager.default.removeItem(at: url)
        }
        // 内置直播源删除后同样记一笔，避免「更新内置源」又把它加回来。
        if BuiltinSources.live.contains(where: { $0.id == source.id }),
           !settings.removedBuiltinSourceIDs.contains(source.id) {
            settings.removedBuiltinSourceIDs.append(source.id)
        }
        save()
    }

    func moveSources(from offsets: IndexSet, to destination: Int) {
        sources.move(fromOffsets: offsets, toOffset: destination)
        save()
    }

    /// 内置源目录是否有比当前更新的一版。
    var hasBuiltinCatalogUpdate: Bool {
        settings.builtinCatalogVersion != BuiltinSources.catalogVersion
    }

    var builtinSourceCount: Int {
        sources.filter { $0.origin == .builtin }.count
    }

    /// 把内置源恢复成目录里的最新一版。
    /// - Parameter includeDeleted: 为 true 时连之前手动删掉的内置源一起恢复。
    /// - Returns: 新增与被移出的条数，用于提示。
    @discardableResult
    func restoreBuiltinSources(includeDeleted: Bool = false) -> (added: Int, removed: Int) {
        if includeDeleted {
            settings.removedBuiltinSourceIDs.removeAll()
        }
        let allowed = Set(settings.removedBuiltinSourceIDs)

        var added = 0
        for source in BuiltinSources.vod where !allowed.contains(source.id) {
            guard !BuiltinSources.isDuplicate(source, in: sources) else { continue }
            sources.append(source)
            added += 1
        }

        // 目录里已经被剔除的内置源（仍标记为 builtin）一并移出，避免留下失效条目。
        let catalogIDs = Set(BuiltinSources.vod.map(\.id))
        let catalogAPIs = Set(BuiltinSources.vod.map { $0.api.lowercased() })
        let stale = sources.filter { source in
            guard source.origin == .builtin else { return false }
            return !catalogIDs.contains(source.id) && !catalogAPIs.contains(source.api.lowercased())
        }
        for source in stale {
            sources.removeAll { $0.id == source.id }
            health[source.id] = nil
        }

        var liveExisting = Set(liveSources.map(\.url))
        for source in BuiltinSources.live where !allowed.contains(source.id) {
            guard !liveExisting.contains(source.url) else { continue }
            liveSources.append(source)
            liveExisting.insert(source.url)
        }
        // 目录里下线的内置直播源一并移出，避免留下一打开就报错的条目。
        let liveCatalogIDs = Set(BuiltinSources.live.map(\.id))
        liveSources.removeAll { source in
            source.origin == .builtin
                && !liveCatalogIDs.contains(source.id)
                && !source.url.hasPrefix("file://")
        }

        settings.builtinCatalogVersion = BuiltinSources.catalogVersion
        save()
        return (added, stale.count)
    }

    func resetAllData() {
        sources = BuiltinSources.vod
        liveSources = BuiltinSources.live
        parsers = []
        favorites = []
        history = []
        favoriteChannels = []
        health = [:]
        repositoryURLs = []
        settings = AppSettings()
        save()
    }

    /// 恢复出厂：清空所有数据，内置源回到目录最新版。
    func factoryReset() {
        resetAllData()
        settings.removedBuiltinSourceIDs = []
        settings.builtinCatalogVersion = BuiltinSources.catalogVersion
        save()
    }

    func source(for id: String) -> VodSource? {
        guard !isIsolated else { return nil }
        return sources.first { $0.id == id }
    }

    func merge(_ config: ImportedConfig) {
        let result = applyMerge(config)
        save()
        var detail = config.report.summary
        if result.duplicates > 0 {
            detail += "\n已跳过 \(result.duplicates) 个重复源"
            if !result.duplicateNames.isEmpty {
                detail += "：" + result.duplicateNames.prefix(6).joined(separator: "、")
                if result.duplicateNames.count > 6 { detail += " 等" }
            }
        }
        importMessage = ImportAlert(
            title: "导入完成",
            message: "\(config.report.format)：新增 \(result.addedSources) 个点播源、\(result.addedLives) 个直播源"
                + (config.report.skipped > 0 ? "，跳过 \(config.report.skipped) 条" : ""),
            detail: detail
        )
    }

    /// 真正做合并的部分：按指纹去重，不落盘。
    @discardableResult
    func applyMerge(_ config: ImportedConfig, recordRepositories: Bool = true) -> (addedSources: Int, addedLives: Int, duplicates: Int, duplicateNames: [String]) {
        let importedSources = Dictionary(
            config.sources.map { (SourceDeduplicator.fingerprint(for: $0.api), $0) },
            uniquingKeysWith: { _, last in last }
        )
        for index in sources.indices where sources[index].origin == .imported {
            guard let updated = importedSources[SourceDeduplicator.fingerprint(for: sources[index].api)] else { continue }
            sources[index].name = updated.name
            sources[index].api = updated.api
            sources[index].detailURL = updated.detailURL
            sources[index].isAdult = updated.isAdult
            sources[index].isSearchable = updated.isSearchable
            sources[index].headers = updated.headers
            sources[index].spider = updated.spider
        }
        let merged = SourceDeduplicator.merge(incoming: config.sources, existing: sources)
        sources.append(contentsOf: merged.added)

        let importedLives = Dictionary(config.liveSources.map { ($0.url, $0) }, uniquingKeysWith: { _, last in last })
        for index in liveSources.indices where liveSources[index].origin == .imported {
            guard let updated = importedLives[liveSources[index].url] else { continue }
            liveSources[index].name = updated.name
            liveSources[index].url = updated.url
            liveSources[index].epg = updated.epg
        }
        var liveURLs = Set(liveSources.map(\.url))
        var addedLives = 0
        for source in config.liveSources where liveURLs.insert(source.url).inserted {
            liveSources.append(source)
            addedLives += 1
        }

        var parserURLs = Set(parsers.map(\.url))
        for parser in config.parsers where parserURLs.insert(parser.url).inserted {
            parsers.append(parser)
        }
        if recordRepositories {
            for url in config.repositoryURLs where !repositoryURLs.contains(url) {
                repositoryURLs.append(url)
            }
        }
        return (merged.added.count, addedLives, merged.duplicates, merged.duplicateNames)
    }

    func importConfig(text: String, name: String? = nil) throws {
        let config = try ImportedConfigParser.parse(text: text, fallbackName: name)
        guard !config.sources.isEmpty || !config.liveSources.isEmpty else {
            throw ImportError.noUsableSource
        }
        merge(config)
    }

    func importRemote(urlString: String) async {
        let result = await importRepositoryTree(urlString)
        importMessage = ImportAlert(
            title: result.added > 0 ? "导入完成" : (result.hasUsableConfig ? "没有新增源" : "导入失败"),
            message: summaryText(for: result),
            detail: result.hasUsableConfig ? "订阅地址已保存，可在源管理中刷新全部订阅。失败项不会影响已有源。" : "请检查网络与地址；支持 TVBox / LibreTV、单仓、多仓和聚玩盒子网页清单。"
        )
    }

    /// 批量导入：一次吃下多个单仓 / 多仓地址。
    ///
    /// - 单仓、多仓和网页清单会自动展开，最多递归三层。
    /// - 全部结果按指纹去重，重复的不会进列表。
    /// - 单个地址失败不影响其它地址，最后汇总报告。
    func importBatch(_ rawText: String) async {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            do {
                let config = try ImportedConfigParser.parse(text: trimmed, fallbackName: "多仓配置")
                if !config.repositoryURLs.isEmpty {
                    var total = ImportSummary()
                    if !config.sources.isEmpty || !config.liveSources.isEmpty {
                        let merged = applyMerge(config, recordRepositories: false)
                        total.added = merged.addedSources + merged.addedLives
                        total.duplicates = merged.duplicates
                        total.hasUsableConfig = true
                    }
                    for url in config.repositoryURLs {
                        total.append(await importRepositoryTree(url))
                    }
                    save()
                    importMessage = ImportAlert(title: total.added > 0 ? "多仓导入完成" : "没有新增源", message: summaryText(for: total))
                } else {
                    try importConfig(text: trimmed, name: "多仓配置")
                }
            } catch {
                importMessage = ImportAlert(
                    title: "解析失败",
                    message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                )
            }
            return
        }
        let candidates = RepositoryInputParser.candidates(trimmed)

        guard !candidates.isEmpty else {
            importMessage = ImportAlert(title: "没有可导入的地址", message: "每行填一个配置地址，或直接粘贴整份 multi-repo JSON。")
            return
        }

        var total = ImportSummary()
        for url in candidates {
            total.append(await importRepositoryTree(url))
        }
        importMessage = ImportAlert(
            title: total.added > 0 ? "批量导入完成" : (total.hasUsableConfig ? "没有新增源" : "导入失败"),
            message: summaryText(for: total)
        )
    }

    private struct ImportSummary {
        var added = 0
        var duplicates = 0
        var skipped = 0
        var skippedRepositories = 0
        var expanded = 0
        var hasUsableConfig = false
        var failed: [String] = []
        var duplicateNames: [String] = []

        mutating func append(_ other: ImportSummary) {
            added += other.added
            duplicates += other.duplicates
            skipped += other.skipped
            skippedRepositories += other.skippedRepositories
            expanded += other.expanded
            hasUsableConfig = hasUsableConfig || other.hasUsableConfig
            failed.append(contentsOf: other.failed)
            duplicateNames.append(contentsOf: other.duplicateNames)
        }
    }

    private func summaryText(for result: ImportSummary) -> String {
        var lines = ["新增 \(result.added) 个源"]
        if result.expanded > 0 { lines.append("展开 \(result.expanded) 个子配置") }
        if result.duplicates > 0 { lines.append("跳过重复 \(result.duplicates) 个") }
        if result.skippedRepositories > 0 { lines.append("跳过站点标记异常的地址 \(result.skippedRepositories) 个") }
        if result.skipped > 0 { lines.append("跳过 \(result.skipped) 条不支持的配置") }
        if !result.failed.isEmpty {
            lines.append("无法访问：" + result.failed.prefix(8).joined(separator: "、") + (result.failed.count > 8 ? " 等 \(result.failed.count) 个" : ""))
        }
        return lines.joined(separator: "\n")
    }

    private func importRepositoryTree(_ root: String) async -> ImportSummary {
        var result = ImportSummary()
        let address = RepositoryInputParser.address(from: root)
        guard let rootURL = URLNormalizer.normalized(address, trimTrailingSlash: false) else {
            result.failed = [root]
            return result
        }
        if !repositoryURLs.contains(rootURL) { repositoryURLs.append(rootURL) }
        var pending: [(url: String, depth: Int)] = [(rootURL, 0)]
        var visited = Set<String>()
        // 站点标记为异常的仓库地址：即使随后被别的目录页再次列出，也不再展开。
        var blocked = Set<String>()
        func normalized(_ value: String) -> String? {
            URLNormalizer.normalized(value, trimTrailingSlash: false)
        }

        while !pending.isEmpty, visited.count < 80 {
            let next = pending.removeFirst()
            guard let url = URLNormalizer.normalized(next.url, trimTrailingSlash: false),
                  !visited.contains(url) else { continue }
            visited.insert(url)
            do {
                let config = try await ConfigLoader.load(urlString: url, timeout: 15)
                if next.depth > 0 { result.expanded += 1 }
                if !config.sources.isEmpty || !config.liveSources.isEmpty {
                    result.hasUsableConfig = true
                    let merged = applyMerge(config, recordRepositories: false)
                    result.added += merged.addedSources + merged.addedLives
                    result.duplicates += merged.duplicates
                    result.duplicateNames.append(contentsOf: merged.duplicateNames)
                }
                result.skipped += config.report.skipped
                result.skippedRepositories += config.skippedRepositoryCount
                for skipped in config.skippedRepositoryURLs {
                    if let normalizedSkipped = normalized(skipped) {
                        blocked.insert(normalizedSkipped)
                    }
                }
                for repository in config.repositoryURLs {
                    if next.depth < 3, let normalizedRepository = normalized(repository),
                       !visited.contains(normalizedRepository), !blocked.contains(normalizedRepository) {
                        pending.append((normalizedRepository, next.depth + 1))
                    }
                }
            } catch {
                result.failed.append(URLNormalizer.host(of: url))
            }
        }
        save()
        return result
    }

    func refreshSubscriptions(showResult: Bool = true) async {
        guard !isRefreshingSubscriptions else { return }
        let subscriptions = repositoryURLs
        guard !subscriptions.isEmpty else {
            importMessage = ImportAlert(title: "还没有订阅", message: "请先到导入中心添加单仓、多仓或网页清单。")
            return
        }
        settings.lastSubscriptionRefresh = Date()
        save()
        isRefreshingSubscriptions = true
        defer { isRefreshingSubscriptions = false }
        var total = ImportSummary()
        for url in subscriptions {
            total.append(await importRepositoryTree(url))
        }
        if showResult {
            let detail = "刷新会追加并同步已有源，不会因某个订阅失效而删除已有源。"
                + (total.skippedRepositories > 0 ? "被目录页标记异常（或带异常标记）的地址本次未展开。" : "")
            importMessage = ImportAlert(
                title: total.failed.isEmpty ? "订阅已刷新" : "订阅刷新完成（部分失败）",
                message: summaryText(for: total),
                detail: detail
            )
        }
    }

    func refreshSubscriptionsAutomaticallyIfNeeded() async {
        guard settings.autoRefreshSubscriptions, !repositoryURLs.isEmpty else { return }
        let now = Date()
        if let lastRefresh = settings.lastSubscriptionRefresh,
           lastRefresh <= now, now.timeIntervalSince(lastRefresh) < 1800 { return }
        await refreshSubscriptions(showResult: false)
    }

    func removeRepository(_ url: String) {
        repositoryURLs.removeAll { $0 == url }
        save()
    }

    func checkAllHealth() async {
        guard !isRefreshingHealth else { return }
        isRefreshingHealth = true
        defer { isRefreshingHealth = false }
        let snapshot = enabledSources
        for source in snapshot {
            health[source.id] = SourceHealth(state: .checking)
        }
        await withTaskGroup(of: (String, SourceHealth).self) { group in
            for source in snapshot {
                group.addTask {
                    (source.id, await SourceClient(source: source, timeout: 10).healthCheck())
                }
            }
            for await (id, result) in group {
                health[id] = result
            }
        }
        save()
    }

    func isFavorite(_ item: VodItem) -> Bool {
        favorites.contains { $0.item.id == item.id }
    }

    func toggleFavorite(_ item: VodItem) {
        if let index = favorites.firstIndex(where: { $0.item.id == item.id }) {
            favorites.remove(at: index)
        } else {
            favorites.insert(FavoriteItem(item: item), at: 0)
        }
        save()
    }

    func isFavoriteChannel(_ channel: LiveChannel) -> Bool {
        favoriteChannels.contains { $0.channel.id == channel.id }
    }

    func toggleFavoriteChannel(_ channel: LiveChannel) {
        if let index = favoriteChannels.firstIndex(where: { $0.channel.id == channel.id }) {
            favoriteChannels.remove(at: index)
        } else {
            favoriteChannels.insert(FavoriteChannel(channel: channel), at: 0)
        }
        save()
    }

    func recordProgress(
        item: VodItem,
        line: PlayLine,
        episodeIndex: Int,
        position: Double,
        duration: Double
    ) {
        if isIsolated || item.sourceID.hasPrefix("private_offer_") {
            history.removeAll { $0.item.id == item.id }
            return
        }
        guard settings.rememberProgress,
              duration.isFinite, duration > 0 else { return }
        let episode = line.episodes.indices.contains(episodeIndex) ? line.episodes[episodeIndex] : nil
        let entry = HistoryEntry(
            item: item,
            lineName: line.name,
            episodeIndex: episodeIndex,
            episodeName: episode?.name ?? "第 \(episodeIndex + 1) 集",
            position: position,
            duration: duration,
            updatedAt: Date()
        )
        history.removeAll { $0.item.id == item.id }
        history.insert(entry, at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        save()
    }

    func clearHistory() {
        history.removeAll()
        save()
    }

    /// 记一条搜索关键词。同词提到最前，最多保留 20 条。
    func recordSearch(_ keyword: String) {
        let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        var list = settings.searchHistory
        list.removeAll { $0.caseInsensitiveCompare(value) == .orderedSame }
        list.insert(value, at: 0)
        if list.count > 20 { list = Array(list.prefix(20)) }
        guard list != settings.searchHistory else { return }
        settings.searchHistory = list
        save()
    }

    func removeSearch(_ keyword: String) {
        settings.searchHistory.removeAll { $0 == keyword }
        save()
    }

    func clearSearchHistory() {
        guard !settings.searchHistory.isEmpty else { return }
        settings.searchHistory.removeAll()
        save()
    }

    func history(for item: VodItem) -> HistoryEntry? {
        history.first { $0.item.id == item.id }
    }

    func setImportAlert(title: String, message: String, detail: String? = nil) {
        importMessage = ImportAlert(title: title, message: message, detail: detail)
    }
}

struct ImportAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var detail: String?
}

enum ImportError: LocalizedError {
    case invalidURL
    case duplicate
    case noUsableSource

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "地址必须以 http:// 或 https:// 开头"
        case .duplicate: return "这个源已经存在"
        case .noUsableSource: return "配置中没有可用的点播或直播源"
        }
    }
}
