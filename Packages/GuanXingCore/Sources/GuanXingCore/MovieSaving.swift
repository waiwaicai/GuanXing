import Foundation

public enum MovieSavingStatus: String, Codable, Sendable { case queued, saving, verifying, completed, paused, cancelled, failed }
public enum MovieSavingProblem: String, Codable, Error, Equatable, Sendable {
    case invalidManifest, partialTransfer, unsupportedEncryption, badLength, badRange, invalidName, diskWrite, unavailableOnHost
}
public struct MovieSavingRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let privacyProtected: Bool
    public let createdAt: Date
    public var status: MovieSavingStatus
    public var completedBytes: UInt64
    public var expectedBytes: UInt64?
    public var error: MovieSavingProblem?
    public init(id: UUID = UUID(), title: String, privacyProtected: Bool, createdAt: Date = Date()) {
        self.id = id; self.title = title; self.privacyProtected = privacyProtected; self.createdAt = createdAt
        self.status = .queued; self.completedBytes = 0
    }
    public var fraction: Double {
        if status == .completed { return 1 }
        guard let expectedBytes, expectedBytes > 0, status != .failed, status != .cancelled else { return 0 }
        return min(Double(completedBytes) / Double(expectedBytes), 1)
    }
}
public struct MovieSavingLimits: Codable, Hashable, Sendable {
    public var concurrency: Int
    public var maximumSegments: Int
    public var maximumSegmentBytes: UInt64
    public var maximumBytes: UInt64
    public init(concurrency: Int = 2, maximumSegments: Int = 9_000, maximumSegmentBytes: UInt64 = 256 * 1024 * 1024, maximumBytes: UInt64 = 24 * 1024 * 1024 * 1024) {
        self.concurrency = min(max(concurrency, 1), 4); self.maximumSegments = max(1, maximumSegments)
        self.maximumSegmentBytes = max(1, maximumSegmentBytes); self.maximumBytes = max(maximumSegmentBytes, maximumBytes)
    }
}
public struct MovieSavingVideoURL: Codable, Hashable, Sendable {
    public let url: URL
    public let original: String
    public init?(_ value: String, relativeTo reference: URL? = nil) {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let original = URL(string: raw) else { return nil }
        let resolved: URL
        if let directory = reference, original.scheme == nil {
            guard let joined = URL(string: raw, relativeTo: directory)?.absoluteURL else { return nil }
            resolved = joined
        } else { resolved = original.absoluteURL }
        guard let scheme = resolved.scheme?.lowercased(), ["https", "http"].contains(scheme), let host = resolved.host, !host.isEmpty,
              resolved.user == nil, !["localhost", "0.0.0.0", "::1"].contains(host.lowercased()) else { return nil }
        self.url = resolved
        self.original = raw
    }
    public init(validating value: String) throws { guard let parsed = MovieSavingVideoURL(value) else { throw MovieSavingProblem.unsupportedEncryption }; self = parsed }
}

public struct MovieSavingSegment: Codable, Hashable, Sendable {
    public let sequence: Int
    public let url: URL
    public let durationMilliseconds: Int
    public let expectedBytes: UInt64?
    public let initName: String?
    public let keyURI: URL?
    public var localName: String { "segment-\(sequence).ts" }
    public var seconds: Double { Double(durationMilliseconds) / 1000 }
}

