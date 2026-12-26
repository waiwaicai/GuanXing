import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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

final class PrivateSourceDownloadTests: XCTestCase {
    private let offer = PrivateSourceCatalog.current.offers[0]

    func testCatalogIsExplicitOptInAndSeparateFromPublicSources() throws {
        let catalog = PrivateSourceCatalog.current
        XCTAssertEqual(Set(catalog.offers.map(\.id)).count, catalog.offers.count)
        XCTAssertTrue(catalog.offers.allSatisfy { URLNormalizer.normalized($0.api) != nil })
        XCTAssertTrue(catalog.offers.allSatisfy { $0.source().isAdult })
        XCTAssertTrue(BuiltinSources.vod.allSatisfy { !$0.isAdult })
        for offer in catalog.offers {
            let built = BuiltinSources.vod.first { SourceDeduplicator.isDuplicate($0.api, offer.api) }
            XCTAssertNil(built, "已存在普通源：\(offer.id) / \(built?.name ?? "")")
        }
        let legacy = try JSONDecoder().decode(PrivateCatalogSnapshot.self, from: Data(#"{"sources":[],"liveSources":[],"repositoryURLs":[]}"#.utf8))
        XCTAssertTrue(legacy.installedOffers.isEmpty)
        XCTAssertTrue(legacy.installedSources(offer.id).isEmpty)
    }

    func testDownloadInstallsOnlySelectedAdultAndDisabledByDefault() async {
        let normalized = URLNormalizer.normalized(offer.api + "/")!
        let config = ImportedConfig(sources: [VodSource(id: "a", name: "成人", api: normalized, origin: .imported, isEnabled: true)], liveSources: [], report: ImportReport(format: "test", sourceCount: 1, liveCount: 0))
        var seen: [String] = []
        let selectedAPI = offer.api
        let importer = await PrivateRepositoryImporter { url in
            seen.append(url)
            if url == selectedAPI { return config }
            throw URLError(.notConnectedToInternet)
        }
        let result = await importer.install([offer], in: PrivateCatalogSnapshot())
        XCTAssertEqual(seen, [offer.api])
        XCTAssertEqual(result.0.sources.count, 1)
        XCTAssertTrue(result.0.sources[0].isAdult)
        XCTAssertFalse(result.0.sources[0].isEnabled)
        XCTAssertEqual(result.0.installedOffers[result.0.sources[0].id], offer.id)
        XCTAssertEqual(result.1.added, 1)
        XCTAssertEqual(result.1.failedOffers, 0)
        XCTAssertEqual(result.0.sources.count, 1)
        XCTAssertTrue(result.0.sources[0].isAdult)
        XCTAssertFalse(result.0.sources[0].isEnabled)
        XCTAssertEqual(result.0.installedOffers[result.0.sources[0].id], offer.id)
        XCTAssertEqual(result.1.added, 1)
        XCTAssertEqual(result.1.failedOffers, 0)
    }

    func testFailedUpdateKeepsOriginalAndEnabledState() async {
        let oldSource = VodSource(id: "private_offer_\(offer.id)", name: "旧", api: URLNormalizer.normalized(offer.api + "/")!, origin: .imported)
        var selected = PrivateCatalogSnapshot(sources: [oldSource], liveSources: [])
        selected.sources[0].isEnabled = true
        selected.installedOffers[oldSource.id] = offer.id
        let initial = ImportedConfig(
            sources: [oldSource],
            liveSources: [],
            report: ImportReport(format: "test", sourceCount: 1, liveCount: 0)
        )
        let first = await PrivateRepositoryImporter { _ in initial }.install([offer], in: selected)
        let id = oldSource.id
        XCTAssertEqual(first.0.sources[0].id, id, "更新应保留目录项 ID")
        XCTAssertEqual(first.0.sources[0].isEnabled, true)
        XCTAssertEqual(first.0.failedOfferIDs, [], "有效更新不应被标失败")
        XCTAssertEqual(first.1.failedOffers, 0)
        let failed = await PrivateRepositoryImporter { _ in throw URLError(.timedOut) }.install([offer], in: selected)
        XCTAssertEqual(failed.0.sources.map(\.isEnabled), [true], "下载失败不得改变启用状态")
        XCTAssertEqual(failed.0.sources, selected.sources)
        XCTAssertTrue(failed.0.sources[0].isEnabled)
        XCTAssertEqual(failed.0.failedOfferIDs, [offer.id])
        XCTAssertEqual(failed.1.failedOffers, 1)
        XCTAssertEqual(failed.0.installedOffers[id], offer.id)
        let empty = ImportedConfig(sources: [], liveSources: [], report: initial.report)
        let rejected = await PrivateRepositoryImporter { _ in empty }.install([offer], in: selected)
        XCTAssertEqual(rejected.0.sources, selected.sources)
        let extra = ImportedConfig(
            sources: [VodSource(id: "other", name: "其他源", api: "https://not-selected.example/vod", origin: .imported)],
            liveSources: [], report: initial.report
        )
        let mismatched = await PrivateRepositoryImporter { _ in extra }.install([offer], in: selected)
        XCTAssertEqual(mismatched.0.sources, selected.sources)
        XCTAssertEqual(mismatched.1.failedOffers, 1)
        let renamed = ImportedConfig(
            sources: [VodSource(id: "b", name: "新名称", api: URLNormalizer.normalized(offer.api + "/")!, origin: .imported)],
            liveSources: [],
            report: initial.report
        )
        let good = await PrivateRepositoryImporter { _ in renamed }.install([offer], in: selected)
        XCTAssertEqual(good.0.sources.count, 1)
        XCTAssertEqual(good.0.sources[0].id, id)
        XCTAssertEqual(good.0.sources[0].name, "新名称")
        XCTAssertTrue(good.0.sources[0].isEnabled)
        XCTAssertTrue(good.0.failedOfferIDs.isEmpty)
    }

    func testUnselectedOfferCannotBeDownloaded() async {
        let importer = await PrivateRepositoryImporter { _ in
            XCTFail("不得发起未选择或未知条目的请求")
            throw URLError(.badURL)
        }
        let unknown = PrivateSourceOffer(id: "unknown", name: "未知", summary: "", api: offer.api, labels: [], region: "未分类")
        let result = await importer.install([unknown], in: PrivateCatalogSnapshot(sources: [], liveSources: []))
        XCTAssertTrue(result.0.sources.isEmpty)
        XCTAssertEqual(result.1.added, 0)
    }

    func testUpdatedCatalogSanitizesFieldsAndDoesNotInstallOnParse() throws {
        let body = #"{"version":"test","count":6,"sources":[{"id":"xingba","name":"杏吧","api":"https://json.xingba222.com/api.php/provide/vod/","isAdult":true,"content":"不应保存的说明","ext":{"script":"none"}},{"id":"xingba","name":"重复","api":"https://json.xingba222.com/api.php/provide/vod"},{"id":"xingba","name":"改成别站","api":"https://attacker.example/api.php/provide/vod"},{"id":"yutu","name":"玉兔","api":"https://apiyutu.com/api.php/provide/vod/at/xml/"},{"id":"bad id","name":"坏","api":"https://x.example"},{"id":"no","name":"坏","api":"javascript:1"}]}"#
        let offers = PrivateSourceOfferParser.offers(text: body)
        XCTAssertEqual(offers?.count, 2)
        XCTAssertEqual(offers?.first?.id, "xingba")
        XCTAssertEqual(offers?.first?.api, PrivateSourceCatalog.current.offers.first?.api)
        XCTAssertEqual(offers?.last?.api, PrivateSourceCatalog.current.offers.first { $0.id == "yutu" }?.api)
        XCTAssertTrue(offers?.first?.labels.contains("中文") == true)
        XCTAssertNil(PrivateSourceOfferParser.offers(text: #"{"version":"malicious","content":"no offers"}"#))
        XCTAssertNil(PrivateSourceOfferParser.offers(text: #"{"version":"mismatch","count":99,"sources":[{"id":"xingba","name":"杏吧","api":"https://json.xingba222.com/api.php/provide/vod"}]}"#))
    }

    func testCatalogJSONDoesNotBecomePublicLiveImport() throws {
        let body = #"{"version":"2026.12.25.1","sources":[{"id":"xingba","name":"杏吧","api":"https://json.xingba222.com/api.php/provide/vod","isAdult":true}]}"#
        // A special adult-catalog document must be identified before the ordinary importer accepts any sources.
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertNotNil(object["version"])
        let offers = try XCTUnwrap(PrivateSourceOfferParser.offers(text: body))
        XCTAssertEqual(try XCTUnwrap(offers.first).source().isAdult, true)
        let normal = try ImportedConfigParser.parse(text: #"{"sites":[{"key":"public-test","name":"公开测试","api":"https://example.com/api"}]}"#)
        XCTAssertEqual(normal.sources.count, 1)
        XCTAssertFalse(normal.sources.contains { $0.isAdult })
    }

    func testCategoriesFallbackAcceptsRowsWithoutClass() throws {
        let body = #"{"code":1,"list":[{"type_id":58,"type_name":"成人精选"}]}"#
        XCTAssertEqual(CMSClient.categoryFallback(from: Data(body.utf8)).first?.name, "成人精选")
        XCTAssertTrue(CMSClient.categoryFallback(from: Data("not-json".utf8)).isEmpty)
    }

    func testBackupUsesSeparateJSONAndRoundTripsOnlyPrivateSources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gx-private-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = PrivateLibraryFiles(directory: root)
        let source = offer.source()
        var snapshot = PrivateCatalogSnapshot(sources: [source, VodSource(id: "public", name: "public", api: "https://public.example/api")], liveSources: [LiveSource(id: "live", name: "live", url: "https://example.com/l.m3u")], repositoryURLs: ["https://ignored.example/private.json"])
        snapshot.installedOffers[source.id] = offer.id
        try files.save(snapshot)
        let decoded = try files.load()
        let installed = decoded.installedSources(offer.id)
        XCTAssertEqual(installed.count, 1)
        XCTAssertEqual(installed.first?.id, source.id)
        XCTAssertEqual(installed.first?.api, source.api)
        XCTAssertEqual(installed.first?.isAdult, true)
        XCTAssertEqual(installed.first?.createdAt.timeIntervalSince1970 ?? 0, source.createdAt.timeIntervalSince1970, accuracy: 0.001)
        let archive = PrivateLibraryExport(sources: snapshot.sources, liveSources: snapshot.liveSources, installedCatalog: [source.id: offer])
        let url = try files.writeBackup(archive)
        let loaded = try PrivateLibraryFiles(directory: root).loadBackup(at: url)
        let loadedSource = try XCTUnwrap(loaded.sources.first)
        XCTAssertEqual(loaded.sources.count, 1)
        XCTAssertEqual(loadedSource.id, source.id)
        XCTAssertEqual(loadedSource.api, source.api)
        XCTAssertEqual(loadedSource.isEnabled, source.isEnabled)
        XCTAssertEqual(loadedSource.isAdult, true)
        let expectedDate = (source.createdAt.timeIntervalSince1970 * 1000).rounded() / 1000
        XCTAssertEqual(loaded.sources.first?.createdAt.timeIntervalSince1970 ?? 0, expectedDate, accuracy: 1)
        let restoredOffer: PrivateSourceOffer? = loaded.installedCatalog[source.id]
        XCTAssertEqual(restoredOffer?.id, offer.id)
        XCTAssertEqual(loaded.liveSources.count, 1)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let encoded = try decoder.decode(PrivateLibraryExport.self, from: Data(contentsOf: url))
        XCTAssertFalse(encoded.sources.contains { !$0.isAdult })
        XCTAssertThrowsError(try files.loadBackup(at: root.appendingPathComponent("public.json")))
    }
}

private final class TestURLProtocol: URLProtocol {
    private static var response: ((URLRequest) -> (Int, [String: String], Data))?
    static func set(_ handler: @escaping (URLRequest) -> (Int, [String: String], Data)) { response = handler }
    static func reset() { response = nil }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let (status, headers, data) = Self.response?(request) else { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return }
        let reply = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
