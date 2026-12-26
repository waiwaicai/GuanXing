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
        XCTAssertFalse(progress.accept(1, for: 99), "unknown sequence rejected")
        XCTAssertTrue(progress.accept(180, for: 1))
        let baseline = progress.queue.map(\.bytes)
        XCTAssertTrue(progress.accept(100, for: 0))
        XCTAssertEqual(progress.queue.map(\.bytes), [100, baseline[1], 0])
        XCTAssertFalse(progress.readyToVerify)
        XCTAssertFalse(progress.accept(0, for: 0))
        XCTAssertTrue(progress.accept(UInt64.max, for: 1))
        XCTAssertFalse(progress.readyToVerify)
        XCTAssertFalse(progress.accept(1, for: 1))
        XCTAssertTrue(progress.accept(73, for: 2)); XCTAssertTrue(progress.readyToVerify)
        XCTAssertTrue(progress.readyToVerify)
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
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "seg-100.ts?token=test", with: "../seg.ts?token=test"), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXTINF:2.0,", with: "#EXTINF:NaN,"), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXTINF:2.0,", with: "#EXTINF:1e999,"), base: base, limits: limits))
        XCTAssertThrowsError(try MovieSavingManifest.segments(text: listing.replacingOccurrences(of: "#EXT-X-BYTERANGE:100", with: "#EXT-X-BYTERANGE:18446744073709551615"), base: base, limits: limits))
    }

    func testActualFilesMustMatchEveryLengthBeforeOfflinePlaylistIsPublished() throws {
        let entries = try segments(), initial = plan(entries)
        // 即使外部文件占位且长度正确，未报告下载完成的计划也不能发布。
        for entry in initial.segments { let file = directory.appendingPathComponent(entry.localName); try Data(repeating: 0x47, count: Int(entry.expectedBytes ?? 0)).write(to: file, options: .atomic) }
        XCTAssertThrowsError(try MovieSavingFile.verify(initial, directory: directory))
        var full = initial
        for entry in full.queue { XCTAssertTrue(full.accept(entry.expected, for: entry.sequence)) }
        for entry in full.segments {
            let path = directory.appendingPathComponent(entry.localName)
            try Data(repeating: 0x47, count: Int(entry.expectedBytes ?? 0)).write(to: path, options: .atomic)
        }
        try Data(try full.manifest().utf8).write(to: directory.appendingPathComponent("local.m3u8"), options: .atomic)
        let localURL = directory.appendingPathComponent("local.m3u8")
        let contents = try String(contentsOf: localURL, encoding: .utf8)
        XCTAssertEqual(contents, try full.manifest())
        XCTAssertFalse(contents.contains("http") || contents.contains("token"))
        // 本地文件的路径在测试目录内；替换一项后必须拒绝坏长度而不是信任清单。
        let segment = directory.appendingPathComponent(entries[2].localName)
        try Data([0x47]).write(to: segment, options: .atomic)
        XCTAssertThrowsError(try MovieSavingFile.verify(full, directory: directory))
        try Data(repeating: 0x47, count: 56).write(to: segment)
        XCTAssertThrowsError(try MovieSavingFile.verify(full, directory: directory))
        XCTAssertNoThrow(try MovieSavingFile.remove([segment]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: segment.path))
        let index = directory.appendingPathComponent("local.m3u8")
        let previous = try Data(contentsOf: index)
        // 发布端使用不覆盖写入；测试通过 POSIX 文件锁实现的独占创建验证已有文件不会变化。
        let noNewFile = directory.appendingPathComponent("another-index.m3u8")
        XCTAssertFalse(FileManager.default.createFile(atPath: index.path, contents: try Data(full.manifest().utf8), attributes: nil))
        XCTAssertTrue(FileManager.default.createFile(atPath: noNewFile.path, contents: Data(), attributes: nil))
        XCTAssertFalse(FileManager.default.createFile(atPath: noNewFile.path, contents: Data(), attributes: nil))
        XCTAssertEqual(try Data(contentsOf: index), previous)
        XCTAssertThrowsError(try Data(try full.manifest().utf8).write(to: directory.appendingPathComponent("partial-for-new-task"), options: .withoutOverwriting))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("progress.json").path) == false)
    }

    func testPausedPlanDoesNotMisrepresentPartialBytesAsCompletedMovie() throws {
        var partialPlan = plan(try segments())
        XCTAssertTrue(partialPlan.accept(99, for: 0))
        XCTAssertFalse(partialPlan.readyToVerify)
        XCTAssertFalse(partialPlan.accept(1, for: 0))
        XCTAssertTrue(partialPlan.accept(1, for: 0))
        XCTAssertTrue(partialPlan.readyToVerify)
        XCTAssertTrue(partialPlan.accept(100, for: 0))
        XCTAssertFalse(partialPlan.accept(180, for: 1))
        XCTAssertFalse(partialPlan.accept(180, for: 0))
        XCTAssertFalse(partialPlan.readyToVerify)
        XCTAssertThrowsError(try partialPlan.manifest())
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