/// 只下载未加密且不可变字节范围明确的 TS 版本；加密/初始化 MP4 或签名清单改动不能包装成离线完成。
public enum MovieSavingManifest {
    public static func segments(text: String, base: URL, limits: MovieSavingLimits) throws -> [MovieSavingSegment] {
        guard let parsedBase = MovieSavingVideoURL(base.absoluteString), let originHost = parsedBase.url.host else { throw MovieSavingProblem.invalidName }
        guard text.hasPrefix("#EXTM3U"), text.contains("#EXT-X-ENDLIST") else { throw MovieSavingProblem.partialTransfer }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.contains(where: { $0.hasPrefix("#EXT-X-KEY:") && !$0.hasPrefix("#EXT-X-KEY:METHOD=NONE") }),
              !lines.contains(where: { $0.hasPrefix("#EXT-X-SESSION-KEY:") || $0.hasPrefix("#EXT-X-MAP:") || $0.hasPrefix("#EXT-X-STREAM-INF:") || $0.hasPrefix("#EXT-X-PREFETCH:") || $0.hasPrefix("#EXT-X-PART:") }) else { throw MovieSavingProblem.unsupportedEncryption }
        guard !lines.contains(where: { $0.hasPrefix("#EXT-X-I-FRAMES-ONLY") }), !text.lowercased().contains("skd://") else { throw MovieSavingProblem.unsupportedEncryption }
        var durationMilliseconds: Int?
        var expectedBytes: UInt64?
        var output: [MovieSavingSegment] = []
        for line in lines {
            if line.isEmpty { continue }
            guard !line.isEmpty else { continue }
            let allowed = ["#EXTM3U", "#EXT-X-VERSION:", "#EXT-X-PLAYLIST-TYPE:", "#EXT-X-ENDLIST", "#EXTINF:", "#EXT-X-BYTERANGE:"]
            if line.hasPrefix("#") {
                guard allowed.contains(where: { line.hasPrefix($0) }) else { throw MovieSavingProblem.invalidManifest }
            }
            if line.hasPrefix("#EXTINF:") {
                guard durationMilliseconds == nil, let durationScalar = Double(line.dropFirst(8).split(separator: ",").first ?? ""),
                      durationScalar.isFinite, durationScalar >= 0, durationScalar <= 3600, let milliseconds = Optional(Int((durationScalar * 1000).rounded())) else { throw MovieSavingProblem.invalidManifest }
                durationMilliseconds = milliseconds
                continue
            }
            if line.hasPrefix("#EXT-X-BYTERANGE:") {
                let requestedRange = String(line.dropFirst(17))
                guard expectedBytes == nil, !requestedRange.isEmpty, requestedRange.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }), let size = UInt64(requestedRange), size > 0, size <= limits.maximumSegmentBytes, output.count < limits.maximumSegments else { throw MovieSavingProblem.badRange }
                expectedBytes = size
                continue
            }
            if line.hasPrefix("#") {
                if line == "#EXT-X-ENDLIST" { break }
                continue
            }
            guard let milliseconds = durationMilliseconds, let segmentLengthBytes = expectedBytes, output.count < limits.maximumSegments else { throw MovieSavingProblem.invalidManifest }
            guard let next = MovieSavingVideoURL(line, relativeTo: base), let rawQuery = base.query, let url = Optional(next.url) else { throw MovieSavingProblem.unsupportedEncryption }
            guard !next.original.contains("\\"), next.original.hasPrefix("https://") || (!next.original.contains("://") && !next.original.hasPrefix("//")) else { throw MovieSavingProblem.unsupportedEncryption }
            guard url.scheme?.lowercased() == "https", url.host?.lowercased() == originHost.lowercased(), url.query == rawQuery else { throw MovieSavingProblem.unsupportedEncryption }
            guard url.path.hasPrefix("/_hls/"), url.path.lowercased().hasSuffix(".ts"), url.path != base.path, url.user == nil, url.port == nil || url.port == 443 else { throw MovieSavingProblem.unsupportedEncryption }
            if output.last?.url == url { throw MovieSavingProblem.invalidManifest }
            output.append(.init(sequence: output.count, url: url, durationMilliseconds: milliseconds, expectedBytes: segmentLengthBytes, initName: nil, keyURI: nil))
            durationMilliseconds = nil
            expectedBytes = nil
        }
        guard durationMilliseconds == nil, expectedBytes == nil, lines.last == "#EXT-X-ENDLIST", !output.isEmpty, output.allSatisfy({ ($0.expectedBytes ?? 0) > 0 }) else { throw MovieSavingProblem.partialTransfer }
        guard output.count == lines.filter({ $0.hasPrefix("#EXTINF:") }).count else { throw MovieSavingProblem.invalidManifest }
        guard !output.contains(where: { $0.expectedBytes == nil || $0.keyURI != nil || $0.initName != nil }) else { throw MovieSavingProblem.unsupportedEncryption }
        let total = output.reduce(UInt64(0)) { $0 + ($1.expectedBytes ?? 0) }
        guard total >= UInt64(output.count), total <= limits.maximumBytes, output.allSatisfy({ ($0.expectedBytes ?? 0) <= total }) else { throw MovieSavingProblem.badLength }
        return output
    }
    /// 仅录有服务端字节数时才确认完整，历史没有该信息的条目保持未知。
    public static func knownLength(_ value: String?) -> UInt64? {
        guard let value, !value.isEmpty, value.allSatisfy(\.isNumber), let number = UInt64(value), number > 0 else { return nil }
        return number
    }
}

