
import Foundation

public struct PrivateCatalogSnapshot: Codable {
    public var sources: [VodSource] = []
    public var liveSources: [LiveSource] = []
    public var repositoryURLs: [String] = []

    public init(sources: [VodSource] = [], liveSources: [LiveSource] = [], repositoryURLs: [String] = []) {
        self.sources = sources
        self.liveSources = liveSources
        self.repositoryURLs = repositoryURLs
    }

    private enum CodingKeys: String, CodingKey {
        case sources, liveSources, repositoryURLs
        case installedOffers, sourceOfferIDs, catalogVersion, failedOfferIDs
    }

    /// 内置目录安装的源 ID → 目录 offer ID。只跟随用户安装过的条目，不自动下载其他条目。
    public var installedOffers: [String: String] = [:]
    /// 更新时下载失败但目录已确认存在的 ID，保留上次可用版本。
    public var failedOfferIDs: [String] = []
    public var catalogVersion: String?

    public func installedSources(_ offerID: String) -> [VodSource] {
        sources.filter { installedOffers[$0.id] == offerID }
    }

    public func installedSources() -> [String] {
        Array(Set(installedOffers.values))
    }

    public mutating func markFailed(_ ids: [String]) {
        failedOfferIDs = ids.sorted()
        catalogVersion = PrivateSourceCatalog.current.version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sources = try c.decodeIfPresent([VodSource].self, forKey: .sources) ?? []
        liveSources = try c.decodeIfPresent([LiveSource].self, forKey: .liveSources) ?? []
        repositoryURLs = try c.decodeIfPresent([String].self, forKey: .repositoryURLs) ?? []
        installedOffers = try c.decodeIfPresent([String: String].self, forKey: .installedOffers) ?? [:]
        failedOfferIDs = try c.decodeIfPresent([String].self, forKey: .failedOfferIDs) ?? []
        catalogVersion = try c.decodeIfPresent(String.self, forKey: .catalogVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sources, forKey: .sources)
        try c.encode(liveSources, forKey: .liveSources)
        try c.encode(repositoryURLs, forKey: .repositoryURLs)
        try c.encode(installedOffers, forKey: .installedOffers)
        try c.encode(failedOfferIDs, forKey: .failedOfferIDs)
        try c.encodeIfPresent(catalogVersion, forKey: .catalogVersion)
    }
}

@MainActor
public final class PrivateCatalogStore {
    private let defaults: UserDefaults
    private let files: PrivateLibraryFiles?
    private let key = "privateCatalogSnapshot"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.files = nil
    }

    public init(files: PrivateLibraryFiles, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.files = files
    }

    public func load() -> PrivateCatalogSnapshot {
        if let files, let data = try? Data(contentsOf: files.catalogURL),
           let snapshot = try? JSONDecoder().decode(PrivateCatalogSnapshot.self, from: data) {
            return snapshot
        }
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(PrivateCatalogSnapshot.self, from: data) else {
            return PrivateCatalogSnapshot()
        }
        return snapshot
    }

    @discardableResult
    public func save(_ snapshot: PrivateCatalogSnapshot) -> Bool {
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        if let files {
            guard (try? files.save(snapshot)) != nil else { return false }
        }
        defaults.set(data, forKey: key)
        return true
    }

    public func remove(_ url: String) {
        var snapshot = load()
        snapshot.repositoryURLs.removeAll { $0 == url }
        save(snapshot)
    }
}

public struct PrivateImportResult {
    public var added = 0
    public var expanded = 0
    public var duplicates = 0
    public var skipped = 0
    public var failures: [String] = []
    /// 已安装的目录条目中，本次没有成功下载的数量。失败条目不移除本地副本。
    public var failedOffers = 0

    public init() {}
}

extension PrivateImportResult {
    public mutating func append(_ other: PrivateImportResult) {
        added += other.added
        expanded += other.expanded
        duplicates += other.duplicates
        skipped += other.skipped
        failures.append(contentsOf: other.failures)
        failedOffers += other.failedOffers
    }
}

@MainActor
public struct PrivateRepositoryImporter {
    let maximumDepth: Int
    let maximumConfigurations: Int
    let loader: (String) async throws -> ImportedConfig

    public init() {
        self.maximumDepth = 3
        self.maximumConfigurations = 80
        self.loader = { try await ConfigLoader.load(urlString: $0, timeout: 15) }
    }

    init(
        maximumDepth: Int = 3,
        maximumConfigurations: Int = 80,
        loader: @escaping (String) async throws -> ImportedConfig = {
            try await ConfigLoader.load(urlString: $0, timeout: 15)
        }
    ) {
        self.maximumDepth = maximumDepth
        self.maximumConfigurations = maximumConfigurations
        self.loader = loader
    }

