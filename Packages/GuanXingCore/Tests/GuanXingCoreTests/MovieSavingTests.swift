import XCTest
@testable import GuanXingCore

/// 验证的是电影分段落盘规则；不是影片解码或 Apple 离线下载会话测试。
final class MovieSavingTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("guanxing-movie-domain-" + UUID().uuidString, isDirectory: true)
    let base = URL(string: "https://hls.example.test/_hls/vod/master.m3u8?token=test")!
    let origin = URL(string: "https://save.test")!
    let limits = MovieSavingLimits(concurrency: 2, maximumSegments: 10, maximumSegmentBytes: 1024, maximumBytes: 4096)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func playlist(_ rows: [(Int, String)]) -> String {
        var text = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n"
        for (bytes, duration) in rows { text += "#EXTINF:\(duration),\n#EXT-X-BYTERANGE:\(bytes)\nseg-\(bytes).ts?token=test\n" }
        return text + "#EXT-X-ENDLIST\n"
    }
    private func segments() throws -> [MovieSavingSegment] { try MovieSavingManifest.segments(text: playlist([(100, "2.0"), (180, "3.5"), (73, "1.0")]), base: base, limits: limits) }
    private func plan(_ entries: [MovieSavingSegment]) -> MovieSavingPlan {
        MovieSavingPlan(id: UUID(), media: base, segments: entries, originURL: origin, headers: ["User-Agent": "Test", "Referer": "https://example.test/", "Cookie": "not-forwarded", "Authorization": "private"], targetDirectory: directory)
    }

    func testEachSegmentLengthAndFreshNamesArePreservedInSequence() throws {
        let parts = try segments()
        XCTAssertEqual(parts.map(\.sequence), [0, 1, 2])
        XCTAssertEqual(parts.map(\.expectedBytes), [100, 180, 73])
        XCTAssertEqual(parts.map(\.localName), ["segment-0.ts", "segment-1.ts", "segment-2.ts"])
        XCTAssertEqual(parts.map(\.seconds), [2, 3.5, 1])
        XCTAssertTrue(parts.allSatisfy { let host = $0.url.host?.lowercased(); return host != nil && host == base.host?.lowercased() && $0.url.query == base.query && $0.keyURI == nil && $0.initName == nil })
        let result = plan(parts)
        XCTAssertEqual(result.headers["Cookie"], nil)
        XCTAssertEqual(result.headers["Authorization"], nil)
        XCTAssertEqual(result.headers.contains { ["cookie", "authorization"].contains($0.key.lowercased()) }, false)
        XCTAssertFalse(result.readyToVerify)
        XCTAssertThrowsError(try result.manifest())
    }

    func testPartialCountCannotClaimWholeFileAndStrictOverflowIsRejected() throws {
        let parts = try segments()
        var progress = plan(parts)
        XCTAssertFalse(progress.accept(1, for: 99), "unknown sequence")
        XCTAssertTrue(progress.accept(180, for: 1))
        XCTAssertEqual(progress.queue.map(\.bytes), [0, 180, 0])
        XCTAssertFalse(progress.readyToVerify, "saving one complete segment is not a whole movie")
        XCTAssertFalse(progress.accept(0, for: 2), "zero-byte input cannot mark a segment complete")
        XCTAssertTrue(progress.accept(100, for: 0))
        XCTAssertEqual(progress.queue.map(\.bytes), [100, 180, 0])
        XCTAssertFalse(progress.readyToVerify)
        XCTAssertFalse(progress.accept(1, for: 1), "never count a finished segment twice")
        XCTAssertFalse(progress.accept(UInt64.max, for: 2), "late oversized input cannot overflow the last segment")
        XCTAssertFalse(progress.accept(74, for: 2))
        XCTAssertEqual(progress.queue.map(\.bytes), [100, 180, 0])
        XCTAssertTrue(progress.accept(73, for: 2))
        XCTAssertTrue(progress.readyToVerify)
        XCTAssertFalse(progress.accept(1, for: 0), "repeating bytes for a completed part is rejected")
        let local = try progress.manifest()
        XCTAssertTrue(local.hasPrefix("#EXTM3U"), local); XCTAssertTrue(local.hasSuffix("#EXT-X-ENDLIST\n"))
        XCTAssertFalse(local.contains("https:") || local.contains("token") || local.contains("Cookie") || local.contains("src/"))
        XCTAssertTrue(local.contains("#EXTINF:3.500,\nsegment-1.ts"))
        XCTAssertEqual(MovieSavingManifest.knownLength("12"), 12)
        XCTAssertNil(MovieSavingManifest.knownLength("0")); XCTAssertNil(MovieSavingManifest.knownLength("12;"))
    }

    func testLiveWindowEncryptedInitAndRepeatedOrOversizedSegmentsAreNotDownloadable() throws {
        let listing = playlist([(100, "2.0")])
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXT-X-ENDLIST", with: ""), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n" + listing, base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n" + listing, base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: "#EXTM3U\n#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI=\"key\"\n" + listing, base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\n" + listing, base: base, limits: limits))
        let duplicate = playlist([(100, "2")]).replacingOccurrences(of: "#EXT-X-ENDLIST\n", with: "#EXTINF:2,\n#EXT-X-BYTERANGE:100\nseg-100.ts?token=test\n#EXT-X-ENDLIST\n")
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: duplicate, base: base, limits: limits))
        let underReported = playlist([(100, "2"), (180, "3")]).replacingOccurrences(of: "#EXT-X-BYTERANGE:180", with: "")
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: underReported, base: base, limits: limits))
        let unallowlisted = playlist([(100, "2")]).replacingOccurrences(of: "#EXT-X-ENDLIST", with: "#EXT-X-UNHANDLED-DESCRIPTOR:anything\n#EXT-X-ENDLIST")
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: unallowlisted, base: base, limits: limits))
        let unaccounted = playlist([(100, "2")]).replacingOccurrences(of: "#EXT-X-ENDLIST", with: "#EXTINF:2.0,\nfoo.ts\n#EXT-X-ENDLIST")
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: unaccounted, base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing, base: base, limits: MovieSavingLimits(maximumSegmentBytes: 99, maximumBytes: 4096)))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing + "#EXTINF:1,\nseg-extra.ts?token=test\n", base: base, limits: MovieSavingLimits(maximumSegments: 1, maximumBytes: 4096)))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "seg-100.ts", with: "https://other.test/_hls/seg.ts"), base: base, limits: limits))
        // The pure URL resolver normalizes dot segments. The offline manifest independently requires a remaining same-origin media path.
        // 这个测试基准目录没有 _hls 子路径。沿用真实的 /_hls/... 目录才能区分实际逃逸与仅同目录归一化。
        let nestedListing = listing.replacingOccurrences(of: "seg-100.ts?token=test", with: "_hls/seg-100.ts?token=test")
        let nestedBase = URL(string: "https://hls.example.test/_hls/vod/master.m3u8?token=test")!
        XCTAssertNoThrow(try MovieSavingManifest.segments(text: nestedListing, base: nestedBase, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: nestedListing.replacingOccurrences(of: "_hls/seg-100.ts?token=test", with: "../seg-100.ts?token=test"), base: nestedBase, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXTINF:2.0,", with: "#EXTINF:NaN,"), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXTINF:2.0,", with: "#EXTINF:1e999,"), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXT-X-BYTERANGE:100", with: "#EXT-X-BYTERANGE:18446744073709551615"), base: base, limits: limits))
    }

    func testActualFilesMustMatchEveryLengthBeforeOfflinePlaylistIsPublished() throws {
        let entries = try segments(), initial = plan(entries)
        var full = initial
        for entry in full.queue { XCTAssertTrue(full.accept(entry.expected, for: entry.sequence)) }
        XCTAssertThrowsError(try full.publishCompletedFiles(directory: directory), "reported completion without files is not publishable")
        XCTAssertThrowsError(try MovieSavingFile.verify(full, directory: directory))
        for entry in full.queue {
            let source = directory.appendingPathComponent(entry.partialName)
            try Data(repeating: 0x47, count: Int(entry.bytes)).write(to: source, options: .atomic)
        }
        try full.publishCompletedFiles(directory: directory)
        XCTAssertEqual(try MovieSavingFile.verify(full, directory: directory), try full.manifest())
        XCTAssertFalse(full.queue.contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.partialName).path) })
        try Data(try full.manifest().utf8).write(to: directory.appendingPathComponent("local.m3u8"), options: .atomic)
        let segment = directory.appendingPathComponent(entries[2].localName)
        try Data([0x47]).write(to: segment, options: .atomic)
        XCTAssertThrowsError(try MovieSavingFile.verify(full, directory: directory))
        XCTAssertThrowsError(try full.publishCompletedFiles(directory: directory), "existing verified delivery must never be replaced")
        try Data(repeating: 0x47, count: 56).write(to: segment)
        XCTAssertThrowsError(try MovieSavingFile.verify(full, directory: directory))
        XCTAssertNoThrow(try MovieSavingFile.remove([segment]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: segment.path))
        let missingTarget = directory.appendingPathComponent("another-index.m3u8")
        try Data([0x47]).write(to: missingTarget, options: .atomic)
        XCTAssertThrowsError(try full.publishCompletedFiles(directory: directory), "does not overwrite an unrelated file")
        XCTAssertEqual(try MovieSavingFile.byteCount(missingTarget), 1)
    }

    func testPausedPlanDoesNotMisrepresentPartialBytesAsCompletedMovie() throws {
        var partialPlan = plan(try segments())
        XCTAssertTrue(partialPlan.accept(99, for: 0))
        XCTAssertFalse(partialPlan.readyToVerify)
        XCTAssertFalse(partialPlan.accept(0, for: 0))
        XCTAssertTrue(partialPlan.accept(1, for: 0))
        XCTAssertTrue(partialPlan.readyToVerify)
        XCTAssertTrue(partialPlan.accept(180, for: 1))
        XCTAssertFalse(partialPlan.readyToVerify)
        XCTAssertThrowsError(try partialPlan.manifest())
        XCTAssertThrowsError(try partialPlan.publishCompletedFiles(directory: directory))
        var record = MovieSavingRecord(title: "测试片名", privacyProtected: true)
        record.completedBytes = 160; record.expectedBytes = 320
        XCTAssertEqual(record.fraction, 0.5)
        record.status = .completed
        XCTAssertEqual(record.fraction, 1)
        let partial = MovieSavingRecord(title: "取消", privacyProtected: true)
        XCTAssertEqual(partial.status, .queued)
        XCTAssertEqual(partial.fraction, 0)
        let encoded = try JSONEncoder().encode(plan(try segments()))
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("not-forwarded"))
        let decoded = try XCTUnwrap(TryDecode.movie(encoded))
        XCTAssertEqual(decoded.headers["Cookie"], nil)
        XCTAssertEqual(decoded.headers["Authorization"], nil)
        XCTAssertEqual(decoded.headers.keys.sorted(), ["Referer", "User-Agent"])
        XCTAssertEqual(decoded.queue.count, 3)
    }
    enum TryDecode { static func movie(_ data: Data) -> MovieSavingPlan? { try? JSONDecoder().decode(MovieSavingPlan.self, from: data) } }
}
