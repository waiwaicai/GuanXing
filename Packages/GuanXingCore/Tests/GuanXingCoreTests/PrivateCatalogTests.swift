import XCTest
@testable import GuanXingCore

final class PrivateRepositoryImporterTests: XCTestCase {
    func testRecursiveImportIsolatesAndDeduplicatesSources() async {
        let loader: (String) async throws -> ImportedConfig = { url in
            switch url {
            case "https://example.com/many.json":
                return ImportedConfig(
                    sources: [], liveSources: [],
                    repositoryURLs: ["https://example.com/one.json", url],
                    report: ImportReport(format: "test", sourceCount: 0, liveCount: 0)
                )
            case "https://example.com/one.json":
                return ImportedConfig(
                    sources: [VodSource(id: "site_1", name: "one", api: "https://vod.example.com/api.php/provide/vod/", origin: .imported)],
                    liveSources: [LiveSource(id: "live_1", name: "live", url: "https://example.com/live.m3u", origin: .imported)],
                    report: ImportReport(format: "test", sourceCount: 1, liveCount: 1)
                )
            default: throw URLError(.badURL)
            }
        }
        let importer = await PrivateRepositoryImporter(loader: loader)
        let first = await importer.load(root: "https://example.com/many.json", snapshot: PrivateCatalogSnapshot())
        let second = await importer.load(root: "https://example.com/many.json", snapshot: first.0)
        XCTAssertEqual(second.0.sources.count, 1)
        XCTAssertEqual(second.0.liveSources.count, 1)
        XCTAssertTrue(second.0.sources[0].isAdult)
        XCTAssertEqual(second.1.added, 0)
        XCTAssertEqual(second.1.expanded, 1)
    }

    func testUpdateDoesNotUnmarkPrivateSourceOrChangeEnabledState() async {
        var snapshot = PrivateCatalogSnapshot()
        snapshot.sources = [VodSource(id: "site_1", name: "old", api: "https://example.com/api", origin: .imported, isEnabled: false, isAdult: true)]
        let config = ImportedConfig(
            sources: [VodSource(id: "site_1", name: "new", api: "https://example.com/api", origin: .imported)],
            liveSources: [], report: ImportReport(format: "test", sourceCount: 1, liveCount: 0)
        )
        let importer = await PrivateRepositoryImporter { _ in config }
        let result = await importer.load(root: "https://example.com/root.json", snapshot: snapshot)
        XCTAssertEqual(result.0.sources[0].name, "new")
        XCTAssertFalse(result.0.sources[0].isEnabled)
        XCTAssertTrue(result.0.sources[0].isAdult)
    }

    func testDepthLimitAndFailureKeepPreviousData() async {
        var snapshot = PrivateCatalogSnapshot()
        snapshot.sources = [VodSource(id: "old", name: "old", api: "https://old.example.com/api", isAdult: true)]
        let loader: (String) async throws -> ImportedConfig = { url in
            if url.hasSuffix("root.json") {
                return ImportedConfig(sources: [], liveSources: [], repositoryURLs: ["https://example.com/child.json"], report: ImportReport(format: "test", sourceCount: 0, liveCount: 0))
            }
            throw URLError(.timedOut)
        }
        let result = await PrivateRepositoryImporter(maximumDepth: 0, loader: loader).load(root: "https://example.com/root.json", snapshot: snapshot)
        XCTAssertEqual(result.0.sources, snapshot.sources)
        XCTAssertEqual(result.1.failures, [])
        let failure = await PrivateRepositoryImporter(loader: loader).load(root: "https://example.com/missing.json", snapshot: snapshot)
        XCTAssertEqual(failure.0.sources, snapshot.sources)
        XCTAssertEqual(failure.1.failures, ["example.com"])
    }
}
