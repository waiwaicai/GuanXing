import XCTest
@testable import GuanXingCore

final class CMSClientTests: XCTestCase {
    func testPlayLineParsingThroughLiveSource() async throws {
        let source = VodSource(
            id: "test",
            name: "测试源",
            api: "https://api.guangsuapi.com/api.php/provide/vod"
        )
        let detail = try await CMSClient(source: source, timeout: 25).detail(vodID: "113846")

        XCTAssertFalse(detail.lines.isEmpty)
        XCTAssertFalse(detail.lines[0].episodes.isEmpty)
        XCTAssertTrue(detail.lines[0].episodes[0].url.contains("v.gsuus.com"))
    }

    func testPlaybackResolverExtractsWebPage() throws {
        let html = #"""
        <script>
            const vid = 'https://v.gsuus.com/play/kazVzrma/index.m3u8';
            const videoConfig = { url: vid, type: 'hls' };
        </script>
        """#
        let resolved = PlaybackResolver.extractPlayableURL(fromText: html)
        XCTAssertEqual(resolved, "https://v.gsuus.com/play/kazVzrma/index.m3u8")
    }
}
