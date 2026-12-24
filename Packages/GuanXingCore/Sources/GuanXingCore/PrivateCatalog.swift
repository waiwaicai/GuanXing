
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
}

@MainActor
public final class PrivateCatalogStore {
    private let defaults: UserDefaults
    private let key = "privateCatalogSnapshot"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PrivateCatalogSnapshot {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(PrivateCatalogSnapshot.self, from: data) else {
            return PrivateCatalogSnapshot()
        }
        return snapshot
    }

    public func save(_ snapshot: PrivateCatalogSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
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

    public init() {}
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