    public func load(root: String, snapshot: PrivateCatalogSnapshot) async -> (PrivateCatalogSnapshot, PrivateImportResult) {
        var snapshot = snapshot
        var result = PrivateImportResult()
        guard let rootURL = URLNormalizer.normalized(root, trimTrailingSlash: false) else {
            result.failures = [root]
            return (snapshot, result)
        }
        if !snapshot.repositoryURLs.contains(rootURL) {
            snapshot.repositoryURLs.append(rootURL)
        }
        var pending = [(url: rootURL, depth: 0)]
        var visited = Set<String>()
        while !pending.isEmpty, visited.count < maximumConfigurations {
            let next = pending.removeFirst()
            guard let url = URLNormalizer.normalized(next.url, trimTrailingSlash: false),
                  !visited.contains(url) else { continue }
            visited.insert(url)
            do {
                let config = try await loader(url)
                try Task.checkCancellation()
                if next.depth > 0 { result.expanded += 1 }
                result.skipped += config.report.skipped
                merge(config, into: &snapshot, result: &result)
                if next.depth < maximumDepth {
                    for repository in config.repositoryURLs where !visited.contains(repository) {
                        pending.append((repository, next.depth + 1))
                    }
                }
            } catch {
                result.failures.append(URLNormalizer.host(of: url))
            }
        }
        return (snapshot, result)
    }

    /// 只下载指定目录项；失败（HTTP、解析、空源、已撤销）不会移除旧版本或改变启用状态。
    public func install(
        _ offers: [PrivateSourceOffer], in snapshot: PrivateCatalogSnapshot
    ) async -> (PrivateCatalogSnapshot, PrivateImportResult) {
        let catalogIDs = Set(PrivateSourceCatalog.current.offers.map(\.id))
        var current = snapshot
        var total = PrivateImportResult()
        var failed: [String] = []
        for offer in offers where catalogIDs.contains(offer.id) {
            if Task.isCancelled { break }
            let live = current.sources.filter {
                current.installedOffers[$0.id] == offer.id
            }
            let existingEnabled = live.contains { $0.isEnabled }
            let endpoint = URLNormalizer.normalized(offer.api) ?? offer.api
            // 每次刷新仅使用指定的成人接口；不接纳它返回的其它源、普通源、脚本或直播。
            guard let downloaded = try? await loader(endpoint),
                  let original = downloaded.sources.first(where: {
                      SourceDeduplicator.isDuplicate($0.api, endpoint)
                  }) else {
                if !Task.isCancelled { failed.append(offer.id) }
                continue
            }
            if Task.isCancelled { break }
            let preferred = existingInstall(offer.id, live: live, snapshot: current)
                ?? "private_offer_\(offer.id)"
            let id = current.sources.contains(where: { $0.id == preferred && $0.origin != .imported }) ? preferred + "_imported" : preferred
            // 首次目录安装不因配置默认值自动启用；更新只继承已安装源的用户选择。
            let enabled = !live.isEmpty && existingEnabled
            // 新建独立的更新值，避免原地改写 loader 结果时共享引用造成状态串写。
            let source = VodSource(
                id: id, name: original.name, api: endpoint, detailURL: original.detailURL,
                origin: .imported, isEnabled: enabled, isAdult: true, isSearchable: original.isSearchable,
                headers: original.headers, spider: nil, createdAt: original.createdAt
            )
            if current.sources.contains(where: { $0.id == source.id }) {
                guard let index = current.sources.firstIndex(where: { $0.id == source.id }) else { continue }
                current.sources[index] = source
            } else {
                current.sources.append(source)
                total.added += 1
            }
            current.installedOffers[source.id] = offer.id
        }
        total.failedOffers = failed.count
        current.markFailed(failed)
        return (current, total)
    }

    func existingInstall(
        _ offerID: String, live: [VodSource], snapshot: PrivateCatalogSnapshot
    ) -> String? {
        let ids = Set(live.map(\.id))
        return snapshot.installedOffers.first(where: { ids.contains($0.key) && $0.value == offerID })?.key
            ?? (ids.isEmpty ? nil : "private_offer_\(offerID)")
    }

    private func merge(
        _ config: ImportedConfig,
        into snapshot: inout PrivateCatalogSnapshot,
        result: inout PrivateImportResult
    ) {
        let updates = Dictionary(
            config.sources.map { (SourceDeduplicator.fingerprint(for: $0.api), $0) },
            uniquingKeysWith: { _, last in last }
        )
        for index in snapshot.sources.indices {
            guard let updated = updates[SourceDeduplicator.fingerprint(for: snapshot.sources[index].api)] else { continue }
            snapshot.sources[index].name = updated.name
            snapshot.sources[index].api = updated.api
            snapshot.sources[index].detailURL = updated.detailURL
            snapshot.sources[index].isAdult = true
            snapshot.sources[index].isSearchable = updated.isSearchable
            snapshot.sources[index].headers = updated.headers
            snapshot.sources[index].spider = updated.spider
        }
        var incoming = config.sources.map { source -> VodSource in
            var source = source
            source.isAdult = true
            return source
        }
        incoming.removeAll { source in
            snapshot.sources.contains {
                SourceDeduplicator.isDuplicate(source.api, $0.api)
            }
        }
        snapshot.sources.append(contentsOf: incoming)
        result.added += incoming.count
        result.duplicates += config.sources.count - incoming.count

        let liveUpdates = Dictionary(config.liveSources.map { ($0.url, $0) }, uniquingKeysWith: { _, last in last })
        for index in snapshot.liveSources.indices {
            guard let updated = liveUpdates[snapshot.liveSources[index].url] else { continue }
            snapshot.liveSources[index].name = updated.name
            snapshot.liveSources[index].epg = updated.epg
        }
        var liveURLs = Set(snapshot.liveSources.map { $0.url })
        for source in config.liveSources where liveURLs.insert(source.url).inserted {
            snapshot.liveSources.append(source)
            result.added += 1
        }
    }
}