public struct MovieSavingDownload: Codable, Hashable, Sendable {
    public var sequence: Int
    public var partialName: String
    public var localName: String
    public var expected: UInt64
    public var bytes: UInt64
    enum CodingKeys: String, CodingKey { case sequence, partialName, localName, expected, bytes }
    public init(_ part: MovieSavingSegment, id: UUID) {
        self.sequence = part.sequence
        self.partialName = id.uuidString + String(format: "-%08lld.part", part.sequence)
        self.localName = part.localName
        self.expected = part.expectedBytes ?? 0
        self.bytes = 0
    }
    public init(sequence: Int, id: UUID, partialName: String, localName: String, expected: UInt64, bytes: UInt64) { self.sequence = sequence; self.partialName = partialName; self.localName = localName; self.expected = expected; self.bytes = bytes }
}
public struct MovieSavingPlan: Codable, Sendable {
    public let id: UUID
    public let targetDirectory: URL
    public let originURL: URL
    public let media: URL
    public let segments: [MovieSavingSegment]
    public var queue: [MovieSavingDownload]
    /// 只保存脱敏后的传输头；解码与重新赋值也不能把凭据写回存档。
    public var headers: [String: String] { get { savedHeaders } set { savedHeaders = Self.safeHeaders(newValue) } }
    private var savedHeaders: [String: String]
    public static func safeHeaders(_ value: [String: String]) -> [String: String] {
        value.filter { !["cookie", "authorization"].contains($0.key.lowercased()) }
    }
    public init(id: UUID, media: URL, segments: [MovieSavingSegment], originURL: URL, headers: [String: String], targetDirectory: URL, retained: [MovieSavingDownload] = []) {
        self.targetDirectory = targetDirectory
        self.id = id; self.media = media; self.originURL = originURL
        self.segments = segments
        self.savedHeaders = Self.safeHeaders(headers)
        let defaultQueue = segments.enumerated().map { index, part in
            MovieSavingDownload(sequence: index, id: id, partialName: id.uuidString + String(format: "-%08lld.part", index), localName: "segment-\(index).ts", expected: part.expectedBytes ?? 0, bytes: 0)
        }
        let maximumBytes = segments.reduce(UInt64(0)) { total, part in
            let size = part.expectedBytes ?? 0
            return size > UInt64.max - total ? UInt64.max : total + size
        }
        let planned = retained.isEmpty ? defaultQueue : Self.resumeEntries(segments: segments, id: id, directory: targetDirectory, retained: retained, maxSegments: 10_000, maxBytes: maximumBytes)
        self.queue = planned.count == segments.count ? planned : defaultQueue
    }
    /// 将尚在传输的 .part 转成已验证的本地媒体。目标已存在时不替换，先检查其长度；
    /// 完成写回部分进度前可先取得文件所有权，避免发布端把未核实的新字节当作离线副本。
    public mutating func publishCompletedFiles(directory: URL) throws {
        guard readyToVerify, queue.count == segments.count, !segments.isEmpty else { throw MovieSavingProblem.partialTransfer }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        var staged: [(URL, URL)] = []
        do {
            for entry in queue.sorted(by: { $0.sequence < $1.sequence }) {
                guard let segment = segments.first(where: { $0.sequence == entry.sequence }), segment.localName == entry.localName,
                      entry.expected > 0, entry.bytes == entry.expected, segment.keyURI == nil, segment.initName == nil else { throw MovieSavingProblem.partialTransfer }
                let target = root.appendingPathComponent(entry.localName)
                guard target.deletingLastPathComponent().standardizedFileURL == root else { throw MovieSavingProblem.invalidName }
                if FileManager.default.fileExists(atPath: target.path) {
                    let existingSize = try MovieSavingFile.byteCount(target)
                    guard existingSize == entry.bytes else { throw existingSize > entry.bytes ? MovieSavingProblem.diskWrite : MovieSavingProblem.badLength }
                    continue
                }
                let partial = root.appendingPathComponent(entry.partialName)
                guard entry.partialName == URL(fileURLWithPath: entry.partialName).lastPathComponent,
                      partial.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL == root,
                      try MovieSavingFile.byteCount(partial) == entry.bytes else { throw MovieSavingProblem.partialTransfer }
                staged.append((partial, target))
            }
            for (source, target) in staged {
                guard !FileManager.default.fileExists(atPath: target.path) else { throw MovieSavingProblem.badLength }
                try FileManager.default.moveItem(at: source, to: target)
            }
        } catch let issue as MovieSavingProblem { throw issue }
        catch { try? MovieSavingFile.remove(staged.map { $0.0 }); throw MovieSavingProblem.diskWrite }
    }
    public static func resumeEntries(segments: [MovieSavingSegment], id: UUID, directory: URL, retained: [MovieSavingDownload], maxSegments: Int, maxBytes: UInt64) -> [MovieSavingDownload] {
        guard !segments.isEmpty, segments.count <= maxSegments, segments.count <= 10_000 else { return [] }
        let directoryPath = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let total = segments.reduce(UInt64(0)) { total, part in
            guard total <= maxBytes, let size = part.expectedBytes, size > 0, size <= maxBytes - total else { return UInt64.max }
            return total + size
        }
        guard total <= maxBytes else { return [] }
        let saved = Dictionary(retained.map { ($0.sequence, $0) }, uniquingKeysWith: { _, latest in latest })
        var queue: [MovieSavingDownload] = []
        for (index, part) in segments.enumerated() {
            guard index == part.sequence, part.localName == "segment-\(index).ts", let size = part.expectedBytes, size > 0,
                  part.url.host?.lowercased() == segments[0].url.host?.lowercased(), part.url.fragment == nil else { return [] }
            let next = MovieSavingDownload(part, id: id)
            guard let prior = saved[part.sequence], !prior.partialName.isEmpty, prior.partialName == URL(fileURLWithPath: prior.partialName).lastPathComponent,
                  !prior.partialName.contains("/"), !prior.partialName.contains("\\"), prior.localName == next.localName,
                  prior.expected == size, prior.bytes <= size,
                  directory.appendingPathComponent(prior.partialName).resolvingSymlinksInPath().deletingLastPathComponent().path == directoryPath else { return [] }
            queue.append(MovieSavingDownload(sequence: part.sequence, id: id, partialName: prior.partialName, localName: part.localName, expected: size, bytes: prior.bytes))
        }
        return queue
    }
    public var expected: UInt64 { queue.reduce(UInt64(0)) { total, download in
        total + (download.expected > 0 ? download.expected : (segments.first(where: { $0.sequence == download.sequence })?.expectedBytes ?? 0))
    } }
    /// 新字节须大于零且不超剩余长度；已完成的段不会再次计数。
    public mutating func accept(_ bytes: UInt64, for sequence: Int) -> Bool {
        guard bytes > 0, let index = queue.firstIndex(where: { $0.sequence == sequence && $0.expected > 0 }) else { return false }
        let remaining = queue[index].expected - queue[index].bytes
        guard bytes <= remaining else { return false }
        queue[index].bytes += bytes
        return true
    }
    /// Reset only raw byte counts after repairing a file; manifest metadata stays intact.
    public mutating func recount(bytes: UInt64, for sequence: Int, expected: UInt64) -> Bool {
        guard expected > 0, bytes <= expected, let index = queue.firstIndex(where: { $0.sequence == sequence && $0.localName == (segments.first(where: { $0.sequence == sequence })?.localName ?? "") }) else { return false }
        queue[index].expected = expected
        queue[index].bytes = bytes
        return true
    }
    public var readyToVerify: Bool { !segments.isEmpty && queue.count == segments.count && segments.allSatisfy { part in
        let expected = part.expectedBytes ?? 0
        return queue.contains { item in
            item.sequence == part.sequence && item.localName == part.localName && item.expected == expected && expected > 0 && item.bytes == expected
        }
    } }
    public func manifest() throws -> String {
        guard readyToVerify, segments.allSatisfy({ $0.sequence >= 0 && $0.durationMilliseconds >= 0 && !$0.localName.contains("/") && ($0.expectedBytes ?? 0) > 0 && $0.keyURI == nil && $0.initName == nil }) else { throw MovieSavingProblem.partialTransfer }
        var lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-PLAYLIST-TYPE:VOD"]
        for entry in queue.map({ $0.sequence }).sorted() {
            guard let part = segments.first(where: { $0.sequence == entry }) else { throw MovieSavingProblem.partialTransfer }
            lines.append(String(format: "#EXTINF:%.3f,", part.seconds)); lines.append(part.localName)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }
}

public enum MovieSavingFile {
    public static func openForAppend(_ url: URL) throws -> FileHandle {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw MovieSavingProblem.partialTransfer }
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil), let handle = FileHandle(forWritingAtPath: url.path) else { throw MovieSavingProblem.diskWrite }
        return handle
    }
    public static func byteCount(_ url: URL) throws -> UInt64 {
        guard let number = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber else { throw MovieSavingProblem.diskWrite }
        return number.uint64Value
    }
    public static func verify(_ plan: MovieSavingPlan, directory: URL) throws -> String {
        guard plan.readyToVerify, !plan.segments.isEmpty, plan.queue.count == plan.segments.count else { throw MovieSavingProblem.partialTransfer }
        for entry in plan.segments {
            guard let actual = try? byteCount(directory.appendingPathComponent(entry.localName)), actual == entry.expectedBytes else { throw MovieSavingProblem.partialTransfer }
        }
        return try plan.manifest()
    }
    public static func remove(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }
}
