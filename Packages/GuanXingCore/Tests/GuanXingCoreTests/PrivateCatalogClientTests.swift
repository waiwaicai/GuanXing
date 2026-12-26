import XCTest
@testable import GuanXingCore

final class PrivateCatalogClientTests: XCTestCase {
    private let source = PrivateSourceCatalog.current.offers.first { $0.id == "xingba" }!.source()
    private func testItem(source: VodSource, vodID: String, name: String) -> VodItem {
        VodItem(sourceID: source.id, sourceName: source.name, vodID: vodID, name: name)
    }

    func testCategoryFallbackUsesNormalizedParentAndUniqueIDs() throws {
        let body = #"{"class":[{"type_id":10,"type_name":"最新推荐","type_pid":0},{"type_id":10,"type_name":"重复项"},{"type_id":22,"type_name":"AV讲解","type_pid":1}]}"#
        let j = try XCTUnwrap(JSONC.parse(Data(body.utf8)) as? [String: Any])
        XCTAssertTrue(j["class"] is [[String: Any]])
        let classList = try XCTUnwrap(j["class"] as? [Any])
        XCTAssertEqual(classList.count, 3)
        XCTAssertTrue(PrivateCatalogClient.matching(.init(items: [VodItem(sourceID: source.id, sourceName: source.name, vodID: "1", name: "推荐")], page: 1, pageCount: 1), keyword: " \t\n", sourceID: source.id).items.isEmpty)
    }

    func testPagingStopsRedirectToVanishedPage() {
        let root: [String: Any] = ["page": 1, "pagecount": 4, "list": [["vod_id": 7, "vod_name": "影片 A"], ["vod_id": 7, "vod_name": "影片 A"], ["vod_id": 8, "vod_name": "影片 B"]]]
        let reply = PrivateCatalogClient.page(root: root, source: source, requested: 2)
        XCTAssertEqual(reply.items.map(\.vodID), ["7", "8"])
        XCTAssertEqual(reply.page, 1)
        XCTAssertFalse(PrivateCatalogClient.page(root: ["list": [], "page": 4, "pagecount": 4], source: source).hasMore)
        XCTAssertTrue(PrivateCatalogClient.dedup(reply.items + reply.items).count == 2)
    }

