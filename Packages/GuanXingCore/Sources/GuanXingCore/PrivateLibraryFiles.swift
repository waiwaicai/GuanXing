import Foundation

public struct PrivateLibraryExport: Codable, Hashable, Sendable {
    public var sources: [VodSource]
    public var liveSources: [LiveSource]
    public var installedCatalog: [String: PrivateSourceOffer] = [:]
    public var updatedAt: Date

    public init(
        sources: [VodSource], liveSources: [LiveSource],
        installedCatalog: [String: PrivateSourceOffer] = [:], updatedAt: Date = Date()
    ) {
        self.sources = sources.filter(\.isAdult)
        self.liveSources = liveSources
        self.installedCatalog = installedCatalog
        self.updatedAt = updatedAt
    }
}

public enum PrivateLibraryError: LocalizedError, Equatable {
    case missingDirectory
    case notPrivateLibrary

    public var errorDescription: String? {
        switch self {
        case .missingDirectory: return "隐私库存储尚未建立"
        case .notPrivateLibrary: return "此文件不是观星隐私库备份"
        }
    }
}

/// 隐私库与主片库分文件；导出仅包含成人源与私有直播列表，不合并普通片库/历史。
public struct PrivateLibraryFiles: Sendable {
    public let directory: URL
    public var catalogURL: URL { directory.appendingPathComponent("catalog.json") }
    public var backupURL: URL { directory.appendingPathComponent("library.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func save(_ snapshot: PrivateCatalogSnapshot) throws {
        try PrivateLibraryWriter.createDirectoryIfNeeded(directory)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let body = try encoder.encode(snapshot)
        try PrivateFileProtection.write(body, to: catalogURL)
    }

    public func load() throws -> PrivateCatalogSnapshot {
        let body = try Data(contentsOf: catalogURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(PrivateCatalogSnapshot.self, from: body)
    }

    public func writeBackup(_ archive: PrivateLibraryExport) throws -> URL {
        try PrivateLibraryWriter.createDirectoryIfNeeded(directory)
        let encoder = JSONEncoder()
        // 配置快照与备份共用秒级 Unix 时间，避免字符串/数字解码不一致。
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(archive)
        try PrivateFileProtection.write(body, to: backupURL)
        return backupURL
    }

    public func loadBackup(at url: URL) throws -> PrivateLibraryExport {
        // URL.pathExtension 在部分 Foundation 平台对特殊文件 URL 表现不一致，亦以名称复核。
        guard url.lastPathComponent.hasSuffix(".json") else { throw PrivateLibraryError.notPrivateLibrary }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(PrivateLibraryExport.self, from: data)
    }
}

public enum PrivateFileProtection {
    public static func write(_ data: Data, to url: URL) throws {
        // 先保护临时文件，再原子替换；不能要求 Foundation 替换一个加密只读的旧文件。
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pending")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: nil) else { throw PrivateLibraryError.missingDirectory }
        #if os(iOS) || os(tvOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
        #endif
        if FileManager.default.fileExists(atPath: url.path) {
            guard try FileManager.default.replaceItemAt(url, withItemAt: temporary) != nil else {
                try? FileManager.default.removeItem(at: temporary)
                throw PrivateLibraryError.missingDirectory
            }
        } else {
            do { try FileManager.default.moveItem(at: temporary, to: url) }
            catch {
                try? FileManager.default.removeItem(at: temporary)
                throw error
            }
        }
    }
}

/// 仅隐私入口使用的临时观看索引；播放条目、播放线路和位置不进入普通历史。
public struct PrivatePlaybackProgress: Codable, Hashable, Identifiable, Sendable {
    public var item: VodItem
    public var lineName: String
    public var episodeIndex: Int
    public var position: Double
    public var duration: Double
    public var updatedAt: Date

    public var id: String { item.id }
    public var isWatched: Bool { PrivatePlaybackTimeline.isNearEnd(position: position, duration: duration, isPlaying: true) }
    public var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }

    public init(item: VodItem, lineName: String, episodeIndex: Int, position: Double, duration: Double, updatedAt: Date = Date()) {
        self.item = item
        self.lineName = lineName
        self.episodeIndex = episodeIndex
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
    }
}

public enum PrivateResumeStorage {
    public static let maximumCount = 100

    /// 仅在 ID 确实属于隐私库，且位置已过片头、时长为有效有限值时保存。
    public static func record(_ entry: PrivatePlaybackProgress, in values: [PrivatePlaybackProgress], allowedIDs: Set<String>, invalidate: SignedResumeInvalidation? = nil) -> [PrivatePlaybackProgress] {
        let existing = values.first { $0.id == entry.id }
        guard allowedIDs.contains(entry.item.sourceID), entry.episodeIndex >= 0,
              shouldPersist(entry, at: existing, invalidate: invalidate) else { return values }
        var entry = entry
        if invalidate == .watched || (invalidate != .playback && invalidate != .interrupted && (entry.isWatched || existing?.isWatched == true)) { entry.position = entry.duration }
        var output = values.filter { $0.id != entry.id }
        output.insert(entry, at: 0)
        return output
    }

