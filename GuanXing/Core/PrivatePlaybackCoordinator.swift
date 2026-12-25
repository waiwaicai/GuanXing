import Foundation
import Observation
import GuanXingCore

/// 进程内、按现有私有源 ID 授权写回。会话随隐私入口关闭而失效，不保存权威迁移配置。
@MainActor @Observable
final class PrivatePlaybackCoordinator {
    private(set) var progress: [PrivatePlaybackProgress] = []
    let files: PrivateLibraryFiles
    private let store: PrivateResumeStore
    let token = UUID()
    private(set) var generation = 0
    private(set) var revoked = false

    init(files: PrivateLibraryFiles) {
        self.files = files
        self.store = PrivateResumeStore(directory: files.directory)
    }

    func open() {
        guard !revoked, generation == 0 else { return }
        generation += 1
        progress = store.load()
    }

    func persist() throws {
        guard !revoked else { return }
        try store.save(progress)
    }

    func record(item: VodItem, line: PlayLine, episodeIndex: Int, position: Double, duration: Double, invalidation: SignedResumeInvalidation? = nil) {
        guard !revoked else { return }
        let snapshot = PrivateCatalogStore(files: files).load()
        let identifiers = Set(snapshot.sources.flatMap { [$0.id, $0.id + "_imported"] })
        let next = PrivateResumeStorage.record(PrivatePlaybackProgress(
            item: item, lineName: line.name, episodeIndex: episodeIndex,
            position: position, duration: duration
        ), in: progress, allowedIDs: identifiers, invalidate: invalidation)
        if next != progress {
            progress = next
            try? persist()
        }
    }

    func remove(_ sourceID: String) {
        let next = PrivateResumeStorage.removing(sourceID, from: progress)
        guard next != progress else { return }
        progress = next
        try? persist()
    }

    func remove(_ entry: PrivatePlaybackProgress) {
        progress.removeAll { $0.id == entry.id }
        if progress.isEmpty { try? store.delete() } else { try? store.save(progress) }
    }

    func clear() {
        progress = []
        try? persist()
        try? store.clear()
    }

    func close() {
        generation += 1
        progress = []
        try? store.delete()
        revoked = true // 同批续播任务已终止；重开需重新 open()。
    }

    /// 只按当前私有配置重建线路，不落盘暂存的带令牌地址；线路索引须来自本进程实际播放。
    func resume(
        _ entry: PrivatePlaybackProgress,
        source: VodSource,
        lineIndex: Int,
        episodeIndex: Int,
        authority: (Int, Int)
    ) async -> PlayerLaunch? {
        guard !revoked, authority == (generation, lineIndex) else { return nil }
        do {
            let detail = try await PrivateCatalogClient(source: source).detail(id: entry.item.vodID, fallbackName: entry.item.name)
            guard !revoked, authority == (generation, lineIndex), detail.lines.indices.contains(lineIndex),
                  detail.lines[lineIndex].name == entry.lineName,
                  detail.lines[lineIndex].episodes.indices.contains(episodeIndex) else { return nil }
            let saved = PrivateCatalogStore(files: files).load()
            guard source.isAdult, source.isEnabled,
                  PrivateSourceCatalog.privateSourceID(source.id, in: saved) == source.id,
                  PrivateSourceCatalog.privateSourceID(entry.item.sourceID, in: saved) == source.id else { return nil }
            return PlayerLaunch(item: detail.item, detail: detail, lineName: entry.lineName,
                                episodeIndex: episodeIndex, startPosition: 0, isPrivate: true)
        } catch is CancellationError { return nil }
        catch { return nil }
    }
}