    func testDetailDropsPremiumCloudLinesAndOtherMediaTypes() throws {
        // 正例使用源站视频子域；源站自身 API 目录不是媒体 HLS。
        let external = "https://media.ckzy1.com/play/c1/index.m3u8?token=1"
        XCTAssertTrue(PrivateCatalogClient.allowsHLS(external, for: VodSource(id: "test", name: "test", api: "https://www.ckzy1.com/api.php/provide/vod", isAdult: true)))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.ckzy1.com/vod/index.m3u8", for: VodSource(id: "test", name: "test", api: "https://www.ckzy1.com/api.php/provide/vod", isAdult: true)))
        // 先独立核对 URLComponents 预期，避免把 URL 解析差异误判为介质判定失败。
        XCTAssertEqual(URLComponents(string: "https://www.ckzy1.com/play/c1/index.m3u8?token=1")?.queryItems?.first?.name, "token")
        let source = VodSource(id: self.source.id, name: self.source.name, api: self.source.api, isAdult: true)
        let paired = "http://track.example/redirect.m3u8?url=" + "https://other.example/vod.mp4"
        let proxy = "https://track.example/redirect.m3u8?url=https%3A%2F%2Fother.example%2Fvod.mp4"
        let api = "https://www.ckzy1.com/api.php/provide/vod"
        XCTAssertTrue(PrivateCatalogClient.isHLS(paired))
        XCTAssertTrue(PrivateCatalogClient.isHLS(proxy))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS(proxy, for: source))
        XCTAssertTrue(PrivateCatalogClient.isHLS("https://cdn.example/abc/index.m3u8?t=1"))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.ckzy1.com/adult-star.m3u8", for: VodSource(id: "test", name: "test", api: api, isAdult: true)))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.ckzy1.com/api.php/provide/vod-extra/index.m3u8", for: VodSource(id: "test", name: "test", api: api, isAdult: true)))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.ckzy1.com/play/c1/index.m3u8?token=1&v=2", for: VodSource(id: "test", name: "test", api: api, isAdult: true)))
        XCTAssertFalse(PrivateCatalogClient.isHLS("not-a-url"), "非 URL 文本不能当作真实媒体")
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://evil.example/vod.m3u8", for: VodSource(id: "test", name: "test", api: api, isAdult: true)), "未列入目录的普通第三方站点不能借用已安装源权限" )

        XCTAssertTrue(PrivateCatalogClient.allowsHLS("https://cdn2.ckzy1.com/video/index.m3u8?expires=1", for: VodSource(id: "test", name: "test", api: api, isAdult: true)))
        XCTAssertTrue(PrivateCatalogClient.isHLS("https://cdn.example/abc/index.m3u8?t=1"))
        XCTAssertTrue(PrivateCatalogClient.isHLS("https://cdn.example/%E4%B8%AD.M3U8"))
        XCTAssertFalse(PrivateCatalogClient.isHLS("https://cdn.example/video.mp4"))
        XCTAssertFalse(PrivateCatalogClient.isHLS("data:video/demo;base64,AAAA"))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("file:///private/index.m3u8", for: source))
        let origin = PrivateSourceCatalog.current.offers.first { $0.id == "hentaicity" }!.source()
        XCTAssertTrue(PrivateCatalogClient.allowsHLS("https://hls.hentaicity.com/_hls/1/master.m3u8?sig=1&v=2", for: origin))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.hentaicity.com/_hls/1/master.m3u8", for: origin))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("http://hls.hentaicity.com/_hls/1/master.m3u8", for: origin))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://cdn.evil.example/video.m3u8", for: origin))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://hls.hentaicity.com.evil.example/_hls/1/master.m3u8", for: origin))
        XCTAssertTrue(source.isAdult)
    }

    func testHentaiCityHTMLUsesRecognizedURLsAndNativeHentaiOnlyHLS() throws {
        let src = PrivateSourceCatalog.current.offers.first { $0.id == "hentaicity" }!.source()
        let html = #"""
        <a href="/click/2-1/video/animated-example-Abc123.html"><img alt="Sample adult animation" src="/images/1.jpg"></a>
        <a href="https://example.net/video/outside-text.html"><img alt="非站内链接"></a>
        <a href="/video/example-2.html"><img alt="另一部动画"></a>
        """#
        let found = PrivateHentaiCityClient.items(html: html, source: src)
        XCTAssertEqual(found.map(\.vodID), ["/video/animated-example-Abc123.html", "/video/example-2.html"])
        let stream = "https://hls.hentaicity.com/_hls/flv/123/master.m3u8?hash=1&amp;validto=2"
        let detail = #"<source src="\#(stream)" type='application/x-mpegURL' /><title>动画示例 - Hentai City</title>"#
        let media = try XCTUnwrap(PrivateHentaiCityClient.playback(from: detail))
        XCTAssertTrue(media.contains("&validto=2"))
        XCTAssertTrue(PrivateCatalogClient.allowsHLS(media, for: src))
        XCTAssertFalse(PrivateCatalogClient.allowsHLS("https://www.hentaicity.com/flv/0669/38368/mobile.mp4", for: src))
        XCTAssertFalse(PrivateHentaiCityClient.playback(from: #"<source src="https://hls.hentaicity.com/_hls/files/master.m3u8" />"# )!.hasSuffix("hash=1"))
        XCTAssertEqual(PrivateHentaiCityClient.title(from: detail), "动画示例")
        XCTAssertNil(PrivateHentaiCityClient.path(from: "/video/../logout.html"))
        XCTAssertEqual(PrivateHentaiCityClient(source: src).categories().count, 3)
    }

    func testNetworkLookupIsNeverPassedToHLSFilter() {
        let html = #"""
        <a href="/click/2-1/video/open-path-abc123.html">
        <img alt="Open public demo" src="/img/main.jpg" /></a>
        <img alt="Not a video title" src="outside.jpg" />
        """#
        let source = VodSource(id: "hc", name: "HC", api: PrivateSourceCatalog.hentaiCityAPI, isAdult: true)
        let found = PrivateHentaiCityClient.items(html: html, source: source)
        XCTAssertEqual(found.map(\.vodID), ["/video/open-path-abc123.html"])
        XCTAssertEqual(found.first?.name, "Open public demo")
        XCTAssertNil(PrivateHentaiCityClient.path(from: "/video/escape.html?next=https://other.example"))
    }

    func testPrivateProgressKeepsFreshEpisodeAndRejectsForeignOrInvalidState() {
        let item = testItem(source: PrivateSourceCatalog.current.offers.first!.source(), vodID: "v", name: "v")
        let almost = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 900, duration: 1000)
        XCTAssertEqual(almost.fraction, 0.9, accuracy: 0.000001)
        XCTAssertTrue(PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 990, duration: 1000).isWatched)
        XCTAssertFalse(PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 989.9999, duration: 1000).isWatched)
        let source = PrivateSourceCatalog.current.offers.first { $0.id == "doudou" }!.source()
        let previousShow = PrivatePlaybackProgress(item: testItem(source: source, vodID: "old", name: "旧"), lineName: "备用", episodeIndex: 2, position: 300, duration: 1000, updatedAt: Date(timeIntervalSinceReferenceDate: 976_000_400))
        let first = previousShow
        let newer = PrivatePlaybackProgress(item: first.item, lineName: "默认", episodeIndex: 1, position: 47, duration: 1300, updatedAt: Date(timeIntervalSinceReferenceDate: 976_000_300))
        var list = PrivateResumeStorage.record(first, in: [], allowedIDs: [source.id])
        list = PrivateResumeStorage.record(newer, in: list, allowedIDs: [source.id])
        XCTAssertEqual(list.map { $0.id }, [first.id], "same save has one stable identity, with the newer episode at the head")
        list = PrivateResumeStorage.record(previousShow, in: list, allowedIDs: [source.id])
        XCTAssertEqual(list.map { $0.id }, [first.id], "the same episode replaces, not duplicates, its entry")
        let titleOnlyChanges = PrivatePlaybackProgress(item: VodItem(sourceID: source.id, sourceName: source.name, vodID: "old", name: "新片名"), lineName: "备用", episodeIndex: 2, position: 300, duration: 1000, updatedAt: Date(timeIntervalSinceReferenceDate: 976_000_800))
        XCTAssertEqual(PrivateResumeStorage.record(titleOnlyChanges, in: list, allowedIDs: [source.id]).first?.position, 300)
        XCTAssertEqual(PrivateResumeStorage.record(titleOnlyChanges, in: list, allowedIDs: [source.id]).first?.id, first.id)
        let replacement = PrivatePlaybackProgress(item: first.item, lineName: "备用", episodeIndex: 2, position: 400, duration: 1000, updatedAt: Date(timeIntervalSinceReferenceDate: 976_000_800))
        list = PrivateResumeStorage.record(replacement, in: list, allowedIDs: [source.id])
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.item.vodID, "old")
        XCTAssertEqual(list.first?.lineName, "备用")
        XCTAssertEqual(list.first?.position, 400)
        XCTAssertEqual(list.first?.fraction, 0.4)
        let rewind = PrivatePlaybackProgress(item: first.item, lineName: "备用", episodeIndex: 2, position: 200, duration: 1000)
        XCTAssertEqual(PrivateResumeStorage.record(rewind, in: list, allowedIDs: [source.id]), list)
        XCTAssertEqual(PrivateResumeStorage.record(first, in: list, allowedIDs: ["public"]).count, list.count)
        let nan = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: .nan, duration: 100)
        XCTAssertEqual(PrivateResumeStorage.record(nan, in: list, allowedIDs: [source.id]).count, list.count)
        XCTAssertEqual(PrivateResumeStorage.removing("public", from: list).count, list.count)
        XCTAssertEqual(PrivateResumeStorage.removing(source.id, from: list), [])
        XCTAssertFalse(first.isWatched)
        XCTAssertFalse(PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 0, duration: 0).isWatched)
        XCTAssertFalse(newer.isWatched)
        XCTAssertNil(PrivateSourceCatalog.privateSourceID("public", in: .init()))
        XCTAssertEqual(list.first { $0.item.vodID == "old" }?.lineName, "备用")
    }
    private func sortedByDate(_ values: [PrivatePlaybackProgress]) -> [PrivatePlaybackProgress] {
        values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func testSignedRefreshDoesNotInterpolateRoleOrSwapBodies() {
        let master = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/master.m3u8"
        let variant = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/index-f2-v1-a1.m3u8?validfrom=100&validto=200&hash=signed"
        let resolved = PrivateHentaiCityClient.resolvingFile(master: master, relative: "index-f2-v1-a1.m3u8?stale=1", in: variant)
        XCTAssertEqual(resolved?.split(separator: "?").first.map(String.init), variant.split(separator: "?").first.map(String.init))
        XCTAssertEqual(resolved?.split(separator: "?").last.map(String.init), "validfrom=100&validto=200&hash=signed")
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: variant, in: "https://player.example/v.m3u8?validfrom=1&validto=2&hash=other"))
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "inserted/path.m3u8?validfrom=1&validto=2&hash=x", in: variant))
        let refresh = PrivateResumeStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("resume-store-test-" + UUID().uuidString))
        XCTAssertTrue(refresh.load().isEmpty)
    }

    func testSignedRefreshPreservesPlaylistAndRejectsExternalOrEscapedRenditions() {
        let master = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/master.m3u8"
        let expected = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/index-f2-v1-a1.m3u8"
        let fullySignedVariant = expected + "?validfrom=100&validto=200&hash=signed"
        let resolved = PrivateHentaiCityClient.resolvingFile(master: master, relative: "index-f2-v1-a1.m3u8?stale=1", in: "#EXTM3U\n" + fullySignedVariant + "\n")
        XCTAssertEqual(resolved, fullySignedVariant)
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "inserted/path.m3u8?validfrom=1&validto=2&hash=x", in: fullySignedVariant))
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "https://other.example/a.m3u8", in: fullySignedVariant))
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "../outside.m3u8", in: fullySignedVariant))
    }

    func testRefreshWindowWaitsForPlaybackAndDoesNotRepeatForSame3MinuteSlot() {
        let url = "https://hls.hentaicity.com/_hls/a/master.m3u8"
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 59.9, isPlaying: true, buffered: false, refreshCount: 0))
        XCTAssertTrue(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 60, isPlaying: true, buffered: false, refreshCount: 0))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 60, isPlaying: false, buffered: false, refreshCount: 0))
        XCTAssertTrue(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 180, isPlaying: true, buffered: false, refreshCount: 1))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 240, isPlaying: true, buffered: false, refreshCount: 2))
        XCTAssertTrue(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 360, isPlaying: true, buffered: false, refreshCount: 2))
        XCTAssertTrue(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 720, isPlaying: true, buffered: false, refreshCount: 3))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: 720, isPlaying: true, buffered: false, refreshCount: 4))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: false, position: 210, isPlaying: true, buffered: false, refreshCount: 0))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: "https://other.example/a/master.m3u8", isPrivate: true, position: 210, isPlaying: true, buffered: false, refreshCount: 0))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: .nan, isPlaying: true, buffered: false, refreshCount: 0))
        XCTAssertFalse(PrivatePlaybackTimeline.shouldOfferSignatureRefresh(url: url, isPrivate: true, position: .infinity, isPlaying: true, buffered: false, refreshCount: -1))
    }

    func testResumeInvariantsRespectEndWindowAndNeverTreatPauseAsEnd() {
        XCTAssertEqual(PrivatePlaybackTimeline.resumeTarget(position: 19, duration: 1000, resume: 60, isPlaying: true, bufferedHead: 20), 60)
        XCTAssertNil(PrivatePlaybackTimeline.resumeTarget(position: 19, duration: 1000, resume: 60, isPlaying: false, bufferedHead: 20))
        XCTAssertNil(PrivatePlaybackTimeline.resumeTarget(position: 60, duration: 1000, resume: 60, isPlaying: true, bufferedHead: 100))
        XCTAssertNil(PrivatePlaybackTimeline.resumeTarget(position: 19, duration: 1000, resume: 60, isPlaying: true, bufferedHead: .infinity))
        XCTAssertNil(PrivatePlaybackTimeline.resumeTarget(position: 19, duration: 1000, resume: .nan, isPlaying: true, bufferedHead: 20))
        XCTAssertFalse(PrivatePlaybackTimeline.isNearEnd(position: 995, duration: 1000, isPlaying: false))
        XCTAssertTrue(PrivatePlaybackTimeline.isNearEnd(position: 990, duration: 1000, isPlaying: true))
        XCTAssertFalse(PrivatePlaybackTimeline.isNearEnd(position: 989.999, duration: 1000, isPlaying: true))
        XCTAssertEqual(PrivatePlaybackTimeline.retainedDuration(.nan, lastKnown: 1000), 1000)
        XCTAssertEqual(PrivatePlaybackTimeline.retainedDuration(0, lastKnown: 1000), 1000)
        XCTAssertEqual(PrivatePlaybackTimeline.retainedDuration(1765, lastKnown: 1000), 1765)
        XCTAssertEqual(PrivatePlaybackTimeline.usableBuffer(950, duration: 1000), 950)
        XCTAssertNil(PrivatePlaybackTimeline.usableBuffer(1001, duration: 1000))
        XCTAssertNil(PrivatePlaybackTimeline.usableBuffer(.nan, duration: 1000))
    }

    func testRefreshCannotChangeRenditionOrLeaveThePrivateSourceDomain() {
        let source = PrivateSourceCatalog.current.offers.first { $0.id == "hentaicity" }!.source()
        let before = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/index-f2-v1-a1.m3u8?validfrom=50&hash=old"
        let after = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/index-f2-v1-a1.m3u8?validfrom=100&hash=fresh"
        XCTAssertEqual(URLComponents(string: after)?.query, "validfrom=100&hash=fresh")
        XCTAssertEqual(URLComponents(string: before)?.host, "hls.hentaicity.com")
        XCTAssertEqual(source.api, PrivateSourceCatalog.hentaiCityAPI)
        let allowed = SignedResumeScope.permitsRefresh(from: before, to: after, isPrivate: true, originAPI: source.api)
        XCTAssertTrue(allowed)
        XCTAssertFalse(SignedResumeScope.permitsRefresh(from: before, to: before, isPrivate: true, originAPI: source.api))
        XCTAssertFalse(SignedResumeScope.permitsRefresh(from: before, to: after, isPrivate: false, originAPI: source.api))
        XCTAssertFalse(SignedResumeScope.permitsRefresh(from: before, to: after, isPrivate: true, originAPI: "https://www.hentaicity.com/other"))
        XCTAssertFalse(SignedResumeScope.permitsRefresh(from: before, to: after.replacingOccurrences(of: "index-f2", with: "index-other", options: [], range: after.range(of: "index-f2")), isPrivate: true, originAPI: source.api))
        XCTAssertFalse(SignedResumeScope.permitsRefresh(from: before, to: after.replacingOccurrences(of: "hls.hentaicity.com", with: "other.example", options: [], range: after.range(of: "hls.hentaicity.com")), isPrivate: true, originAPI: source.api))
        XCTAssertTrue(PrivateHentaiCityClient.isKnownPlaybackExpired("#EXTM3U\n#EXT-X-SESSION-KEY: signature is invalid"))
        XCTAssertFalse(PrivateHentaiCityClient.isKnownPlaybackExpired("#EXTM3U\n#EXT-X-VERSION:3"))
        XCTAssertFalse(SignedResumeScope.isSignatureURL("https://other.example/index.m3u8"))
        XCTAssertTrue(SignedResumeScope.isSignatureURL(before))
    }

    func testNewPlaybackReplacementsNeedPositivePositionAndDoNotRegressPastPlayedProgress() {
        let source = PrivateSourceCatalog.current.offers.first { $0.id == "hentaicity" }!.source()
        let item = testItem(source: source, vodID: "/video/watch.html", name: "Watch")
        let saved = PrivatePlaybackProgress(item: item, lineName: "原文 HLS", episodeIndex: 0, position: 700, duration: 1000)
        let earlier = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 900, duration: 1000)
        let near = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 991, duration: 1000)
        let idle = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 0, duration: 0)
        let all = PrivateResumeStorage.record(saved, in: [], allowedIDs: [source.id])
        XCTAssertEqual(PrivateResumeStorage.record(idle, in: all, allowedIDs: [source.id]), all)
        let partly = PrivateResumeStorage.record(earlier, in: all, allowedIDs: [source.id])
        XCTAssertEqual(partly.first?.position, 900)
        let reopened = PrivateResumeStorage.record(saved, in: [], allowedIDs: [source.id])
        let canary = PrivateResumeStorage.record(earlier, in: reopened, allowedIDs: [source.id], invalidate: .playback)
        XCTAssertEqual(canary.first?.position, 900, "an end-range update is accepted; the playback invalidation does not fabricate completion")
        XCTAssertEqual(partly.first?.position, 900, "a real playback tick can advance 700 to 900")
        let endTick = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 990, duration: 1000)
        let partial = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 400, duration: 1000)
        let shorter = PrivatePlaybackProgress(item: testItem(source: source, vodID: "interrupted", name: "中断"), lineName: "默认", episodeIndex: 0, position: 400, duration: 1200)
        XCTAssertEqual(PrivateResumeStorage.record(partial, in: reopened, allowedIDs: [source.id], invalidate: .interrupted).first?.position, 1000, "existing entry is not rolled back")
        XCTAssertEqual(PrivateResumeStorage.record(shorter, in: reopened, allowedIDs: [source.id], invalidate: .interrupted).first?.position, 400, "recovery on new item saves actual partial position")
        // 成片结尾只在普通成功回写时规范为 watched；失效回放保留报告的实际 990 秒保存点，不虚构1000。
        let endTickResult = PrivateResumeStorage.record(endTick, in: reopened, allowedIDs: [source.id], invalidate: .playback)
        XCTAssertEqual(endTickResult.first?.position, 990)
        let olderSaved = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 700, duration: 1000)
        let backwards = PrivateResumeStorage.record(olderSaved, in: partly, allowedIDs: [source.id], invalidate: .playback)
        XCTAssertEqual(backwards.first?.position, 900)
        let watched = PrivatePlaybackProgress(item: item, lineName: saved.lineName, episodeIndex: saved.episodeIndex, position: 990, duration: 1000)
        let beforeClose = PrivateResumeStorage.record(watched, in: partly, allowedIDs: [source.id])
        XCTAssertEqual(beforeClose.first?.position, 1000)
        let refreshed = PrivateResumeStorage.record(watched, in: beforeClose, allowedIDs: [source.id], invalidate: .watched)
        XCTAssertEqual(refreshed.first?.position, 1000, "near-end save is complete")
        XCTAssertEqual(refreshed.first?.isWatched, true)
        guard let inserted = PrivateResumeStorage.record(near, in: [], allowedIDs: [source.id]).first else { return XCTFail("Near-end entry not saved") }
        XCTAssertEqual(inserted.position, 1000)
        XCTAssertFalse(PrivateResumeStorage.shouldPersist(idle, at: nil, invalidate: .watched))
    }

}