    public static func removing(_ sourceID: String, from values: [PrivatePlaybackProgress]) -> [PrivatePlaybackProgress] {
        values.filter { $0.item.sourceID != sourceID }
    }

    /// 新集可单独保存；同一集重开可向前恢复，但不能用播放错误、倒回或未播完的数据抹掉已经确认的章节。
    public static func shouldPersist(_ value: PrivatePlaybackProgress, at saved: PrivatePlaybackProgress?, invalidate: SignedResumeInvalidation?) -> Bool {
        guard value.position.isFinite, value.duration.isFinite, value.duration > 0, value.position >= 1, value.position <= value.duration else { return false }
        if invalidate == .watched { return saved != nil || value.position >= value.duration - 10 }
        if invalidate == .playback { return value.isWatched && value.position >= value.duration - 10 }
        if invalidate == .interrupted { return saved == nil && value.position >= 1 && value.position < value.duration }
        if let saved {
            let sameEpisode = value.item.sourceID == saved.item.sourceID && value.lineName == saved.lineName && value.episodeIndex == saved.episodeIndex
            if sameEpisode {
                if saved.isWatched { return value.isWatched && value.position >= value.duration - 10 }
                return value.position >= saved.position - 2.0
            }
            return true
        }
        return value.position >= 1
    }
    public static func removing(_ sourceID: String, from values: [PrivatePlaybackProgress]) -> [PrivatePlaybackProgress] {
        values.filter { $0.item.sourceID != sourceID }
    }

    /// 播放错误或首帧未建立不重复写；倒回片头也不能覆盖已保存的章节位置。
    public static func shouldPersist(_ value: PrivatePlaybackProgress, at saved: PrivatePlaybackProgress?, invalidate: SignedResumeInvalidation?) -> Bool {
        guard value.position.isFinite, value.duration.isFinite, value.duration > 0, value.position >= 1, value.position <= value.duration else { return false }
        if let saved {
            guard value.item.sourceID == saved.item.sourceID, value.lineName == saved.lineName, value.episodeIndex == saved.episodeIndex else { return true }
            if invalidate == .watched { return true }
            if saved.isWatched && invalidate != .interrupted { return value.isWatched && value.position >= value.duration - 10.0 }
            if invalidate == .playback || invalidate == .interrupted { return value.position >= saved.position - 2.0 }
            return value.isWatched && value.position >= value.duration - 10.0
        }
        if invalidate == .watched { return true }
        if invalidate == .playback || invalidate == .interrupted { return value.isWatched }
        return true
    }
}

public enum SignedResumeInvalidation: Hashable, Sendable { case playback, interrupted, watched }

public enum SignedResumeScope {
    /// 仅 HentaiCity 的临时签名由每次 HTML 详情重取；其它允许 HLS 源的原地址不因重开而失效。
    public static func isSignatureURL(_ url: String) -> Bool {
        URLComponents(string: url)?.host?.lowercased() == "hls.hentaicity.com"
    }

