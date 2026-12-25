import XCTest
@testable import GuanXingCore

final class DiagnosticProbeTests: XCTestCase {
    func testPlaybackWindowPositiveAndBoundary() throws {
        let source = VodSource(id: "diag_source", name: "diag", api: "https://example.test/vod")
        let item = VodItem(sourceID: source.id, sourceName: source.name, vodID: "v", name: "v")
        let near = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 950, duration: 1000)
        XCTAssertEqual(near.duration, 1000, "duration itself")
        XCTAssertEqual(near.position, 950, "position itself")
        XCTAssertTrue(near.isWatched, "950/1000 is in last 10 seconds")
        XCTAssertEqual(near.fraction, 0.95)
        let short = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 989.9999, duration: 1000)
        XCTAssertFalse(short.isWatched)
        let last = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 990, duration: 1000)
        XCTAssertTrue(last.isWatched)
        let zero = PrivatePlaybackProgress(item: item, lineName: "a", episodeIndex: 0, position: 0, duration: 0)
        XCTAssertFalse(zero.isWatched)
    }

    func testSignedTokenExampleAvailableFromMaster() {
        let master = "https://hls.hentaicity.com/_hls/flv/0669/38368/,default,mobile,480p,720p,1080p,.mp4.urlset/master.m3u8"
        let signed = master.replacingOccurrences(of: "master.m3u8", with: "index-f2-v1-a1.m3u8") + "?validfrom=100&validto=200&hash=signed"
        let allowed = PrivateHentaiCityClient.resolvingFile(master: master, relative: "index-f2-v1-a1.m3u8?stale=1", in: signed)
        XCTAssertEqual(allowed, signed)
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "inserted/path.m3u8", in: signed))
        XCTAssertNil(PrivateHentaiCityClient.resolvingFile(master: master, relative: "../escape.m3u8", in: signed))
    }
}