    public static func permitsRefresh(from previous: String, to current: String, isPrivate: Bool, originAPI: String) -> Bool {
        guard isPrivate, originAPI == PrivateSourceCatalog.hentaiCityAPI, previous != current else { return false }
        guard let old = URL(string: previous), let new = URL(string: current) else { return false }
        let isSecure = old.scheme == "https" && new.scheme == "https"
        let host = old.host?.lowercased() ?? ""
        guard isSecure, host == "hls.hentaicity.com", new.host?.lowercased() == host else { return false }
        let oldPath = URLComponents(string: previous)?.path ?? ""
        let freshPath = URLComponents(string: current)?.path ?? ""
        guard let signGroup = oldPath.range(of: #"/flv/[0-9]+/[0-9]+/"#, options: .regularExpression) else { return false }
        let directory = String(oldPath[..<signGroup.upperBound])
        guard oldPath.lowercased().hasSuffix(".m3u8"), freshPath.lowercased().hasSuffix(".m3u8"),
              freshPath.hasPrefix(directory), oldPath == freshPath, oldPath.lowercased().components(separatedBy: ".m3u8").count == 2,
              old.user == nil, new.user == nil, [old, new].allSatisfy({ $0.port == nil || $0.port == 443 }) else { return false }
        guard let before = URLComponents(string: previous), let after = URLComponents(string: current), before.fragment == nil, after.fragment == nil else { return false }
        let oldItems = before.queryItems ?? []
        let newItems = after.queryItems ?? []
        guard oldItems.allSatisfy({ ["hash", "validfrom"].contains($0.name) }),
              newItems.allSatisfy({ ["hash", "validfrom"].contains($0.name) }),
              let oldFrom = oldItems.first(where: { $0.name == "validfrom" })?.value,
              let newFrom = newItems.first(where: { $0.name == "validfrom" })?.value,
              let oldHash = oldItems.first(where: { $0.name == "hash" })?.value,
              let newHash = newItems.first(where: { $0.name == "hash" })?.value,
              let oldTime = Int(oldFrom), let newTime = Int(newFrom), oldTime > 0, newTime > oldTime,
              !oldHash.isEmpty, !newHash.isEmpty, oldHash != newHash else { return false }
        return true
    }
}

/// 播放器与持久化状态之间的值规则；UI 只安装播放器，不在闭包里重算恢复位置。
public enum PrivatePlaybackTimeline {
    public static func usableBuffer(_ head: Double, duration: Double) -> Double? {
        head.isFinite && duration.isFinite && head > 0 && head <= duration ? head : nil
    }
    /// 只在播放有效且不可跳的片尾仍在前方时恢复。暂停不等于退出，不改变已有条目。
    public static func resumeTarget(position: Double, duration: Double, resume: Double, isPlaying: Bool, bufferedHead: Double) -> Double? {
        guard isPlaying, position.isFinite, duration.isFinite, resume.isFinite, bufferedHead.isFinite,
              position > 0, duration > 0, resume >= 1, resume <= duration, position + 1 < resume else { return nil }
        // 播放器可能已越过旧点；只有确认实际在读的缓冲段还在前面，才向该位置回跳一次。
        return bufferedHead + 1 < resume ? resume : nil
    }

    /// 媒体重新装载或完成时可能先出现 0；保留捕获到的上一段有效时长直到新条目确认时长。
    public static func retainedDuration(_ reported: Double, lastKnown: Double) -> Double {
        reported.isFinite && reported > 0 ? reported : max(0, lastKnown)
    }

    public static func isNearEnd(position: Double, duration: Double, isPlaying: Bool) -> Bool {
        isPlaying && position.isFinite && duration.isFinite && duration > 0 && position >= duration - 10.0
    }

    public static func shouldOfferSignatureRefresh(url: String, isPrivate: Bool, position: Double, isPlaying: Bool, buffered: Bool, refreshCount: Int) -> Bool {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "https",
              parsed.user == nil, parsed.host?.lowercased() == "hls.hentaicity.com", parsed.port == nil || parsed.port == 443,
              parsed.path.hasPrefix("/_hls/"), parsed.path.lowercased().hasSuffix(".m3u8"), parsed.fragment == nil else { return false }
        let slots = [60, 180, 360, 720]
        return isPrivate && isPlaying && !buffered && position.isFinite && position >= 60 && refreshCount >= 0 && refreshCount < slots.count && position >= Double(slots[refreshCount])
    }
}

public struct PrivateResumeStore: Sendable {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func load() -> [PrivatePlaybackProgress] {
        let url = directory.appendingPathComponent("playback-index.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let stored = (try? decoder.decode([PrivatePlaybackProgress].self, from: data)) ?? []
        let sorted = stored.filter {
            $0.position.isFinite && $0.duration.isFinite && $0.duration > 0 && $0.position >= 0 && $0.position <= $0.duration
        }.sorted { $0.updatedAt > $1.updatedAt }
        // 同一影片的不同集可同时续播；只有完全相同的条目才去重。
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.id).inserted }.prefix(PrivateResumeStorage.maximumCount).map { $0 }
    }

    public func save(_ entries: [PrivatePlaybackProgress]) throws {
        try PrivateLibraryWriter.createDirectoryIfNeeded(directory)
        let url = directory.appendingPathComponent("playback-index.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(Array(entries.prefix(PrivateResumeStorage.maximumCount)))
        try PrivateFileProtection.write(body, to: url)
    }

    public func clear() throws {
        let url = directory.appendingPathComponent("playback-index.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // 从隐私磁盘索引清去，外部备份或普通历史仍不包含此索引。
        let data = try JSONEncoder().encode([PrivatePlaybackProgress]())
        try PrivateFileProtection.write(data, to: url)
    }

    public func delete() throws {
        let url = directory.appendingPathComponent("playback-index.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

public struct PrivateDetailRequestRoute: Equatable, Sendable {
    public let path: String
    public let owner: String

    public init?(path: String, owner: String) {
        guard let detail = PrivateHentaiCityClient.path(from: path), let normalizedOwner = URLNormalizer.origin(of: owner) else { return nil }
        self.path = detail
        self.owner = normalizedOwner
    }
}

private enum PrivateLibraryWriter {
    static func createDirectoryIfNeeded(_ directory: URL) throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
